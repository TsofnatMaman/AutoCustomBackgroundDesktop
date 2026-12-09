# Removes the app for the current Windows user: clears the wallpaper, restores the lock
# screen if the app changed it, removes the scheduled task and deletes the app folder.
# Built into uninstall.exe, and started by daily_run.ps1 when the countdown is over.
param(
    # The daily run that started this; its files are deleted only after it exits.
    [int]$WaitForProcess
)

$ErrorActionPreference = 'Stop'
$AppDir = Join-Path $env:APPDATA '.wallpaper_countdown'
$LogFile = Join-Path $env:TEMP 'wallpaper_countdown_uninstall.log'

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

function Show-Message([string]$Text) {
    if ($WaitForProcess) { return }
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($Text, 'Wallpaper Uninstaller') | Out-Null
}

# The app lives in the user's own profile, so an elevated (administrator) run would
# look in the wrong place.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if ([Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Show-Message 'Run uninstall.exe without administrator rights, from the Windows user it was installed for.'
    exit 1
}

if ($WaitForProcess) { Wait-Process -Id $WaitForProcess -Timeout 120 -ErrorAction SilentlyContinue }

try {
    Import-Module (Join-Path $AppDir 'Src\Modules\Wallpaper.psm1')
    Set-ItemProperty 'HKCU:\Control Panel\Colors' -Name Background -Value '0 0 0'
    Set-DesktopWallpaper ''
    if (Test-Path (Join-Path $AppDir 'cache\lockscreen-applied.flag')) {
        $stockImage = Get-ChildItem "$env:WINDIR\Web\Screen" -Filter *.jpg | Select-Object -First 1
        Set-LockScreenImage $stockImage.FullName
    }
}
catch { Write-Log "Could not reset the wallpaper: $_" }

try {
    $config = Get-Content (Join-Path $AppDir 'Src\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Unregister-ScheduledTask -TaskName "$($config.system.taskName)-$($identity.User.Value)" -Confirm:$false
}
catch { Write-Log "Could not remove the scheduled task: $_" }

try {
    if (Test-Path $AppDir) { Remove-Item -LiteralPath $AppDir -Recurse -Force }
    # Where earlier versions kept their logs.
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'WallpaperCountdown') -Recurse -Force -ErrorAction SilentlyContinue
    # The temporary copy that daily_run.ps1 started.
    if ($WaitForProcess) { Remove-Item -LiteralPath $PSCommandPath -Force }
    Write-Log 'Uninstalled.'
    Show-Message 'The countdown wallpaper was removed.'
}
catch {
    Write-Log "Could not delete ${AppDir}: $_"
    Show-Message "Could not delete ${AppDir}: $_"
    exit 1
}
