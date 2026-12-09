Import-Module "$PSScriptRoot/Logging.psm1"
Import-Module "$PSScriptRoot/Crypto.psm1"

function Get-RemoteBaseUrl {
    param($cfg)

    if (-not $cfg -or -not $cfg.github) {
        throw "Missing github setting in configuration."
    }

    foreach ($name in @("username", "repository", "branch")) {
        if ([string]::IsNullOrWhiteSpace([string]$cfg.github.$name)) {
            throw "github.username/repository/branch must be set in config.json"
        }
    }

    return "https://raw.githubusercontent.com/$($cfg.github.username)/$($cfg.github.repository)/$($cfg.github.branch)"
}

# Limits for remotely supplied files. The remote repository is not trusted to
# stay within sane bounds, so refuse anything unreasonably large.
$script:MaxConfigBytes = 262144        # 256 KB
$script:MaxImageBytes  = 52428800      # 50 MB
$script:MaxImagePixels = 120000000     # ~120 megapixels

# Identity of the installed configuration that remote updates must not change.
$script:PinnedConfigIdentity = $null

function Get-SafeImageRelativePath {
    # Returns a normalized, forward-slash relative path for github.imagePath, or
    # $null when the value could escape its folder or alter the download URL.
    param([string]$ImagePath)

    if ([string]::IsNullOrWhiteSpace($ImagePath)) { return $null }

    $p = $ImagePath -replace '\\', '/'
    $p = $p -replace '^[/]+', ''

    if ($p -match '\.\.') { return $null }
    if ($p -match '[:*?"<>|#%\x00-\x1f]') { return $null }

    $segments = @($p -split '/' | Where-Object { $_ -ne '' -and $_ -ne '.' })
    if ($segments.Count -eq 0) { return $null }

    foreach ($segment in $segments) {
        # Windows silently strips trailing dots/spaces, which can defeat checks.
        if ($segment -ne $segment.Trim() -or $segment.EndsWith('.')) { return $null }
    }

    $normalized = $segments -join '/'
    if ($normalized -notmatch '\.(jpg|jpeg|png|bmp)$') { return $null }

    return $normalized
}

function Test-PathUnderRoot {
    param([string]$Path, [string]$Root)

    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        return $full.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)
    }
    catch {
        return $false
    }
}

function Get-ConfigIdentity {
    # Reads the fields of an existing local config that a remote update may not change.
    param([string]$Path)

    try {
        if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return $null }
        $local = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
        if (-not $local.github.username -or -not $local.github.repository) { return $null }

        return @{
            username   = [string]$local.github.username
            repository = [string]$local.github.repository
            taskName   = [string]$local.system.taskName
        }
    }
    catch {
        return $null
    }
}

function Test-JsonConfigFile {
    param(
        [string]$Path,
        $Expected = $null
    )

    try {
        $cfg = Get-Content $Path -Raw | ConvertFrom-Json

        if (-not $cfg.github.username) { return $false }
        if (-not $cfg.github.repository) { return $false }
        if (-not $cfg.github.branch) { return $false }
        if (-not $cfg.github.imagePath) { return $false }
        if (-not $cfg.wallpaper.targetDate) { return $false }
        if (-not $cfg.wallpaper.text) { return $false }
        if (-not $cfg.wallpaper.time) { return $false }

        # These values are interpolated into URLs, so restrict them to GitHub's grammar.
        if ([string]$cfg.github.username -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}$') { return $false }
        if ([string]$cfg.github.repository -notmatch '^[A-Za-z0-9._-]{1,100}$') { return $false }
        if ([string]$cfg.github.branch -notmatch '^[A-Za-z0-9._/-]{1,255}$') { return $false }
        if ([string]$cfg.github.branch -match '\.\.') { return $false }
        if (-not (Get-SafeImageRelativePath -ImagePath ([string]$cfg.github.imagePath))) { return $false }
        if ($cfg.wallpaper.text -isnot [string]) { return $false }

        $parsedDate = [datetime]::MinValue
        if (-not [datetime]::TryParse([string]$cfg.wallpaper.targetDate, [ref]$parsedDate)) { return $false }

        if ($cfg.system -and $cfg.system.taskName -and [string]$cfg.system.taskName -notmatch '^[A-Za-z0-9._-]{1,64}$') { return $false }

        # A remote update must not redirect the installation to another
        # repository or rename the scheduled task it was installed with.
        if ($Expected) {
            if ([string]$cfg.github.username -ine $Expected.username) { return $false }
            if ([string]$cfg.github.repository -ine $Expected.repository) { return $false }
            if ($Expected.taskName -and [string]$cfg.system.taskName -ine $Expected.taskName) { return $false }
        }

        return $true
    }
    catch {
        return $false
    }
}

function Test-ImageFile {
    param([string]$Path)

    $fs = $null
    $img = $null

    try {
        if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
        if (-not (Test-Path $Path)) { return $false }

        Add-Type -AssemblyName System.Drawing

        $fs = [System.IO.File]::OpenRead($Path)
        $img = [System.Drawing.Image]::FromStream($fs, $true, $true)

        return ($img.Width -gt 0 -and $img.Height -gt 0 -and ([long]$img.Width * [long]$img.Height) -le $script:MaxImagePixels)
    }
    catch {
        return $false
    }
    finally {
        if ($img) { $img.Dispose() }
        if ($fs) { $fs.Dispose() }
    }
}

function Poll-Remote {
    param(
        [string]$RemoteUrl,
        [string]$Path,
        [string]$LogFile = $null,
        [int]$TimeoutSec = 60,
        [scriptblock]$Validate = $null,
        [long]$MaxBytes = 0,
        # When set, the download is an encrypted file ("WPE1", see Crypto.psm1) that
        # is decrypted with this key first. Validation and the final move then apply
        # to the decrypted file, so a wrong key or damaged download changes nothing.
        [string]$DecryptKey = $null
    )

    $tempPath = $null
    $transformedPath = $null

    try {
        $dir = Split-Path $Path -Parent
        if (-not (Test-Path $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }

        $headers = @{
            "Cache-Control" = "no-cache, no-store, must-revalidate"
            "Pragma"        = "no-cache"
            "Expires"       = "0"
        }

        $tempPath = "$Path.$([guid]::NewGuid().ToString('N')).tmp"

        Write-Log -Message "Downloading latest file from: $RemoteUrl" -Level "Info" -LogFile $LogFile
        Invoke-WebRequest -Uri $RemoteUrl -Headers $headers -OutFile $tempPath -TimeoutSec $TimeoutSec -ErrorAction Stop

        if ($MaxBytes -gt 0 -and (Get-Item -LiteralPath $tempPath).Length -gt $MaxBytes) {
            throw "Downloaded file exceeds the maximum allowed size ($MaxBytes bytes)"
        }

        $finalSource = $tempPath
        if (-not [string]::IsNullOrWhiteSpace($DecryptKey)) {
            $transformedPath = "$Path.$([guid]::NewGuid().ToString('N')).dec.tmp"
            Unprotect-WpeFile -InputPath $tempPath -OutputPath $transformedPath -Key $DecryptKey
            $finalSource = $transformedPath
        }

        if ($Validate -and -not (& $Validate $finalSource)) {
            throw "Downloaded file failed validation"
        }

        Move-Item -Force $finalSource $Path
        if ($finalSource -ne $tempPath -and (Test-Path -LiteralPath $tempPath)) {
            Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
        }
        Write-Log -Message "File refreshed successfully at: $Path" -Level "Info" -LogFile $LogFile
        return $true
    }
    catch {
        if ($tempPath -and (Test-Path $tempPath)) {
            Remove-Item $tempPath -Force -ErrorAction SilentlyContinue
        }
        if ($transformedPath -and (Test-Path $transformedPath)) {
            Remove-Item $transformedPath -Force -ErrorAction SilentlyContinue
        }

        Write-Log -Message "Download failed or invalid file. Keeping existing file: $Path. Error: $($_.Exception.Message)" -Level "Warning" -LogFile $LogFile
        return $false
    }
}

function Poll-RemoteConfig {
    param(
        $cfg,
        [string]$RemoteConfigUrl = $null,
        [string]$Path = $null,
        [string]$LogFile = $null
    )

    if ([string]::IsNullOrWhiteSpace($RemoteConfigUrl)) {
        $RemoteConfigUrl = "$(Get-RemoteBaseUrl -cfg $cfg)/Src/config.json"
    }

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = "$env:APPDATA\.wallpaper_countdown\Src\config.json"
    }

    $script:PinnedConfigIdentity = Get-ConfigIdentity -Path $Path
    try {
        return Poll-Remote `
            -RemoteUrl $RemoteConfigUrl `
            -Path $Path `
            -LogFile $LogFile `
            -MaxBytes $script:MaxConfigBytes `
            -Validate { param($p) Test-JsonConfigFile -Path $p -Expected $script:PinnedConfigIdentity }
    }
    finally {
        $script:PinnedConfigIdentity = $null
    }
}

function Poll-Img {
    param(
        $cfg,
        [string]$ImgRemoteUrl = $null,
        [string]$Path = $null,
        [string]$LogFile = $null,
        # Decryption key for "<imagePath>.enc" files; empty means plain images only.
        [string]$Key = $null
    )

    $imgPath = $cfg.github.imagePath

    if ([string]::IsNullOrWhiteSpace($imgPath)) {
        Write-Log -Message "imagePath is empty" -Level "Warning" -LogFile $LogFile
        return $false
    }

    $imgPath = Get-SafeImageRelativePath -ImagePath $imgPath

    if (-not $imgPath) {
        Write-Log -Message "imagePath is unsafe or not a supported image path" -Level "Warning" -LogFile $LogFile
        return $false
    }

    if ([string]::IsNullOrWhiteSpace($ImgRemoteUrl)) {
        $ImgRemoteUrl = "$(Get-RemoteBaseUrl -cfg $cfg)/$imgPath"
    }

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = "$env:APPDATA\.wallpaper_countdown\Src\$imgPath"
    }

    if (-not [string]::IsNullOrWhiteSpace($Key)) {
        # Encrypted images are published as "<name>.enc" next to where the plain
        # image would be. The plain image path is still tried afterwards, so
        # branches that do not use encryption keep working.
        $encryptedOk = Poll-Remote `
            -RemoteUrl "$ImgRemoteUrl.enc" `
            -Path $Path `
            -LogFile $LogFile `
            -MaxBytes $script:MaxImageBytes `
            -DecryptKey $Key `
            -Validate { param($p) Test-ImageFile -Path $p }
        if ($encryptedOk) { return $true }
    }

    return Poll-Remote `
        -RemoteUrl $ImgRemoteUrl `
        -Path $Path `
        -LogFile $LogFile `
        -MaxBytes $script:MaxImageBytes `
        -Validate { param($p) Test-ImageFile -Path $p }
}

function Test-RemoteEncryptedImage {
    # True when "<imagePath>.enc" exists on the remote. Together with a failed
    # image download this means a key is missing or no longer matches.
    param(
        $cfg,
        [string]$ImgRemoteUrl = $null,
        [string]$LogFile = $null
    )

    try {
        $imgPath = Get-SafeImageRelativePath -ImagePath ([string]$cfg.github.imagePath)
        if (-not $imgPath) { return $false }
        if ([string]::IsNullOrWhiteSpace($ImgRemoteUrl)) {
            $ImgRemoteUrl = "$(Get-RemoteBaseUrl -cfg $cfg)/$imgPath"
        }

        $response = Invoke-WebRequest -Uri "$ImgRemoteUrl.enc" -Method Head -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        return ([int]$response.StatusCode -eq 200)
    }
    catch {
        return $false
    }
}

Export-ModuleMember -Function Get-RemoteBaseUrl, Poll-RemoteConfig, Poll-Img, Test-RemoteEncryptedImage, Test-ImageFile, Get-SafeImageRelativePath, Test-PathUnderRoot