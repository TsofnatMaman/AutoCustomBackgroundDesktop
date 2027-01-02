# End-to-end test on a disposable Windows machine (the CI runner). It runs the built
# install.exe and uninstall.exe for the signed-in user, without administrator rights as a
# double-click would, clicks through their windows and takes screenshots of them, so it
# changes that user's wallpaper, tasks and profile. Never run it on your own computer.
param(
    [Parameter(Mandatory)][string]$Repository,    # owner/name, for the install from GitHub
    [Parameter(Mandatory)][string]$Branch,
    [Parameter(Mandatory)][string]$ExeDir,        # built by scripts/build_exe.ps1
    [Parameter(Mandatory)][string]$ScreenshotDir
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing, System.IO.Compression.FileSystem
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class E2EMouse {
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }
}
'@

$RepoRoot = Split-Path $PSScriptRoot
Import-Module "$RepoRoot\Src\Modules\Crypto.psm1"
Import-Module "$PSScriptRoot\SignedRelease.psm1"
$AccessKey = 'e2e-access-key-2468'
$AppDir = Join-Path $env:APPDATA '.wallpaper_rotation'
$Sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$TaskName = "ChangeWallpaperEveryDay-$Sid"
$AppEntry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\.wallpaper_rotation'
# The other version of the app, which an installation replaces.
$OtherAppDir = Join-Path $env:APPDATA '.wallpaper_countdown'
$OtherAppEntry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\.wallpaper_countdown'
$InstallLog = Join-Path $env:USERPROFILE 'AppData\Local\Temp\wallpaper_rotation_install.log'
$UninstallLog = Join-Path $env:TEMP 'wallpaper_rotation_uninstall.log'
# What the stand-in for the form got (see New-Package), a line of JSON each time.
$SentFile = Join-Path $env:APPDATA 'e2e_sent.txt'
$InstallTitle = 'התקנת זרקור של השראה'
$UninstallTitle = 'הסרת זרקור של השראה'
$failures = 0
New-Item -ItemType Directory -Force -Path $ScreenshotDir | Out-Null

function Test-That([string]$Description, [scriptblock]$Condition) {
    $passed = try { [bool](& $Condition) } catch { $false }
    if ($passed) { Write-Host "  ok     $Description" }
    else { Write-Host "  FAILED $Description"; $script:failures++ }
}

function Get-Log([string]$Path) {
    if (Test-Path $Path) { Get-Content $Path -Raw -Encoding UTF8 } else { '' }
}

function Show-Log([string]$Path) {
    (Get-Log $Path) -split "`r?`n" | Where-Object { $_ } | ForEach-Object { Write-Host "    | $_" }
}

function New-Package([switch]$Encrypted, [switch]$WithForm) {
    # A ZIP like GitHub's of this checkout. Its repository does not exist, so the installed
    # app gets a stand-in for Remote.psm1 that serves the pictures from a folder of its own.
    $staging = Join-Path $env:TEMP "e2e_package_$([guid]::NewGuid())"
    $folder = Join-Path $staging 'AutoCustomBackgroundDesktop-e2e'
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    Copy-Item "$RepoRoot\Src", "$RepoRoot\backgrounds" -Destination $folder -Recurse
    $config = Get-Content "$folder\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $config.github.username = 'e2e-no-such-user-0'
    # The installer asks for an address only for the form's owner. The stand-in below keeps it.
    if ($WithForm) { $config.registration.owner = $config.github.username }
    if ($Encrypted) {
        # The only picture is encrypted, as the website's encryption page does.
        $imageDir = (($config.schedule.rules | Where-Object when -EQ '* * * *').dir -replace '/', '\')
        $file = Get-ChildItem "$folder\$imageDir" -File | Sort-Object Name | Select-Object -First 1
        $picture = [IO.File]::ReadAllBytes($file.FullName)
        Get-ChildItem "$folder\backgrounds" -Force | Remove-Item -Recurse -Force
        New-Item -ItemType Directory -Force -Path "$folder\$imageDir" | Out-Null
        [IO.File]::WriteAllBytes("$folder\$imageDir\$($file.Name).enc", (Protect-WpeBytes $picture $AccessKey))
    }
    $config | ConvertTo-Json -Depth 5 | Set-Content "$folder\Src\config.json" -Encoding UTF8
    Copy-Item "$folder\backgrounds" -Destination "$folder\Src\e2e_remote\backgrounds" -Recurse
    Set-Content "$folder\Src\Modules\Remote.psm1" -Encoding UTF8 -Value @'
function Get-RawUrl($Config, [string]$File) { $File }
function Get-RemoteBytes([string]$Url, [long]$MaxBytes) {
    $path = Join-Path "$PSScriptRoot\..\e2e_remote" $Url
    if (-not (Test-Path -LiteralPath $path)) { throw "404: $Url" }
    return , [IO.File]::ReadAllBytes($path)
}
function Get-RemoteFileNames($Config, [string]$Folder, [switch]$Recurse) {
    return @(Get-ChildItem -LiteralPath (Join-Path "$PSScriptRoot\..\e2e_remote" $Folder) -File | ForEach-Object Name)
}
function Send-Registration($Config, [hashtable]$Answers) { $Answers | ConvertTo-Json -Compress | Add-Content "$env:APPDATA\e2e_sent.txt" -Encoding UTF8 }
Export-ModuleMember -Function Get-RawUrl, Get-RemoteBytes, Get-RemoteFileNames, Send-Registration
'@

    $zip = "$staging.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($folder, $zip, 'Optimal', $true)
    Remove-Item $staging -Recurse -Force
    return $zip
}

function Start-Exe([string]$Name, [string]$Arguments) {
    # Starts it without administrator rights: this test runs as an administrator, and
    # runas' "Basic User" level keeps the Administrators group for "deny only", as Windows
    # does for a program started from the desktop. runas does not quote, so the arguments
    # must have no spaces.
    $exe = Join-Path $ExeDir "$Name.exe"
    $running = @(Get-Process -Name $Name -ErrorAction SilentlyContinue).Id
    runas /trustlevel:0x20000 "$exe $Arguments" | Out-Null
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $process = Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object Id -NotIn $running | Select-Object -First 1
        if ($process) {
            $null = $process.Handle   # keeps the exit code readable once it ends
            return $process
        }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    throw "$Name.exe did not start."
}

function Wait-Exit($Process, [int]$Seconds = 600) {
    # Returns the exit code, or $null if it was still running.
    if (-not $Process.WaitForExit($Seconds * 1000)) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        return $null
    }
    return $Process.ExitCode
}

# --- Driving a window -----------------------------------------------------------------

function Find-Window([string]$Title, $Process) {
    # The window with this title, of $Process if it is given.
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Title)
    if ($Process) {
        $condition = [Windows.Automation.AndCondition]::new($condition,
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $Process.Id))
    }
    $deadline = (Get-Date).AddSeconds(60)
    do {
        $window = [Windows.Automation.AutomationElement]::RootElement.FindFirst('Children', $condition)
        if ($window) { return $window }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "The window '$Title' did not open."
}

function Wait-Control($Window, [string]$Name, [int]$Seconds = 120) {
    # A visible, enabled control with this text.
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        foreach ($control in $Window.FindAll('Descendants', $condition)) {
            if (-not $control.Current.IsOffscreen -and $control.Current.IsEnabled) { return $control }
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "'$Name' did not appear."
}

function Invoke-Control($Window, [string]$Name, [int]$Seconds = 120) {
    # Clicks it with the mouse, as a user would.
    $area = (Wait-Control $Window $Name $Seconds).Current.BoundingRectangle
    [E2EMouse]::SetForegroundWindow([IntPtr]$Window.Current.NativeWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 300
    [E2EMouse]::Click([int]($area.X + $area.Width / 2), [int]($area.Y + $area.Height / 2))
}

function Enter-Text($Window, [string]$Text) {
    # Types into the window's text box: clicks it, clears it and types.
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $edit = $Window.FindFirst('Descendants', $condition)
        if (-not $edit) { Start-Sleep -Milliseconds 300 }
    } while (-not $edit -and (Get-Date) -lt $deadline)
    if (-not $edit) { throw 'The text box did not appear.' }
    $area = $edit.Current.BoundingRectangle
    [E2EMouse]::SetForegroundWindow([IntPtr]$Window.Current.NativeWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 300
    [E2EMouse]::Click([int]($area.X + $area.Width / 2), [int]($area.Y + $area.Height / 2))
    Start-Sleep -Milliseconds 300
    [Windows.Forms.SendKeys]::SendWait('{END}+{HOME}{DEL}')
    [Windows.Forms.SendKeys]::SendWait($Text)
}

function Save-Screenshot($Window, [string]$Name) {
    Start-Sleep -Milliseconds 800
    $area = $Window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$area.Width, [int]$area.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen([int]$area.X, [int]$area.Y, 0, 0, $bitmap.Size)
        $bitmap.Save((Join-Path $ScreenshotDir "$Name.png"))
    }
    finally { $graphics.Dispose(); $bitmap.Dispose() }
}

# --- Checks ---------------------------------------------------------------------------

function Test-Installed([bool]$LockScreen) {
    Test-That 'only the Src folder was installed' { -not (Get-ChildItem $AppDir -Directory | ForEach-Object Name | Where-Object { $_ -notin 'Src', 'cache', 'logs' }) }
    Test-That 'only today''s picture is kept, in TEMP' { @(Get-ChildItem "$env:TEMP\wallpaper_rotation_images" -Filter 'wallpaper*' ).Count -eq 1 }
    $logs = Get-ChildItem "$AppDir\logs" -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw -Encoding UTF8
    Test-That 'install.ps1 logged success' { (Get-Log $InstallLog) -match 'Installed\.' }
    Test-That 'the task runs daily and at logon' { (Get-ScheduledTask -TaskName $TaskName).Triggers.Count -eq 2 }
    Test-That 'the app is listed in Settings, with an icon' { $entry = Get-ItemProperty $AppEntry; $entry.DisplayName -and $entry.EstimatedSize -gt 0 -and (Test-Path $entry.DisplayIcon) }
    Test-That 'the first run set the desktop wallpaper' { $logs -match 'Desktop wallpaper set' }
    Test-That 'Windows uses it as the desktop wallpaper' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -like '*\wallpaper_rotation_images\desktop-*.png' }
    Test-That "the lock screen choice was saved ($LockScreen)" { (Get-Content "$AppDir\settings.json" -Raw | ConvertFrom-Json).targets.lockScreen -eq $LockScreen }
    Test-That "the lock screen was set only if chosen ($LockScreen)" { (Test-Path "$AppDir\cache\lockscreen-applied.flag") -eq $LockScreen }
}

function Test-NothingLeft {
    Test-That 'the app folder is gone' { -not (Test-Path $AppDir) }
    Test-That 'no staging folder is left' { -not (Test-Path "$AppDir.new") }
    Test-That 'no pictures are left in TEMP' { -not (Test-Path "$env:TEMP\wallpaper_rotation_images") }
    Test-That 'the scheduled task is gone' { -not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) }
    Test-That 'the app is no longer listed in Settings' { -not (Test-Path $AppEntry) }
    Test-That 'no downloaded ZIP is left in TEMP' { -not (Get-ChildItem (Split-Path $InstallLog), $env:TEMP -Filter 'wallpaper_rotation_*.zip' -ErrorAction SilentlyContinue) }
    Test-That 'the desktop wallpaper is cleared' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -eq '' }
}

function Reset-Machine {
    # Also what a failed scenario left, so the next one starts clean.
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $AppDir, "$AppDir.new", $OtherAppDir, $OtherAppEntry, $SentFile, "$env:TEMP\wallpaper_rotation_images", $InstallLog, $UninstallLog, $AppEntry -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem (Split-Path $InstallLog), $env:TEMP -Filter 'wallpaper_rotation_*.zip' -ErrorAction SilentlyContinue | Remove-Item -Force
}

function Close-Window($Window, [string]$Name, [string]$Problem) {
    # After a scenario went wrong: keeps a screenshot of the window, then closes it with
    # its own button, so the program can clean up after itself.
    Write-Host "  $Problem"
    if (-not $Window) { return }
    try {
        Save-Screenshot $Window "$Name-failed"
        Invoke-Control $Window 'סגירה' 10
    }
    catch { Write-Host "  Could not close the window: $_" }
}

Write-Host "Windows user: $env:USERDOMAIN\$env:USERNAME ($Sid)"
Write-Host "explorer.exe sessions: $((Get-Process explorer -ErrorAction SilentlyContinue).SessionId -join ', ')"
Write-Host "This process' session: $((Get-Process -Id $PID).SessionId)"
$groups = Join-Path $env:TEMP 'e2e_groups.csv'
runas /trustlevel:0x20000 "cmd.exe /c whoami /groups /fo csv > $groups" | Out-Null
$deadline = (Get-Date).AddSeconds(15)
while (-not ((Test-Path $groups) -and (Get-Item $groups).Length) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
Start-Sleep -Milliseconds 500
$administrators = Import-Csv $groups -ErrorAction SilentlyContinue | Where-Object 'Group Name' -EQ 'BUILTIN\Administrators'
Write-Host "The EXE files run with BUILTIN\Administrators: $($administrators.Attributes)"
Test-That 'the EXE files run without administrator rights' { $administrators.Attributes -match 'deny only' }

# ---------------------------------------------------------------------------------------
Write-Host "`n== 1. The install wizard, with an e-mail address and the lock screen chosen too"
Reset-Machine
$package = New-Package
$process = Start-Exe install "-Source $(New-Package -WithForm)"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window 'הבא' | Out-Null
    Save-Screenshot $window '1-install-welcome'
    Invoke-Control $window 'הבא'
    Invoke-Control $window 'מסך הנעילה'
    Save-Screenshot $window '2-install-settings'
    Invoke-Control $window 'הבא'
    Wait-Control $window 'הזינו כתובת מייל תקינה שלכם להשלמת ההתקנה' | Out-Null
    Enter-Text $window 'e2e@example.com'
    Wait-Control $window 'התקנה' | Out-Null
    Save-Screenshot $window '2-install-email'
    Invoke-Control $window 'התקנה'
    Start-Sleep -Seconds 1
    Save-Screenshot $window '3-install-progress'
    Wait-Control $window 'סיום' 600 | Out-Null
    Save-Screenshot $window '4-install-done'
    Invoke-Control $window 'סיום'
}
catch { Close-Window $window '1-install' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $InstallLog
Test-That 'install.exe exited with 0' { $exitCode -eq 0 }
Test-Installed $true
Test-That 'the first update sent the registration, and deleted the e-mail address' {
    $sent = @(Get-Content $SentFile -Encoding UTF8)
    $first = $sent[0] | ConvertFrom-Json
    $sent.Count -eq 1 -and $first.action -eq 'התקנה' -and $first.email -eq 'e2e@example.com' -and -not (Test-Path "$AppDir\email.txt")
}

# ---------------------------------------------------------------------------------------
Write-Host "`n== 2. The uninstall window"
$process = Start-Exe uninstall
$window = $null
try {
    $window = Find-Window $UninstallTitle   # of the installed uninstall.ps1, which the EXE runs
    Wait-Control $window 'הסרה' | Out-Null
    Save-Screenshot $window '5-uninstall-confirm'
    Invoke-Control $window 'הסרה'
    Wait-Control $window 'סגירה' 300 | Out-Null
    Save-Screenshot $window '6-uninstall-done'
    Invoke-Control $window 'סגירה'
}
catch { Close-Window $window '2-uninstall' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $UninstallLog
Test-That 'uninstall.exe exited with 0' { $exitCode -eq 0 }
Test-That 'the removal was sent, without the e-mail address' {
    $sent = @(Get-Content $SentFile -Encoding UTF8)
    $last = $sent[-1] | ConvertFrom-Json
    $sent.Count -eq 2 -and $last.action -eq 'הסרה' -and -not $last.email
}
Test-That 'every step succeeded, the lock screen included' { (Get-Log $UninstallLog) -match 'Uninstalled\.' -and (Get-Log $UninstallLog) -notmatch 'Failed:' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 3. A silent install of $Repository@$Branch from GitHub"
Reset-Machine
$exitCode = Wait-Exit (Start-Exe install "-Silent -Source https://github.com/$Repository/archive/refs/heads/$Branch.zip")
Show-Log $InstallLog
Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
Test-That 'install.ps1 logged success' { (Get-Log $InstallLog) -match 'Installed\.' }
Test-That 'uninstall.exe -Silent exited with 0' { (Wait-Exit (Start-Exe uninstall '-Silent')) -eq 0 }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 4. uninstall.exe when nothing is installed"
Reset-Machine
$process = Start-Exe uninstall
$window = $null
try {
    $window = Find-Window $UninstallTitle $process
    Wait-Control $window 'סגירה' | Out-Null
    Save-Screenshot $window '8-uninstall-not-installed'
    Invoke-Control $window 'סגירה'
}
catch { Close-Window $window '4-uninstall-not-installed' $_ }
Test-That 'uninstall.exe exited with 0' { (Wait-Exit $process 60) -eq 0 }
Test-That 'it logged that the app is not installed' { (Get-Log $UninstallLog) -match 'Not installed' }

# ---------------------------------------------------------------------------------------
Write-Host "`n== 5. The install wizard asks for the access key when the image is encrypted, then Settings uninstalls"
Reset-Machine
$process = Start-Exe install "-Source $(New-Package -Encrypted)"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window 'הבא' | Out-Null
    Invoke-Control $window 'הבא'
    Wait-Control $window 'מתי ואיפה להחליף את הרקע' | Out-Null
    Invoke-Control $window 'הבא'
    Wait-Control $window 'התמונות מוצפנות' | Out-Null
    Enter-Text $window 'a wrong key'
    Invoke-Control $window 'התקנה'
    Wait-Control $window 'הקוד שגוי, נסו שוב.' 60 | Out-Null
    Save-Screenshot $window '10-key-wrong'
    Enter-Text $window $AccessKey
    Save-Screenshot $window '11-key-typed'
    Invoke-Control $window 'התקנה'
    Wait-Control $window 'סיום' 600 | Out-Null
    Save-Screenshot $window '12-key-done'
    Invoke-Control $window 'סיום'
}
catch { Close-Window $window '5-install-key' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $InstallLog
Test-That 'install.exe exited with 0' { $exitCode -eq 0 }
Test-Installed $false
Test-That 'the key was stored for this user' { Test-Path "$AppDir\key.dat" }
Test-That 'the first update used it without asking' { -not ((Get-ChildItem "$AppDir\logs" -Filter *.log | Get-Content -Raw -Encoding UTF8) -match 'Saved the new image key') }
# The command that Settings > Installed apps runs, from the entry the installer wrote.
$window = $null
try {
    Start-Process cmd.exe -ArgumentList "/c $((Get-ItemProperty $AppEntry).UninstallString)" -WindowStyle Hidden
    $window = Find-Window $UninstallTitle
    Wait-Control $window 'הסרה' | Out-Null
    Save-Screenshot $window '13-settings-uninstall'
    Invoke-Control $window 'הסרה'
    Wait-Control $window 'הוסר בהצלחה' 300 | Out-Null
    Invoke-Control $window 'סגירה'
}
catch { Close-Window $window '5-settings-uninstall' $_ }
Show-Log $UninstallLog
Test-That 'every step succeeded' { (Get-Log $UninstallLog) -match 'Uninstalled\.' -and (Get-Log $UninstallLog) -notmatch 'Failed:' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 6. Uninstalling keeps the user's own wallpaper, and the files while the task remains"
Reset-Machine
$exitCode = Wait-Exit (Start-Exe install "-Silent -Source $package")
Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
$ownPicture = Get-ChildItem "$env:WINDIR\Web\Wallpaper" -Filter *.jpg -Recurse | Select-Object -First 1 -ExpandProperty FullName
Import-Module "$RepoRoot\Src\Modules\Wallpaper.psm1"
Set-DesktopWallpaper $ownPicture

# Read-only for the user, so the uninstaller, which has no administrator rights, sees the
# task but cannot remove it.
$service = New-Object -ComObject Schedule.Service
$service.Connect()
$task = $service.GetFolder('\').GetTask($TaskName)
$permissions = $task.GetSecurityDescriptor(4)
$task.SetSecurityDescriptor("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;$Sid)", 0)
$exitCode = Wait-Exit (Start-Exe uninstall '-Silent')
Show-Log $UninstallLog
Test-That 'uninstall.exe reported the failure' { $exitCode -eq 1 }
Test-That 'the task, the app folder and the entry in Settings are still there' { (Get-ScheduledTask -TaskName $TaskName) -and (Test-Path $AppEntry) -and (Test-Path "$AppDir\Src\run_hidden.vbs") }

$task.SetSecurityDescriptor($permissions, 0)
# Without config.json too: the task is found by what it runs.
Remove-Item "$AppDir\Src\config.json"
$exitCode = Wait-Exit (Start-Exe uninstall '-Silent')
Show-Log $UninstallLog
Test-That 'uninstalling again exited with 0' { $exitCode -eq 0 }
Test-That "the user's own wallpaper is kept" { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -eq $ownPicture }
Set-DesktopWallpaper ''
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 7. The key window is visible when the daily run is started hidden"
# The scheduled task starts daily_run.ps1 through run_hidden.vbs, with a hidden window. The
# key window is shown from that process, and must not be hidden with it.
$probeDir = Join-Path $env:TEMP "e2e_probe_$([guid]::NewGuid())"
New-Item -ItemType Directory -Force -Path $probeDir | Out-Null
New-Item -ItemType Directory -Force -Path "$probeDir\Modules" | Out-Null
Copy-Item "$RepoRoot\Src\run_hidden.vbs", "$RepoRoot\Src\SetupWindow.ps1" -Destination $probeDir
Copy-Item "$RepoRoot\Src\Modules\KeyPrompt.psm1" -Destination "$probeDir\Modules"
Copy-Item "$RepoRoot\Src\icons" -Destination $probeDir -Recurse
Set-Content "$probeDir\daily_run.ps1" -Encoding UTF8 -Value @'
Import-Module "$PSScriptRoot\Modules\KeyPrompt.psm1"
$key = Read-KeyFromUser
Set-Content "$PSScriptRoot\result.txt" "asked, typed [$key]"
'@
$probe = Start-Process wscript.exe -ArgumentList "`"$probeDir\run_hidden.vbs`"" -PassThru
$window = $null
try {
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'קוד גישה - זרקור של השראה')
    $deadline = (Get-Date).AddSeconds(40)
    do {
        $window = [Windows.Automation.AutomationElement]::RootElement.FindFirst('Children', $condition)
        if (-not $window) { Start-Sleep -Milliseconds 500 }
    } while (-not $window -and (Get-Date) -lt $deadline)
    Test-That 'the key window opened and is visible' { $window -and -not $window.Current.IsOffscreen }
    if ($window) {
        Save-Screenshot $window '9-key-prompt'
        Invoke-Control $window 'אחר כך' 10
    }
}
catch { Write-Host "  $_" }
$closed = $probe.WaitForExit(20000)
Test-That 'the window closed with its button and the run went on' { $closed -and (Test-Path "$probeDir\result.txt") }
# What is left if the window never appeared: the hidden PowerShell that waits for it.
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -like "*$probeDir*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Stop-Process -Id $probe.Id -Force -ErrorAction SilentlyContinue
Remove-Item $probeDir -Recurse -Force -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------------------
Write-Host "`n== 8. The install wizard asks before it replaces what is installed"
Reset-Machine
# Both versions at once, as when neither installer replaced the other: the scheduled task,
# which they share, runs the other one.
$exitCode = Wait-Exit (Start-Exe install "-Silent -Source $package")
Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
Copy-Item $AppDir -Destination $OtherAppDir -Recurse
Copy-Item $AppEntry -Destination $OtherAppEntry
Set-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$OtherAppDir\Src\run_hidden.vbs`"") | Out-Null
Set-Content "$AppDir\old.txt", "$OtherAppDir\old.txt" ''
# Another time than config.json's, which installing again keeps.
Set-ScheduledTask -TaskName $TaskName -Trigger (New-ScheduledTaskTrigger -Daily -At '06:45') | Out-Null
$wallpaper = (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper

$process = Start-Exe install "-Source $package"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window 'החלפה' | Out-Null
    Save-Screenshot $window '14-replace'
    Invoke-Control $window 'ביטול'
}
catch { Close-Window $window '8-replace-cancel' $_ }
$exitCode = Wait-Exit $process 60
Test-That 'cancelling exited with 1' { $exitCode -eq 1 }
Test-That 'cancelling kept what is installed' { (Test-Path "$AppDir\old.txt") -and (Test-Path "$OtherAppDir\old.txt") -and (Get-ScheduledTask -TaskName $TaskName) -and (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -eq $wallpaper }

$process = Start-Exe install "-Source $package"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Invoke-Control $window 'החלפה'
    Invoke-Control $window 'הבא'
    Invoke-Control $window 'התקנה'
    Start-Sleep -Seconds 1
    Save-Screenshot $window '15-replace-progress'
    Wait-Control $window 'סיום' 600 | Out-Null
    Save-Screenshot $window '16-replace-done'
    Invoke-Control $window 'סיום'
}
catch { Close-Window $window '8-replace' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $InstallLog
Show-Log $UninstallLog
Test-That 'install.exe exited with 0' { $exitCode -eq 0 }
Test-That 'both versions were uninstalled first' { [regex]::Matches((Get-Log $UninstallLog), 'Uninstalled\.').Count -eq 2 -and (Get-Log $UninstallLog) -notmatch 'Failed:' }
Test-That 'the other version is gone' { -not (Test-Path $OtherAppDir) -and -not (Test-Path $OtherAppEntry) }
Test-That 'nothing of the earlier installation is left' { -not (Test-Path "$AppDir\old.txt") }
Test-That 'the chosen time is kept' { ([datetime]((Get-ScheduledTask -TaskName $TaskName).Triggers | Where-Object DaysInterval).StartBoundary).ToString('HH:mm') -eq '06:45' }
Test-That 'the task runs the new installation' { (Get-ScheduledTask -TaskName $TaskName).Actions.Arguments -eq "`"$AppDir\Src\run_hidden.vbs`"" }
Test-Installed $false
Test-That 'uninstall.exe -Silent exited with 0' { (Wait-Exit (Start-Exe uninstall '-Silent')) -eq 0 }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 9. The daily run offers a signed new version, and installs it"
Reset-Machine
$exitCode = Wait-Exit (Start-Exe install "-Silent -Source $package")
Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
$window = $null
try {
    # The next version is what is installed, with a file more, signed with a key of this test.
    $key = New-SigningKey
    [IO.File]::WriteAllText("$AppDir\Src\update-key.xml", $key.Public)
    $nextVersion = [int](Get-Content "$AppDir\Src\version.txt") + 1
    $next = Join-Path $env:TEMP "e2e_next_$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $next | Out-Null
    Copy-Item "$AppDir\Src" -Destination $next -Recurse
    Remove-Item "$next\Src\e2e_remote" -Recurse -Force
    Remove-Item "$next\Src\config.json"
    Set-Content "$next\Src\version.txt" $nextVersion
    Set-Content "$next\Src\new.txt" ''
    # Its uninstaller removes something that uninstall.exe does not know of.
    $extra = Join-Path $env:APPDATA 'e2e_extra.txt'
    Set-Content $extra ''
    $script = [IO.File]::ReadAllText("$next\Src\uninstall.ps1")
    [IO.File]::WriteAllText("$next\Src\uninstall.ps1", ($script -replace 'exit \$ExitCode\s*$', "Remove-Item -LiteralPath '$extra'`r`nexit `$ExitCode"), [Text.UTF8Encoding]::new($true))
    $settings = Get-Content "$AppDir\settings.json" -Raw
    $github = (Get-Content "$AppDir\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json).github
    $remote = "$AppDir\Src\e2e_remote"
    New-Item -ItemType Directory -Path "$remote\release" | Out-Null
    [IO.File]::WriteAllBytes("$remote\release\update.json", (New-SignedRelease $next $nextVersion $key.Private "$($github.username)/$($github.repository)" $github.branch -SettingsVersion $nextVersion))
    Move-Item "$next\Src" -Destination "$remote\Src"

    Start-ScheduledTask -TaskName $TaskName
    $window = Find-Window 'עדכון תוכנה - זרקור של השראה'
    Wait-Control $window 'עדכון' | Out-Null
    Save-Screenshot $window '17-update'
    Invoke-Control $window 'עדכון'
    $deadline = (Get-Date).AddSeconds(60)
    while ((Get-ScheduledTask -TaskName $TaskName).State -eq 'Running' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
    # This version has new settings, so their page opens by itself.
    $window = Find-Window 'הגדרות זרקור של השראה'
    Wait-Control $window 'שמירה' | Out-Null
    Enter-Text $window '07:15'
    Save-Screenshot $window '18-update-settings'
    Invoke-Control $window 'שמירה'
    Wait-Control $window 'סיום' 300 | Out-Null
    Save-Screenshot $window '19-update-settings-done'
    Invoke-Control $window 'סיום'
}
catch { Write-Host "  $_" }
Get-ChildItem "$AppDir\logs" -Filter *.log | Sort-Object Name | ForEach-Object { Show-Log $_.FullName }
Test-That 'the run that updated the program succeeded' { (Get-ScheduledTaskInfo -TaskName $TaskName).LastTaskResult -eq 0 }
Test-That 'the new version is installed' { (Test-Path "$AppDir\Src\new.txt") -and [int](Get-Content "$AppDir\Src\version.txt") -eq $nextVersion }
Test-That 'Settings shows the new version' { (Get-ItemProperty $AppEntry).DisplayVersion -eq "$nextVersion" }
Test-That 'config.json and the choices are kept' { (Test-Path "$AppDir\Src\config.json") -and (Get-Content "$AppDir\settings.json" -Raw) -eq $settings }
Test-That 'the time that was typed after the update is set' { ([datetime]((Get-ScheduledTask -TaskName $TaskName).Triggers | Where-Object DaysInterval).StartBoundary).ToString('HH:mm') -eq '07:15' }
Test-That 'no other copy of the program is left' { -not (Test-Path "$AppDir\Src.new") -and -not (Test-Path "$AppDir\Src.old") }
Test-That 'the updated app can be uninstalled' { (Wait-Exit (Start-Exe uninstall '-Silent')) -eq 0 }
Test-That 'uninstall.exe used the uninstaller of the new version' { $extra -and -not (Test-Path $extra) }
Test-NothingLeft

Write-Host ''
if ($failures) { Write-Host "$failures check(s) failed."; exit 1 }
Write-Host 'All checks passed.'
