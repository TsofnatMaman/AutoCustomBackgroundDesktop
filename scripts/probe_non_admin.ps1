# TEMPORARY, not part of the app: checks that an installation made by an earlier version,
# with administrator rights, can be replaced and uninstalled by the user's own (limited)
# rights, as on a normal desktop. The runner's account is the built-in Administrator, whose
# rights Windows never limits, so this uses a new administrator account: started with its
# password, it gets the limited token, and Windows can elevate it (on the runner without a
# prompt). Run on a disposable CI runner only.
param(
    [ValidateSet('Setup', 'Identity', 'Replace', 'Uninstall')][string]$Mode = 'Setup',
    [string]$Out,
    [string]$Zip
)

$ErrorActionPreference = 'Stop'
$Probe = 'C:\probe'

function Write-Out([string]$Line) { Add-Content -LiteralPath $Out -Value $Line -Encoding UTF8 }

function Test-Step([string]$Name, [scriptblock]$Action) {
    try {
        $result = & $Action
        Write-Out ('  OK    {0} {1}' -f $Name, ($result -join ' '))
    }
    catch { Write-Out ('  FAIL  {0}: {1} [{2}]' -f $Name, $_.Exception.Message, $_.CategoryInfo.Category) }
}

function Import-InstallFunction([string]$Name) {
    $ast = [Management.Automation.Language.Parser]::ParseFile("$Probe\Src\install.ps1", [ref]$null, [ref]$null)
    $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name }, $true)
    return [scriptblock]::Create($function.Extent.Text)
}

if ($Mode -ne 'Setup') {
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $sid = $me.User.Value
        $appDir = Join-Path $env:APPDATA '.wallpaper_countdown'
        if ($Mode -eq 'Identity') {
            $isAdmin = ([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
            Write-Out "user $($me.Name), administrator rights in effect: $isAdmin, APPDATA $env:APPDATA"
            $groups = whoami /groups /fo csv | ConvertFrom-Csv | Where-Object { $_.'Group Name' -match 'Administrators|Mandatory Label' }
            foreach ($group in $groups) { Write-Out "  group: $($group.'Group Name') [$($group.Attributes)]" }
        }
        if ($Mode -eq 'Replace') {
            $Window = $null
            . "$Probe\Src\Setup.ps1"
            function Write-Log([string]$Message) { Write-Out "    log | $Message" }
            . (Import-InstallFunction 'Install-Files')
            . (Import-InstallFunction 'Register-Task')
            $taskName = "ChangeWallpaperEveryDay-$sid"
            Test-Step 'Remove-Task when there is no task' { Remove-Task "probe-no-such-task-$sid" }
            Test-Step 'Install-Files over the folder an elevated version made' { Install-Files $Zip $appDir; (Get-ChildItem $appDir).Name -join ',' }
            Test-Step 'Register-Task over the task an elevated version made' { Register-Task $taskName $appDir '04:30' $me.Name }
            Test-Step 'Register-Task again, over its own task' { Register-Task $taskName $appDir '05:30' $me.Name }
            Test-Step 'the task now' { $task = Get-ScheduledTask -TaskName $taskName; "$($task.State), $($task.Principal.UserId), $($task.Triggers.StartBoundary -join ' ')" }
        }
        if ($Mode -eq 'Uninstall') {
            Test-Step 'uninstall.ps1 -Silent over the task an elevated version made' {
                $process = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $Probe\Src\uninstall.ps1 -Silent" -PassThru -WindowStyle Hidden
                if (-not $process.WaitForExit(180000)) { Stop-Process -Id $process.Id -Force; throw 'still running after 3 minutes' }
                "exit code $($process.ExitCode)"
            }
            Get-Content "$env:TEMP\wallpaper_countdown_uninstall.log" -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Out "    log | $_" }
        }
    }
    catch { Write-Out "  ERROR $_" }
    exit 0
}

# --- Setup, as the runner's built-in Administrator -----------------------------------
$repo = Split-Path $PSScriptRoot
Remove-Item $Probe -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $Probe | Out-Null
Copy-Item "$repo\Src" -Destination $Probe -Recurse
Copy-Item $PSCommandPath -Destination "$Probe\probe.ps1"
icacls $Probe /grant '*S-1-1-0:(OI)(CI)M' | Out-Null
$uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Write-Host "UAC: EnableLUA $($uac.EnableLUA), ConsentPromptBehaviorAdmin $($uac.ConsentPromptBehaviorAdmin), FilterAdministratorToken $($uac.FilterAdministratorToken)"
Write-Host "runner: $([Security.Principal.WindowsIdentity]::GetCurrent().Name) $([Security.Principal.WindowsIdentity]::GetCurrent().User.Value)"

# An installable copy of this checkout, as in Tests/EndToEnd.ps1.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$folder = "$Probe\package\AutoCustomBackgroundDesktop-probe"
New-Item -ItemType Directory -Force -Path $folder | Out-Null
Copy-Item "$repo\Src", "$repo\backgrounds" -Destination $folder -Recurse
$zipPath = "$Probe\package.zip"
[IO.Compression.ZipFile]::CreateFromDirectory($folder, $zipPath, 'Optimal', $true)

# A second administrator, as most desktop users are.
$userName = 'wcadmin'
$password = ConvertTo-SecureString ('Pw1!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
$user = New-LocalUser -Name $userName -Password $password -PasswordNeverExpires
Add-LocalGroupMember -Group 'Administrators' -Member $userName
$account = "$env:COMPUTERNAME\$userName"
$sid = $user.SID.Value
$taskName = "ChangeWallpaperEveryDay-$sid"

function Invoke-AsUser([string]$Mode) {
    $out = "$Probe\$Mode.txt"
    Write-Host "`n== $Mode, as $account"
    try {
        $process = Start-Process powershell.exe -Credential ([pscredential]::new($account, $password)) -LoadUserProfile -PassThru -WindowStyle Hidden -WorkingDirectory $Probe `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $Probe\probe.ps1 -Mode $Mode -Out $out -Zip $zipPath"
        if (-not $process.WaitForExit(300000)) { Stop-Process -Id $process.Id -Force; Write-Host '  still running after 5 minutes (a prompt nobody can answer?)' }
    }
    catch { Write-Host "  Could not start it: $_" }
    Get-Content $out -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
}

function Get-TaskState {
    $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if (-not $task) { return 'no task' }
    $service = New-Object -ComObject Schedule.Service
    $service.Connect()
    $dacl = $service.GetFolder('\').GetTask($taskName).GetSecurityDescriptor(4)
    return "$($task.State), author $($task.Author), DACL $dacl"
}

function New-ElevatedInstall([string]$AppDir) {
    # What earlier versions left: the files, made with administrator rights and then made
    # writable by the user, and the task, made with administrator rights.
    Remove-Item -LiteralPath $AppDir -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item $folder -Destination $AppDir -Recurse
    $acl = Get-Acl -LiteralPath $AppDir
    $acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($account, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $AppDir -AclObject $acl
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$AppDir\Src\run_hidden.vbs`""
    $triggers = @((New-ScheduledTaskTrigger -Daily -At '03:30'), (New-ScheduledTaskTrigger -AtLogOn))
    $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Limited
    # Replacing a task with -Force keeps its permissions, so a new one is made.
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $triggers -Principal $principal | Out-Null
    Write-Host "an elevated install: task $(Get-TaskState)"
}

Invoke-AsUser 'Identity'
$appDir = Join-Path (Get-CimInstance Win32_UserProfile | Where-Object SID -EQ $sid).LocalPath 'AppData\Roaming\.wallpaper_countdown'
Write-Host "the app folder of ${account}: $appDir"

New-ElevatedInstall $appDir
Invoke-AsUser 'Replace'
Write-Host "after Replace: task $(Get-TaskState)"

New-ElevatedInstall $appDir
Invoke-AsUser 'Uninstall'
Write-Host "after Uninstall: task $(Get-TaskState); app folder exists: $(Test-Path $appDir)"

Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
Remove-LocalUser -Name $userName
