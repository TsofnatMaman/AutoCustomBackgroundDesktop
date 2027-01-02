# Runs every day and at logon (see install.ps1). Refreshes config.json from GitHub, picks
# the day's image from the pictures of the folder that its schedule gives for the day (and, if
# asked, its subfolders) in the order of their names, one per day and round again after the
# last, downloads just that image and sets it as the wallpaper. The only picture kept on the
# computer is today's, in %TEMP%. Then it offers the user a new version of the program, if a
# signed one was published (see Modules/Update.psm1).
param([string]$AppDir = "$PSScriptRoot\..")   # the installed app: its config, key, settings and logs

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
foreach ($module in 'Config', 'Schedule', 'Remote', 'Crypto', 'KeyPrompt', 'Image', 'Wallpaper', 'Update', 'UpdatePrompt') {
    Import-Module "$PSScriptRoot/Modules/$module.psm1"
}

$CacheDir = Join-Path $AppDir 'cache'
$ImagesDir = Join-Path $env:TEMP 'wallpaper_rotation_images'
$ConfigPath = Join-Path $AppDir 'Src\config.json'
$SettingsPath = Join-Path $AppDir 'settings.json'
$KeyPath = Join-Path $AppDir 'key.dat'
$EmailPath = Join-Path $AppDir 'email.txt'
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
        if (-not (Test-Schedule $remote)) { throw 'none of its schedule rules can be used' }
    }
    catch {
        Write-Log "Keeping the local config.json, the repository's copy is invalid: $_"
        return $local
    }
    [IO.File]::WriteAllBytes($ConfigPath, $bytes)
    return $remote
}

function Send-Installation($Config) {
    # Registers the installation, with the address typed in the installer, once. Until that
    # succeeds, the next runs try again.
    if (-not (Test-Path -LiteralPath $EmailPath)) { return }
    try {
        Send-Registration $Config @{ action = 'התקנה'; email = (Get-Content -LiteralPath $EmailPath -Raw -Encoding UTF8).Trim() }
        # Tells uninstall.ps1 to register the removal too.
        Set-Content -LiteralPath (Join-Path $CacheDir 'registered.flag') -Value ''
        Remove-Item -LiteralPath $EmailPath
        Write-Log 'The registration was sent.'
    }
    catch { Write-Log "The registration was not sent: $_" }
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
    # made with the website's encryption page: the stored key opens it, and if it does not,
    # the user is asked for the key. Any other URL is a plain image.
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
    # The repository path of today's image, e.g. "backgrounds/3.jpg". It comes from the first
    # folder that has images, of the schedule rules that cover today, the most specific first
    # (see Schedule.psm1). The folders are listed on GitHub, so added and deleted files count
    # at once.
    $today = Get-Date
    $schedule = Get-ScheduleFolders $Config $today
    foreach ($note in $schedule.Notes) { Write-Log $note }

    foreach ($folder in $schedule.Folders) {
        $from = "$($folder.Dir)$(if ($folder.Subfolders) { ' and its subfolders' }) ($($folder.Source))"
        try { $name = Select-DailyImage (Get-RemoteFileNames $Config $folder.Dir -Recurse:$folder.Subfolders) $today $folder.Place }
        catch { Write-Log "Cannot list $from`: $_"; continue }
        if ($name) {
            Write-Log "Today's image, from $from`: $name"
            return "$($folder.Dir)/$name"
        }
        Write-Log "No images (jpg, jpeg, png or bmp) in $from."
    }
    throw 'no schedule rule has an image for today'
}

function Update-Program($Config) {
    # Installs a newer version of the program, for the next runs, if the user agrees. A user
    # who puts it off is asked again after 3 days; one who does not answer, in the next run.
    $src = Join-Path $AppDir 'Src'
    $keyFile = Join-Path $src 'update-key.xml'
    if (-not (Test-Path -LiteralPath $keyFile)) { return }   # no updates are signed for this installation
    $postponedFile = Join-Path $CacheDir 'update-postponed.txt'
    if ((Test-Path $postponedFile) -and (Get-Item $postponedFile).LastWriteTime -gt (Get-Date).AddDays(-3)) { return }
    $bytes = Get-Download (Get-RawUrl $Config 'release/update.json') 256KB
    if ($null -eq $bytes) { return }

    $staging = Join-Path $AppDir 'Src.new'
    try {
        $release = Read-Release $bytes (Get-Content -LiteralPath $keyFile -Raw)
        Assert-Release $release $Config
        $installedVersion = Get-ProgramVersion $src
        if ($release.version -le $installedVersion) { return }
        # Also when the new settings came in a version that this computer skipped.
        $newSettings = $release.settingsVersion -gt $installedVersion
        # Downloaded and checked first, so the user is asked only about what can be installed.
        Save-Release $Config $release $staging
        $answer = Read-UpdateAnswer $release.version $release.notes -NewSettings:$newSettings
        Write-Log "Version $($release.version) was offered. The answer: $answer."
        if ($answer -eq 'Later') { Set-Content -LiteralPath $postponedFile -Value (Get-Date -Format s) }
        if ($answer -ne 'Update') { return }
        Install-Release $AppDir $staging
        Write-Log "Updated to version $($release.version)."
        # Not waited for: saving the settings runs this task again.
        if ($newSettings) { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$src\install.ps1`" -ChangeSettings" }
    }
    catch { Write-Log "The program was not updated: $_" }
    finally { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
}

New-Item -ItemType Directory -Force -Path $LogDir, $CacheDir, $ImagesDir | Out-Null
Get-ChildItem $LogDir -Filter 'daily_run_*.log' | Sort-Object Name -Descending | Select-Object -Skip 30 | Remove-Item

$exitCode = 0
$config = $null
try {
    $config = Update-Config
    Send-Installation $config
    # Today's image replaces the last one. If it cannot be downloaded, the last one stays.
    $wallpaper = Join-Path $ImagesDir 'wallpaper.png'
    try { $image = Get-RemoteImage (Get-RawUrl $config (Get-ImagePath $config)) }
    catch { Write-Log "Today's image was not found: $_"; $image = $null }
    if ($null -ne $image) { Export-WallpaperImage $image $wallpaper }
    elseif (-not (Test-Path -LiteralPath $wallpaper)) { throw 'No image could be downloaded, and there is no earlier one.' }

    # Where to show the wallpaper, as chosen in the installer.
    $targets = (Get-Content -LiteralPath $SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json).targets
    if ($targets.desktop) {
        # A copy with a new name each time: for a path it already shows, Windows can keep
        # the old picture on the desktop although the file changed.
        $desktopFile = Join-Path $ImagesDir ('desktop-{0:yyyyMMddHHmmss}.png' -f (Get-Date))
        Copy-Item -LiteralPath $wallpaper -Destination $desktopFile
        Set-DesktopWallpaper $desktopFile
        Get-ChildItem -LiteralPath $ImagesDir -Filter 'desktop-*.png' | Where-Object FullName -NE $desktopFile |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Write-Log 'Desktop wallpaper set.'
    }
    if ($targets.lockScreen) {
        Set-LockScreenImage $wallpaper
        # Tells uninstall.ps1 to restore the lock screen.
        Set-Content -LiteralPath (Join-Path $CacheDir 'lockscreen-applied.flag') -Value ''
        Write-Log 'Lock screen set.'
    }
}
catch {
    Write-Log "Failed: $_"
    $exitCode = 1
}
# Last, so that the wallpaper does not wait for the answer; also after a failure, which the
# new version may fix.
if ($config) { Update-Program $config }
exit $exitCode
