# TEMPORARY, not part of the app: checks which steps of the installation work without
# administrator rights. Run on a disposable CI runner only: it creates a local user.
param(
    [ValidateSet('Setup', 'Check')][string]$Mode = 'Setup',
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
    catch { Write-Out ('  FAIL  {0}: {1}' -f $Name, $_.Exception.Message) }
}

function Import-InstallFunction([string]$Name) {
    $ast = [Management.Automation.Language.Parser]::ParseFile("$Probe\Src\install.ps1", [ref]$null, [ref]$null)
    $function = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name }, $true)
    return [scriptblock]::Create($function.Extent.Text)
}

if ($Mode -eq 'Check') {
    try {
        . (Import-InstallFunction 'Register-Task')
        . (Import-InstallFunction 'Get-DesktopUser')
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $account = $me.Name
        $sid = $me.User.Value
        $isAdmin = ([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        Write-Out "user $account, administrator rights in effect: $isAdmin"
        $groups = whoami /groups /fo csv | ConvertFrom-Csv | Where-Object { $_.'Group Name' -match 'Administrators|\\Users$|Mandatory Label' }
        foreach ($group in $groups) { Write-Out "  group: $($group.'Group Name') [$($group.Attributes)]" }

        $settings = New-ScheduledTaskSettingsSet -Compatibility Win8 -Hidden
        $principal = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Limited
        $command = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument '/c exit 0'
        Test-Step 'register: daily + logon of any user (as in commit 4dbf94e)' {
            $triggers = @((New-ScheduledTaskTrigger -Daily -At '00:30'), (New-ScheduledTaskTrigger -AtLogOn))
            Register-ScheduledTask -TaskName "probe-any-$sid" -Action $command -Trigger $triggers -Settings $settings -Principal $principal -Force | Out-Null
        }
        Test-Step 'register: daily + logon of this user (Register-Task of install.ps1)' { Register-Task "probe-own-$sid" "$Probe\app" '00:30' $account }
        Test-Step 'update it' { Register-Task "probe-own-$sid" "$Probe\app" '01:30' $account }
        Test-Step 'start it' {
            Start-ScheduledTask -TaskName "probe-own-$sid"
            Start-Sleep -Seconds 5
            'result 0x{0:x}' -f (Get-ScheduledTaskInfo -TaskName "probe-own-$sid").LastTaskResult
        }
        Test-Step 'delete it' { Unregister-ScheduledTask -TaskName "probe-own-$sid" -Confirm:$false }
        try { Unregister-ScheduledTask -TaskName "probe-admin-made-a-$sid" -Confirm:$false }
        catch { Write-Out "  the error for a task an administrator made: category $($_.CategoryInfo.Category), $($_.Exception.GetType().FullName), $($_.Exception.Message)" }
        Test-Step 'delete a task an administrator made for this user' { Unregister-ScheduledTask -TaskName "probe-admin-made-b-$sid" -Confirm:$false }
        Test-Step 'Get-DesktopUser of install.ps1' { (Get-DesktopUser).Account }
        Unregister-ScheduledTask -TaskName "probe-any-$sid" -Confirm:$false -ErrorAction SilentlyContinue

        if ($Zip) {
            Test-Step 'install.ps1 -Silent over the task an administrator made (as earlier versions did)' {
                $process = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $Probe\Src\install.ps1 -Silent -Source $Zip" -PassThru -WindowStyle Hidden
                if (-not $process.WaitForExit(240000)) { Stop-Process -Id $process.Id -Force; throw 'still running after 4 minutes (a UAC prompt nobody can answer?)' }
                "exit code $($process.ExitCode)"
            }
            Get-Content "$env:TEMP\wallpaper_countdown_install.log" -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Out "    | $_" }
            Get-ChildItem "$env:APPDATA\.wallpaper_countdown\logs" -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Encoding UTF8 | ForEach-Object { Write-Out "    daily | $_" }
            Test-Step 'uninstall.ps1 -Silent' {
                $process = Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $Probe\Src\uninstall.ps1 -Silent" -Wait -PassThru -WindowStyle Hidden
                "exit code $($process.ExitCode)"
            }
            Get-Content "$env:TEMP\wallpaper_countdown_uninstall.log" -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Out "    | $_" }
        }
    }
    catch { Write-Out "  ERROR $_" }
    finally { New-Item -ItemType File -Force -Path "$Out.done" | Out-Null }
    exit 0
}

# --- Setup, as the runner's administrator ------------------------------------------
$repo = Split-Path $PSScriptRoot
Remove-Item $Probe -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $Probe | Out-Null
Copy-Item "$repo\Src" -Destination $Probe -Recurse
Copy-Item $PSCommandPath -Destination "$Probe\probe.ps1"
icacls $Probe /grant '*S-1-1-0:(OI)(CI)M' | Out-Null
$uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Write-Host "UAC: EnableLUA $($uac.EnableLUA), ConsentPromptBehaviorAdmin $($uac.ConsentPromptBehaviorAdmin), ConsentPromptBehaviorUser $($uac.ConsentPromptBehaviorUser), PromptOnSecureDesktop $($uac.PromptOnSecureDesktop), EnableInstallerDetection $($uac.EnableInstallerDetection)"
$me = [Security.Principal.WindowsIdentity]::GetCurrent()
Write-Host "runner: $($me.Name), administrator: $(([Security.Principal.WindowsPrincipal]$me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"

# An installable copy of this checkout, as in Tests/EndToEnd.ps1.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$folder = "$Probe\package\AutoCustomBackgroundDesktop-probe"
New-Item -ItemType Directory -Force -Path $folder | Out-Null
Copy-Item "$repo\Src", "$repo\backgrounds" -Destination $folder -Recurse
$config = Get-Content "$folder\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$config.github.username = 'e2e-no-such-user-0'
$config.wallpaper.targetDate = (Get-Date).AddDays(5).ToString('yyyy-MM-dd')
$config | ConvertTo-Json -Depth 5 | Set-Content "$folder\Src\config.json" -Encoding UTF8
$zipPath = "$Probe\package.zip"
[IO.Compression.ZipFile]::CreateFromDirectory($folder, $zipPath, 'Optimal', $true)

# A standard user.
$name = 'wcprobe'
$password = ConvertTo-SecureString ('Pw1!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
$standardUser = New-LocalUser -Name $name -Password $password -PasswordNeverExpires
Add-LocalGroupMember -Group 'Users' -Member $name -ErrorAction SilentlyContinue
$standard = "$env:COMPUTERNAME\$name"

# Tasks made by an administrator for a user, as the elevated install.ps1 makes them.
. (Import-InstallFunction 'Register-Task')
foreach ($who in @{ Account = $standard; Sid = $standardUser.SID.Value }, @{ Account = $me.Name; Sid = $me.User.Value }) {
    foreach ($copy in 'a', 'b') { Register-Task "probe-admin-made-$copy-$($who.Sid)" "$Probe\app" '03:30' $who.Account }
}
# The installer's own task, as an earlier, elevated version made it.
Register-Task "ChangeWallpaperEveryDay-$($me.User.Value)" "$Probe\app" '03:30' $me.Name

Write-Host "`n== A standard user"
$standardOut = "$Probe\standard.txt"
try {
    Start-Process powershell.exe -Credential ([pscredential]::new($standard, $password)) -LoadUserProfile -Wait -WindowStyle Hidden -WorkingDirectory $Probe `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File $Probe\probe.ps1 -Mode Check -Out $standardOut"
}
catch { Write-Host "  Could not start a process as the standard user: $_" }
Get-Content $standardOut -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }

Write-Host "`n== The runner's administrator without administrator rights (runas /trustlevel:0x20000)"
$limitedOut = "$Probe\limited.txt"
Set-Location $Probe
runas /trustlevel:0x20000 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Probe\probe.ps1 -Mode Check -Out $limitedOut -Zip $zipPath"
$deadline = (Get-Date).AddMinutes(12)
while (-not (Test-Path "$limitedOut.done") -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 2 }
Get-Content $limitedOut -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host $_ }
Write-Host "the installer's task now: $((Get-ScheduledTask -TaskName "ChangeWallpaperEveryDay-$($me.User.Value)" -ErrorAction SilentlyContinue).State)"

Get-ScheduledTask | Where-Object TaskName -Like 'probe-*' | Unregister-ScheduledTask -Confirm:$false
Unregister-ScheduledTask -TaskName "ChangeWallpaperEveryDay-$($me.User.Value)" -Confirm:$false -ErrorAction SilentlyContinue
Remove-LocalUser -Name $name
