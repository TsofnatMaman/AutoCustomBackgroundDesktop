# End-to-end test on a disposable Windows machine (the CI runner). It installs the app for
# the signed-in user, runs it through the real scheduled task and uninstalls it, so it
# changes that user's wallpaper, tasks and profile. Never run it on your own computer.
param(
    [Parameter(Mandatory)][string]$Repository,   # owner/name to install from
    [Parameter(Mandatory)][string]$Branch
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path $PSScriptRoot
$AppDir = Join-Path $env:APPDATA '.wallpaper_countdown'
$Sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$TaskName = "ChangeWallpaperEveryDay-$Sid"
$UserTemp = Join-Path $env:USERPROFILE 'AppData\Local\Temp'
$InstallLog = Join-Path $UserTemp 'wallpaper_countdown_install.log'
$UninstallLog = Join-Path $env:TEMP 'wallpaper_countdown_uninstall.log'
$failures = 0

function Test-That([string]$Description, [scriptblock]$Condition) {
    $passed = try { [bool](& $Condition) } catch { $false }
    if ($passed) { Write-Host "  ok     $Description" }
    else { Write-Host "  FAILED $Description"; $script:failures++ }
}

function Show-Log([string]$Path) {
    if (Test-Path $Path) { Get-Content $Path | ForEach-Object { Write-Host "    | $_" } }
}

function Wait-ForLog([string[]]$Paths, [string]$Pattern, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        foreach ($path in $Paths) {
            if ((Test-Path $path) -and (Get-Content $path -Raw) -match $Pattern) { return $true }
        }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Start-UntilLogged([string]$Script, [string[]]$Logs, [string]$Pattern) {
    # install.ps1 and uninstall.ps1 end with a message box, which nobody can close here:
    # wait for their last log line instead, then close them.
    $process = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Script`"" -PassThru
    $logged = Wait-ForLog $Logs $Pattern 600
    Start-Sleep -Seconds 1
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    return $logged
}

function Test-NothingLeft {
    Test-That 'the app folder is gone' { -not (Test-Path $AppDir) }
    Test-That 'no staging folder is left' { -not (Test-Path "$AppDir.new") }
    Test-That 'the scheduled task is gone' { -not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) }
    Test-That 'no folder in %LOCALAPPDATA%' { -not (Test-Path "$env:LOCALAPPDATA\WallpaperCountdown") }
    Test-That 'no downloaded ZIP is left in TEMP' { -not (Get-ChildItem $UserTemp, $env:TEMP -Filter 'wallpaper_countdown_*.zip' -ErrorAction SilentlyContinue) }
    Test-That 'no uninstaller copy is left in TEMP' { -not (Test-Path "$env:TEMP\wallpaper_countdown_uninstall.ps1") }
    Test-That 'the desktop wallpaper is cleared' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -eq '' }
}

function Reset-Machine {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $AppDir, "$AppDir.new", $InstallLog, $UninstallLog -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "Windows user: $env:USERDOMAIN\$env:USERNAME ($Sid)"
Write-Host "explorer.exe sessions: $((Get-Process explorer -ErrorAction SilentlyContinue).SessionId -join ', ')"
Write-Host "This process' session: $((Get-Process -Id $PID).SessionId)"

# ---------------------------------------------------------------------------------------
Write-Host "`n== 1. install.ps1 downloads $Repository@$Branch, registers the task and runs it"
Reset-Machine
$owner, $name = $Repository -split '/'
$installer = Join-Path $env:TEMP 'e2e_install.ps1'
(Get-Content "$RepoRoot\Src\install.ps1" -Raw) `
    -replace "(?m)^\`$githubUsername = .*$", "`$githubUsername = '$owner'" `
    -replace "(?m)^\`$githubRepoName = .*$", "`$githubRepoName = '$name'" `
    -replace "(?m)^\`$githubBranchName = .*$", "`$githubBranchName = '$Branch'" |
    Set-Content $installer

$installed = Start-UntilLogged $installer @($InstallLog, "$env:TEMP\wallpaper_countdown_install.log") 'Installed\.|Failed:'
Show-Log $InstallLog
Show-Log "$env:TEMP\wallpaper_countdown_install.log"
Test-That 'install.ps1 reports success' { $installed -and (Get-Content $InstallLog -Raw) -match 'Installed\.' }

# The repository's own config.json decides what the first run did: with a target date
# that has passed, the app removes itself; otherwise the wallpaper is set.
if (Test-Path $AppDir) {
    $logs = Get-ChildItem "$AppDir\logs" -Filter *.log | Get-Content -Raw
    Write-Host '  The target date is ahead: the app stays installed.'
    Test-That 'the first run set the desktop wallpaper' { $logs -match 'Desktop wallpaper set' }
    Test-That 'the task runs daily and at logon' { (Get-ScheduledTask -TaskName $TaskName).Triggers.Count -eq 2 }
    $uninstalled = Start-UntilLogged "$AppDir\Src\uninstall.ps1" @($UninstallLog) 'Uninstalled\.|Could not'
}
else {
    Write-Host '  The target date has passed: the first run started the uninstall.'
    $uninstalled = Wait-ForLog @($UninstallLog) 'Uninstalled\.|Could not' 120
    Start-Sleep -Seconds 2
}
Show-Log $UninstallLog
Test-That 'uninstall.ps1 reports success' { $uninstalled -and (Get-Content $UninstallLog -Raw) -match 'Uninstalled\.' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 2. An install of this checkout with a target date ahead, offline"
Reset-Machine
New-Item -ItemType Directory -Force -Path $AppDir | Out-Null
Copy-Item "$RepoRoot\Src", "$RepoRoot\backgrounds" -Destination $AppDir -Recurse
$config = Get-Content "$AppDir\Src\config.json" -Raw | ConvertFrom-Json
# A repository that does not exist, so every download fails and the installed files are used.
$config.github.username = 'e2e-no-such-user-0'
$config.wallpaper.targetDate = (Get-Date).AddDays(5).ToString('yyyy-MM-dd')
$config.wallpaper.targets.lockScreen = $true
$config | ConvertTo-Json -Depth 5 | Set-Content "$AppDir\Src\config.json" -Encoding UTF8

# Register and start the task with install.ps1's own functions, without running the installer.
$ast = [Management.Automation.Language.Parser]::ParseFile("$RepoRoot\Src\install.ps1", [ref]$null, [ref]$null)
foreach ($function in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
    if ($function.Name -in 'Register-Task', 'Invoke-FirstRun') { . ([scriptblock]::Create($function.Extent.Text)) }
}
Register-Task $TaskName $AppDir $config "$env:USERDOMAIN\$env:USERNAME"
$firstRun = try { Invoke-FirstRun $TaskName; $true } catch { Write-Host "  $_"; $false }
Get-ChildItem "$AppDir\logs" -Filter *.log | ForEach-Object { Show-Log $_.FullName }

Test-That 'the scheduled run succeeded' { $firstRun }
Test-That 'the countdown image was drawn' { Test-Path "$AppDir\cache\wallpaper.png" }
Test-That 'Windows uses it as the desktop wallpaper' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -like '*\cache\wallpaper.png' }
Test-That 'the lock screen was set' { Test-Path "$AppDir\cache\lockscreen-applied.flag" }
Test-That 'the daily log is inside the app folder' { Get-ChildItem "$AppDir\logs" -Filter 'daily_run_*.log' }

$uninstalled = Start-UntilLogged "$AppDir\Src\uninstall.ps1" @($UninstallLog) 'Uninstalled\.|Could not'
Show-Log $UninstallLog
Test-That 'uninstall.ps1 reports success' { $uninstalled -and (Get-Content $UninstallLog -Raw) -match 'Uninstalled\.' }
Test-That 'the lock screen was restored without errors' { (Get-Content $UninstallLog -Raw) -notmatch 'Could not reset' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 3. uninstall.ps1 when nothing is installed"
Reset-Machine
$notInstalled = Start-UntilLogged "$RepoRoot\Src\uninstall.ps1" @($UninstallLog) 'Not installed'
Test-That 'it says the app is not installed' { $notInstalled }

Write-Host ''
if ($failures) { Write-Host "$failures check(s) failed."; exit 1 }
Write-Host 'All checks passed.'
