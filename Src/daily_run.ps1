# Runs every day and at logon (see install.ps1). Refreshes config.json and the base image
# from GitHub, draws the countdown on the image and sets it as the wallpaper. On the
# target date it uninstalls the app instead.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
foreach ($module in 'Config', 'Remote', 'Crypto', 'KeyPrompt', 'Image', 'Wallpaper') {
    Import-Module "$PSScriptRoot/Modules/$module.psm1"
}

$AppDir = Split-Path $PSScriptRoot
$CacheDir = Join-Path $AppDir 'cache'
$ConfigPath = Join-Path $PSScriptRoot 'config.json'
$KeyPath = Join-Path $AppDir 'key.dat'
$LogDir = Join-Path $AppDir 'logs'
$LogFile = Join-Path $LogDir ('daily_run_{0:yyyy-MM-dd_HH-mm-ss}.log' -f (Get-Date))

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

function Get-Download([string]$Url, [long]$MaxBytes = 50MB) {
    # Returns the file's bytes, or $null when it cannot be downloaded.
    try { return , (Get-RemoteBytes $Url $MaxBytes) }
    catch { Write-Log "Not downloaded: $Url ($_)"; return $null }
}

function Update-Config {
    # Returns the repository's config.json, saved locally, or the local one if the
    # repository's copy is unavailable or invalid.
    $local = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $bytes = Get-Download (Get-RawUrl $local 'Src/config.json') 256KB
    if ($null -eq $bytes) { return $local }

    try {
        $remote = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json
        if (-not (Test-Config $remote $local)) { throw 'it is incomplete or names another repository or task' }
    }
    catch {
        Write-Log "Keeping the local config.json, the repository's copy is invalid: $_"
        return $local
    }
    [IO.File]::WriteAllBytes($ConfigPath, $bytes)
    return $remote
}

function Start-Uninstall {
    # uninstall.ps1 deletes this folder, so run a copy of it once this process has exited.
    $copy = Join-Path $env:TEMP 'wallpaper_countdown_uninstall'
    New-Item -ItemType Directory -Force -Path $copy | Out-Null
    Copy-Item -LiteralPath "$PSScriptRoot\uninstall.ps1", "$PSScriptRoot\SetupWindow.ps1" -Destination $copy -Force
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$copy\uninstall.ps1`" -WaitForProcess $PID"
}

function Get-Targets($Config) {
    # Where to show the countdown: as chosen in the installer, else as in config.json.
    $settings = Join-Path $AppDir 'settings.json'
    if (Test-Path $settings) { return (Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json).targets }
    return $Config.wallpaper.targets
}

function Request-Key([byte[]]$Encrypted) {
    # Asks the user for the key at most once every 20 hours, and keeps it only if it
    # decrypts the image. Returns the decrypted image, or $null.
    $askedFile = Join-Path $CacheDir 'key-asked.txt'
    if ((Test-Path $askedFile) -and (Get-Item $askedFile).LastWriteTime -gt (Get-Date).AddHours(-20)) { return $null }
    Set-Content -LiteralPath $askedFile -Value (Get-Date -Format s)

    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        $key = Read-KeyFromUser -WrongKey:($attempt -gt 0)
        if (-not $key) { return $null }
        try { $image = Unprotect-WpeBytes $Encrypted $key }
        catch { Write-Log "The typed key was rejected: $_"; continue }
        Save-WpeKey $KeyPath $key
        Write-Log 'Saved the new image key.'
        return , $image
    }
    return $null
}

function Get-RemoteImage([string]$Url) {
    # Returns the image's bytes, or $null. A URL ending in ".enc" is an encrypted image,
    # made with docs/index.html: the stored key opens it, and if it does not, the user is
    # asked for the key. Any other URL is a plain image.
    $image = Get-Download $Url
    if ($null -ne $image -and $Url.EndsWith('.enc', [StringComparison]::OrdinalIgnoreCase)) {
        $encrypted = $image
        $image = $null
        if (Test-Path $KeyPath) {
            try { $image = Unprotect-WpeBytes $encrypted (Read-WpeKey $KeyPath) }
            catch { Write-Log "The stored key did not open the image: $_" }
        }
        if ($null -eq $image) { $image = Request-Key $encrypted }
    }

    if ($null -eq $image -or -not (Test-ImageBytes $image)) { return $null }
    return , $image
}

function Get-BaseImage($Config) {
    # Returns the path of the image to draw on: a fresh download, else the last one,
    # else the copy that came with the installation.
    $imagePath = Get-SafeImagePath $Config.github.imagePath
    if (-not $imagePath) { throw "Unsupported github.imagePath: $($Config.github.imagePath)" }

    $lastDownload = Join-Path $CacheDir 'base-image'
    $image = Get-RemoteImage (Get-RawUrl $Config $imagePath)
    if ($null -ne $image) {
        [IO.File]::WriteAllBytes($lastDownload, $image)
        return $lastDownload
    }
    if (Test-Path $lastDownload) { return $lastDownload }
    if ($imagePath.EndsWith('.enc', [StringComparison]::OrdinalIgnoreCase)) {
        # The copy that came with the installation is encrypted too: open it with the key.
        $installed = Join-Path $AppDir $imagePath
        if ((Test-Path -LiteralPath $installed) -and (Test-Path $KeyPath)) {
            try {
                $image = Unprotect-WpeBytes ([IO.File]::ReadAllBytes($installed)) (Read-WpeKey $KeyPath)
                if (Test-ImageBytes $image) {
                    [IO.File]::WriteAllBytes($lastDownload, $image)
                    return $lastDownload
                }
            }
            catch { Write-Log "The stored key did not open the installed image: $_" }
        }
        throw "The encrypted image $imagePath could not be opened: it was not downloaded, or no key was given."
    }
    return Join-Path $AppDir $imagePath
}

New-Item -ItemType Directory -Force -Path $LogDir, $CacheDir | Out-Null
Get-ChildItem $LogDir -Filter 'daily_run_*.log' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item

try {
    $config = Update-Config
    $days = Get-DaysRemaining $config
    if ($days -le 0) {
        Write-Log 'The countdown is over; uninstalling.'
        Start-Uninstall
        exit 0
    }

    $text = $config.wallpaper.text.Replace('{days}', $days)
    $wallpaper = Join-Path $CacheDir 'wallpaper.png'
    Export-CountdownImage (Get-BaseImage $config) $wallpaper $text

    $targets = Get-Targets $config
    if ($targets.desktop -ne $false) {
        # A copy with a new name each time: for a path it already shows, Windows can keep
        # the old picture on the desktop although the file changed.
        $desktopFile = Join-Path $CacheDir ('desktop-{0:yyyyMMddHHmmss}.png' -f (Get-Date))
        Copy-Item -LiteralPath $wallpaper -Destination $desktopFile
        Set-DesktopWallpaper $desktopFile
        Get-ChildItem -LiteralPath $CacheDir -Filter 'desktop-*.png' | Where-Object FullName -NE $desktopFile |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Log 'Desktop wallpaper set.'
    }
    if ($targets.lockScreen -eq $true) {
        Set-LockScreenImage $wallpaper
        # Tells uninstall.ps1 to restore the lock screen.
        Set-Content -LiteralPath (Join-Path $CacheDir 'lockscreen-applied.flag') -Value ''
        Write-Log 'Lock screen set.'
    }
}
catch {
    Write-Log "Failed: $_"
    exit 1
}
