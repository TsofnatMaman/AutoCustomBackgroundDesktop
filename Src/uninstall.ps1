# Removes the app for the current Windows user: clears the wallpaper, restores the lock
# screen if the app changed it, removes the scheduled task and deletes the app folder.
#
#   uninstall.exe           asks for confirmation, then shows the steps as they run.
#   uninstall.exe -Silent   removes the app without a window.
param([switch]$Silent)

$ErrorActionPreference = 'Stop'
# This version's folder, or else the other version's (countdown and rotation): the user has
# one of them at a time, and either uninstaller removes whichever is installed.
$AppDir = @('.wallpaper_rotation', '.wallpaper_countdown') | ForEach-Object { Join-Path $env:APPDATA $_ } |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $AppDir) { $AppDir = Join-Path $env:APPDATA '.wallpaper_rotation' }
$LogFile = Join-Path $env:TEMP 'wallpaper_rotation_uninstall.log'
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
            foreach ($name in 'wallpaper_rotation_images', 'wallpaper_countdown_images') {
                Remove-Item -LiteralPath (Join-Path $env:TEMP $name) -Recurse -Force -ErrorAction SilentlyContinue
            }
            Remove-Item -LiteralPath $AppDir -Recurse -Force
        }
    }
)

function Uninstall-App {
    # Runs every step even if one fails, so as much as possible is removed.
    if (Invoke-Steps $UninstallSteps 'מסירים את החלפת הרקע' -ContinueOnError) {
        Write-Log 'Uninstalled.'
        $script:ExitCode = 0
    }
    else { Write-Log 'Could not uninstall completely.' }
}

function Show-Confirm {
    Show-Page 'הסרת החלפת הרקע' '' @(
        (New-Label "החלפת הרקע תוסר מהמחשב עבור $Account." 11)
        (New-Label 'הרקע יחזור לרקע רגיל, העדכון היומי יבוטל וקבצי התוכנה יימחקו.' 11)
    )
    Set-Buttons 'הסרה' { Start-Uninstall } 'ביטול' { $Window.Form.Close() }
}

function Start-Uninstall {
    $Window.Busy = $true
    Uninstall-App
    $Window.Busy = $false
    if ($ExitCode -eq 0) { Set-Header 'הוסר בהצלחה' 'החלפת הרקע הוסרה מהמחשב.' }
    else {
        Set-Header 'ההסרה לא הושלמה' 'חלק מהשלבים נכשלו.'
        Set-Status "פרטים ביומן: $LogFile"
    }
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

function Show-NotInstalled {
    Show-Page 'אין מה להסיר' '' @((New-Label "החלפת הרקע אינה מותקנת עבור $Account." 11))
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

if ($Silent) {
    if ($installed) { Uninstall-App }
}
else {
    $Window = New-SetupWindow 'הסרת החלפת הרקע'
    $Window.Form.add_Shown({ if ($installed) { Show-Confirm } else { Show-NotInstalled } })
    [Windows.Forms.Application]::Run($Window.Form)
}
exit $ExitCode
