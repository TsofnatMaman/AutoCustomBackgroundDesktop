# Runs every day and at logon (see install.ps1). Refreshes config.json from GitHub, picks
# the day's image from the pictures of the repository's image folder (and, if asked, its
# subfolders) in the order of their names, one per day and round again after the last,
# downloads just that image and sets it as the wallpaper. The only picture kept on the
# computer is today's, in %TEMP%.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
foreach ($module in 'Config', 'Schedule', 'Remote', 'Crypto', 'KeyPrompt', 'Image', 'Wallpaper') {
    Import-Module "$PSScriptRoot/Modules/$module.psm1"
}

$AppDir = Split-Path $PSScriptRoot
$CacheDir = Join-Path $AppDir 'cache'
$ImagesDir = Join-Path $env:TEMP 'wallpaper_rotation_images'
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

function Get-Targets($Config) {
    # Where to show the wallpaper: as chosen in the installer, else as in config.json.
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

function Get-ImagePath($Config) {
    # The repository path of today's image, e.g. "backgrounds/3.jpg". The folder is listed
    # on GitHub, so added and deleted files count at once. It is the folder of the schedule
    # rule that covers today (see Schedule.psm1) or else github.imageDir; if the rule's
    # folder is missing or empty, github.imageDir.
    $folder = Get-SafeImageDir $Config.github.imageDir
    if (-not $folder) { throw "Unsupported github.imageDir: $($Config.github.imageDir)" }
    $subfolders = $Config.github.includeSubfolders -eq $true
    $today = Get-Date

    $plan = Get-ScheduleFolder $Config $today
    foreach ($note in $plan.Notes) { Write-Log $note }
    if ($plan.Dir) {
        $ruleSubfolders = if ($null -ne $plan.Subfolders) { $plan.Subfolders } else { $subfolders }
        try {
            $names = Get-RemoteFileNames $Config $plan.Dir -Recurse:$ruleSubfolders
            $name = Select-DailyImage $names $today $plan.PeriodStart
            if ($name) {
                Write-Log "Today's image, from the schedule rule ""$($plan.RuleName)"": $($plan.Dir)/$name"
                return "$($plan.Dir)/$name"
            }
            Write-Log "The folder $($plan.Dir) of the schedule rule ""$($plan.RuleName)"" has no images; using $folder."
        }
        catch { Write-Log "The folder $($plan.Dir) of the schedule rule ""$($plan.RuleName)"" cannot be listed ($_); using $folder." }
    }

    $name = Select-DailyImage (Get-RemoteFileNames $Config $folder -Recurse:$subfolders) $today
    if (-not $name) { throw "There are no images (jpg, jpeg, png or bmp) in $folder$(if ($subfolders) { ' or its subfolders' })." }
    Write-Log "Today's image: $folder/$name"
    return "$folder/$name"
}

New-Item -ItemType Directory -Force -Path $LogDir, $CacheDir, $ImagesDir | Out-Null
Get-ChildItem $LogDir -Filter 'daily_run_*.log' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item

try {
    $config = Update-Config
    # Today's image replaces the last one. If it cannot be downloaded, the last one stays.
    $wallpaper = Join-Path $ImagesDir 'wallpaper.png'
    try { $image = Get-RemoteImage (Get-RawUrl $config (Get-ImagePath $config)) }
    catch { Write-Log "Today's image was not found: $_"; $image = $null }
    if ($null -ne $image) { Export-WallpaperImage $image $wallpaper }
    elseif (-not (Test-Path -LiteralPath $wallpaper)) { throw 'No image could be downloaded, and there is no earlier one.' }

    $targets = Get-Targets $config
    if ($targets.desktop -ne $false) {
        # A copy with a new name each time: for a path it already shows, Windows can keep
        # the old picture on the desktop although the file changed.
        $desktopFile = Join-Path $ImagesDir ('desktop-{0:yyyyMMddHHmmss}.png' -f (Get-Date))
        Copy-Item -LiteralPath $wallpaper -Destination $desktopFile
        Set-DesktopWallpaper $desktopFile
        Get-ChildItem -LiteralPath $ImagesDir -Filter 'desktop-*.png' | Where-Object FullName -NE $desktopFile |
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
