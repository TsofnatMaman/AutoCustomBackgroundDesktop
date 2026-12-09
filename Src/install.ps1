# Installs the app for the Windows user whose desktop it is started from: downloads this
# repository into their %APPDATA%\.wallpaper_countdown, registers a scheduled task that
# runs Src/daily_run.ps1 daily and at logon, and runs it once.
#
# Built into install.exe, which asks for administrator rights. The user may approve with
# another (administrator) account, so the target user is found from the desktop session,
# and nothing from the downloaded files runs in this elevated process.

# Set by .github/workflows/auto-update-config.yml from the repository and branch.
$githubUsername = 'TsofnatMaman'
$githubRepoName = 'AutoCustomBackgroundDesktop'
$githubBranchName = 'main'

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms
$LogFile = Join-Path $env:TEMP 'wallpaper_countdown_install.log'

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

function Get-DesktopUser {
    # The owner of explorer.exe in this Windows session.
    $session = (Get-Process -Id $PID).SessionId
    $sids = @(Get-CimInstance Win32_Process -Filter "Name = 'explorer.exe' AND SessionId = $session" |
        ForEach-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid).Sid } |
        Where-Object { $_ -like 'S-1-5-21-*' } | Sort-Object -Unique)
    if ($sids.Count -ne 1) {
        throw 'Could not tell which Windows user this desktop belongs to. Sign in as that user and run the installer again.'
    }

    $sid = [Security.Principal.SecurityIdentifier]$sids[0]
    $profileKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid"
    return [pscustomobject]@{
        Sid     = $sid.Value
        Account = $sid.Translate([Security.Principal.NTAccount]).Value
        Profile = (Get-ItemProperty -LiteralPath $profileKey).ProfileImagePath
    }
}

function Remove-Tree([string]$Path) {
    # Deletes a folder without following links inside it, since this process is elevated
    # and the folder is writable by the user.
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $item.Delete()
        return
    }
    if ($item.PSIsContainer) {
        Get-ChildItem -LiteralPath $Path -Force | ForEach-Object { Remove-Tree $_.FullName }
    }
    Remove-Item -LiteralPath $Path -Force
}

function Install-Files([string]$AppDir, [string]$Account) {
    $zip = Join-Path $env:TEMP "wallpaper_countdown_$([guid]::NewGuid()).zip"
    $staging = "$AppDir.new"
    try {
        Invoke-WebRequest "https://github.com/$githubUsername/$githubRepoName/archive/refs/heads/$githubBranchName.zip" -OutFile $zip -UseBasicParsing
        if (Test-Path $staging) { Remove-Tree $staging }
        Expand-Archive -LiteralPath $zip -DestinationPath $staging
        if (Test-Path $AppDir) { Remove-Tree $AppDir }
        # The archive holds a single "<repository>-<branch>" folder.
        Move-Item -LiteralPath (Get-ChildItem -LiteralPath $staging -Directory)[0].FullName -Destination $AppDir
    }
    finally {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        if (Test-Path $staging) { Remove-Tree $staging }
    }

    # This process created the files, so give the user (who runs the task) full use of them.
    $acl = Get-Acl -LiteralPath $AppDir
    $acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Account, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $AppDir -AclObject $acl
}

function Register-Task([string]$Name, [string]$AppDir, $Config, [string]$Account) {
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$AppDir\Src\run_hidden.vbs`""
    $triggers = @(
        New-ScheduledTaskTrigger -Daily -At $Config.wallpaper.time
        New-ScheduledTaskTrigger -AtLogOn -User $Account
    )
    # Runs late if the computer was off at the set time, and also on battery.
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -Compatibility Win8 -Hidden
    $principal = New-ScheduledTaskPrincipal -UserId $Account -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $Name -Action $action -Trigger $triggers -Settings $settings -Principal $principal -Description 'Updates the countdown wallpaper daily and at logon' -Force | Out-Null
}

function Invoke-FirstRun([string]$TaskName) {
    # Runs the task in the user's session and waits for it. This may take a while when
    # the images are encrypted, because the first run asks for the key.
    $before = (Get-ScheduledTaskInfo -TaskName $TaskName).LastRunTime
    Start-ScheduledTask -TaskName $TaskName
    $deadline = (Get-Date).AddMinutes(10)
    do {
        Start-Sleep -Seconds 2
        $info = Get-ScheduledTaskInfo -TaskName $TaskName
        $finished = $info.LastRunTime -gt $before -and (Get-ScheduledTask -TaskName $TaskName).State -ne 'Running'
    } until ($finished -or (Get-Date) -gt $deadline)

    if (-not $finished) { throw 'The first wallpaper update did not finish within 10 minutes.' }
    if ($info.LastTaskResult -ne 0) { throw "The first wallpaper update failed (code $($info.LastTaskResult))." }
}

try {
    $user = Get-DesktopUser
    # The user's own TEMP folder: this process may run as another (administrator) account.
    $LogFile = Join-Path $user.Profile 'AppData\Local\Temp\wallpaper_countdown_install.log'
    Write-Log "Installing for $($user.Account)."

    $appDir = Join-Path $user.Profile 'AppData\Roaming\.wallpaper_countdown'
    Install-Files $appDir $user.Account
    Write-Log "Downloaded to $appDir."

    $config = Get-Content -LiteralPath "$appDir\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $taskName = "$($config.system.taskName)-$($user.Sid)"
    Register-Task $taskName $appDir $config $user.Account
    Write-Log "Registered the scheduled task $taskName."

    Invoke-FirstRun $taskName
    Write-Log 'Installed.'
    [System.Windows.Forms.MessageBox]::Show("The countdown wallpaper is installed for $($user.Account).", 'Wallpaper Installer') | Out-Null
}
catch {
    Write-Log "Failed: $_"
    [System.Windows.Forms.MessageBox]::Show("Installation failed: $_`n`nLog: $LogFile", 'Wallpaper Installer') | Out-Null
    exit 1
}
