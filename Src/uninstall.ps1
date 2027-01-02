# Removes the app for the current Windows user: clears the desktop wallpaper if it is
# the app's picture, restores the lock screen if the app changed it, removes the scheduled
# task and deletes the app folder and the app's entry in Settings > Installed apps.
#
#   uninstall.exe           asks for confirmation, then shows the steps as they run.
#   uninstall.exe -Silent   removes the app without a window.
#
# The installed copy of this script is what Settings runs, and uninstall.exe too: an EXE can be
# older than the installed version, which knows best what it has to remove. The code in the EXE
# is for when that copy is missing or damaged. The copy can delete its own folder: PowerShell has
# already read the file.
param([switch]$Silent)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 'Tls12'
# This version's folder, or else the other version's (countdown and rotation): the user has
# one of them at a time, and either uninstaller removes whichever is installed.
$AppDir = @('.wallpaper_rotation', '.wallpaper_countdown') | ForEach-Object { Join-Path $env:APPDATA $_ } |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $AppDir) { $AppDir = Join-Path $env:APPDATA '.wallpaper_rotation' }
$RegisteredFlag = Join-Path $AppDir 'cache\registered.flag'   # see daily_run.ps1
$AppEntry = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$(Split-Path $AppDir -Leaf)"   # see install.ps1
$LogFile = Join-Path $env:TEMP 'wallpaper_rotation_uninstall.log'
$Account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$ExitCode = 1
$Window = $null
. "$PSScriptRoot\SetupWindow.ps1"

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

function Test-AppWallpaper {
    # Whether the desktop shows a picture of the app, and not one of the user's own. The app
    # keeps its picture in a folder of its own in TEMP or, in earlier versions, in the app folder.
    $current = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper
    return $current -match '\\(wallpaper_(countdown|rotation)_images|\.wallpaper_(countdown|rotation)\\cache)\\'
}

function Get-AppTask {
    # The user's scheduled task that runs the app in $AppDir, if there is one.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    return Get-ScheduledTask -TaskName "*-$sid" |
        Where-Object { $_.Actions.Arguments -eq "`"$AppDir\Src\run_hidden.vbs`"" }
}

function Send-Removal {
    # Registers the removal of an installation that was registered; Show-Confirm tells the user.
    # The app is removed also when this fails.
    if (-not (Test-Path $RegisteredFlag)) { return }
    try {
        Import-Module (Join-Path $AppDir 'Src\Modules\Remote.psm1')
        $config = Get-Content -LiteralPath (Join-Path $AppDir 'Src\config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        Send-Registration $config @{ action = 'הסרה' }
        Remove-Item -LiteralPath $RegisteredFlag
    }
    catch { Write-Log "The removal was not registered: $_" }
}

function Test-Script([string]$Path) {
    # Whether a script is there and whole enough to run.
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $errors = $null
    [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors) | Out-Null
    return -not $errors
}

$UninstallSteps = @(
    @{
        Name   = 'החזרת רקע שולחן העבודה'
        Action = {
            if (-not (Test-AppWallpaper)) { return 'Skipped' }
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
            $task = Get-AppTask
            if (-not $task) { return 'Skipped' }
            $task | Unregister-ScheduledTask -Confirm:$false
        }
    }
    @{
        Name   = 'מחיקת הקבצים'
        Action = {
            # The task runs a file in this folder, and uninstalling again needs the folder.
            if (Get-AppTask) { throw 'The scheduled task was not removed, so the files are kept. Uninstall again to retry.' }
            Send-Removal
            foreach ($name in 'wallpaper_rotation_images', 'wallpaper_countdown_images') {
                Remove-Item -LiteralPath (Join-Path $env:TEMP $name) -Recurse -Force -ErrorAction SilentlyContinue
            }
            Remove-Item -LiteralPath $AppDir -Recurse -Force
            # Last, so that a failed uninstall can be retried from Settings.
            if (Test-Path -LiteralPath $AppEntry) { Remove-Item -LiteralPath $AppEntry -Recurse }
        }
    }
)

function Uninstall-App {
    # Runs every step even if one fails, so as much as possible is removed.
    if (Invoke-Steps $UninstallSteps 'מסירים את זרקור של השראה' -ContinueOnError) {
        Write-Log 'Uninstalled.'
        $script:ExitCode = 0
    }
    else { Write-Log 'Could not uninstall completely.' }
}

function Show-Confirm {
    Show-Page 'הסרת זרקור של השראה' '' @(
        (New-Label "זרקור של השראה יוסר מהמחשב עבור $Account." 11)
        (New-Label 'התמונה תוסר מהרקע, העדכון היומי יבוטל וקבצי התוכנה יימחקו.' 11)
    )
    Set-Buttons 'הסרה' { Start-Uninstall } 'ביטול' { $Window.Form.Close() }
}

function Start-Uninstall {
    $Window.Busy = $true
    Uninstall-App
    $Window.Busy = $false
    if ($ExitCode -eq 0) { Set-Header 'הוסר בהצלחה' 'זרקור של השראה הוסר מהמחשב.' }
    else {
        Set-Header 'ההסרה לא הושלמה' 'חלק מהשלבים נכשלו.'
        Set-Status "פרטים ביומן: $LogFile"
    }
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

function Show-NotInstalled {
    Show-Page 'אין מה להסיר' '' @((New-Label "זרקור של השראה אינו מותקן עבור $Account." 11))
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

# This is uninstall.exe when PowerShell is not the program that runs.
$fromExe = (Get-Process -Id $PID).ProcessName -notin 'powershell', 'powershell_ise', 'pwsh'
$installedScript = Join-Path $AppDir 'Src\uninstall.ps1'
if ($fromExe -and (Test-Script $installedScript) -and (Test-Script (Join-Path $AppDir 'Src\SetupWindow.ps1'))) {
    Write-Log 'Running the uninstaller of the installed version.'
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$installedScript`"$(if ($Silent) { ' -Silent' })"
    exit (Start-Process powershell.exe -WindowStyle Hidden -Wait -PassThru -ArgumentList $arguments).ExitCode
}

if ($Silent) {
    if ($installed) { Uninstall-App }
}
else {
    $Window = New-SetupWindow 'הסרת זרקור של השראה' "$PSScriptRoot\icons\uninstall.ico"
    $Window.Form.add_Shown({ if ($installed) { Show-Confirm } else { Show-NotInstalled } })
    [Windows.Forms.Application]::Run($Window.Form)
}
exit $ExitCode
