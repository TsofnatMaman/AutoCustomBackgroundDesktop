# Removes the app for the current Windows user: clears the wallpaper, restores the lock
# screen if the app changed it, removes the scheduled task and deletes the app folder.
#
#   uninstall.exe           asks for confirmation, then shows the steps as they run.
#   uninstall.exe -Silent   removes the app without a window.
#
# daily_run.ps1 also starts it when the countdown is over, silently, from a copy in TEMP.
param(
    [switch]$Silent,
    # The daily run that started this; its files are deleted only after it exits.
    [int]$WaitForProcess
)

$ErrorActionPreference = 'Stop'
# This version's folder, or else the other version's (countdown and rotation): the user has
# one of them at a time, and either uninstaller removes whichever is installed.
$AppDir = @('.wallpaper_countdown', '.wallpaper_rotation') | ForEach-Object { Join-Path $env:APPDATA $_ } |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $AppDir) { $AppDir = Join-Path $env:APPDATA '.wallpaper_countdown' }
$LogFile = Join-Path $env:TEMP 'wallpaper_countdown_uninstall.log'
$Account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$ExitCode = 1
$Window = $null
. "$PSScriptRoot\SetupWindow.ps1"

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

$UninstallSteps = @(
    @{
        Name   = 'החזרת רקע שולחן העבודה'
        Action = {
            Import-Module (Join-Path $AppDir 'Src\Modules\Wallpaper.psm1')
            Set-ItemProperty 'HKCU:\Control Panel\Colors' -Name Background -Value '0 0 0'
            Set-DesktopWallpaper ''
        }
    }
    @{
        Name   = 'החזרת מסך הנעילה'
        Action = {
            if (-not (Test-Path (Join-Path $AppDir 'cache\lockscreen-applied.flag'))) { return 'Skipped' }
            Import-Module (Join-Path $AppDir 'Src\Modules\Wallpaper.psm1')
            $stockImage = Get-ChildItem "$env:WINDIR\Web\Screen" -Filter *.jpg | Select-Object -First 1
            Set-LockScreenImage $stockImage.FullName
        }
    }
    @{
        Name   = 'הסרת העדכון היומי'
        Action = {
            $config = Get-Content (Join-Path $AppDir 'Src\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            Unregister-ScheduledTask -TaskName "$($config.system.taskName)-$sid" -Confirm:$false
        }
    }
    @{
        Name   = 'מחיקת הקבצים'
        Action = {
            foreach ($name in 'wallpaper_countdown_images', 'wallpaper_rotation_images') {
                Remove-Item -LiteralPath (Join-Path $env:TEMP $name) -Recurse -Force -ErrorAction SilentlyContinue
            }
            Remove-Item -LiteralPath $AppDir -Recurse -Force
        }
    }
)

function Uninstall-App {
    # Runs every step even if one fails, so as much as possible is removed.
    if (Invoke-Steps $UninstallSteps 'מסירים את הספירה לאחור' -ContinueOnError) {
        Write-Log 'Uninstalled.'
        $script:ExitCode = 0
    }
    else { Write-Log 'Could not uninstall completely.' }
}

function Show-Confirm {
    Show-Page 'הסרת הספירה לאחור' '' @(
        (New-Label "הספירה לאחור תוסר מהמחשב עבור $Account." 11)
        (New-Label 'הרקע יחזור לרקע רגיל, העדכון היומי יבוטל וקבצי התוכנה יימחקו.' 11)
    )
    Set-Buttons 'הסרה' { Start-Uninstall } 'ביטול' { $Window.Form.Close() }
}

function Start-Uninstall {
    $Window.Busy = $true
    Uninstall-App
    $Window.Busy = $false
    if ($ExitCode -eq 0) { Set-Header 'הוסר בהצלחה' 'הספירה לאחור הוסרה מהמחשב.' }
    else {
        Set-Header 'ההסרה לא הושלמה' 'חלק מהשלבים נכשלו.'
        Set-Status "פרטים ביומן: $LogFile"
    }
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

function Show-NotInstalled {
    Show-Page 'אין מה להסיר' '' @((New-Label "הספירה לאחור אינה מותקנת עבור $Account." 11))
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

# The app lives in the profile of the user it was installed for. Run as anyone else
# (for example with "Run as administrator" and another account's password), there is
# nothing to remove.
$installed = Test-Path $AppDir
if (-not $installed) {
    Write-Log "Not installed for $Account."
    $ExitCode = 0
}

if ($Silent -or $WaitForProcess) {
    if ($WaitForProcess) { Wait-Process -Id $WaitForProcess -Timeout 120 -ErrorAction SilentlyContinue }
    if ($installed) { Uninstall-App }
    # The temporary copy that daily_run.ps1 started.
    if ($WaitForProcess) { Remove-Item -LiteralPath $PSScriptRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
else {
    $Window = New-SetupWindow 'הסרת שעון הספירה לאחור'
    $Window.Form.add_Shown({ if ($installed) { Show-Confirm } else { Show-NotInstalled } })
    [Windows.Forms.Application]::Run($Window.Form)
}
exit $ExitCode
