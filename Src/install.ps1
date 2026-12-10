# Installs the app for the Windows user whose desktop it is started from: downloads this
# repository into their %APPDATA%\.wallpaper_countdown, registers a scheduled task that
# runs Src/daily_run.ps1 daily and at logon, and runs it once.
#
# Built into install.exe, which asks for administrator rights. The user may approve with
# another (administrator) account, so the target user is found from the desktop session,
# and nothing from the downloaded files runs in this elevated process.
#
#   install.exe           a wizard: shows what will be installed, lets the user choose the
#                         daily time and where to show the countdown, and installs.
#   install.exe -Silent   installs with the time and places in the repository's config.json.
param(
    [switch]$Silent,
    # Where to download the repository's ZIP from; by default the branch below on GitHub.
    [string]$Source
)

# Set by .github/workflows/auto-update-config.yml from the repository and branch.
$githubUsername = 'TsofnatMaman'
$githubRepoName = 'AutoCustomBackgroundDesktop'
$githubBranchName = 'main'

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 'Tls12'
if (-not $Source) { $Source = "https://github.com/$githubUsername/$githubRepoName/archive/refs/heads/$githubBranchName.zip" }
$LogFile = Join-Path $env:TEMP 'wallpaper_countdown_install.log'
$Zip = Join-Path $env:TEMP "wallpaper_countdown_$([guid]::NewGuid()).zip"
$ExitCode = 1
$Window = $null
. "$PSScriptRoot\SetupWindow.ps1"

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

# --- Installing ---------------------------------------------------------------------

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

function Save-Download([string]$Url, [string]$Path) {
    # Like Invoke-WebRequest -OutFile, but shows how much was downloaded. Also takes a
    # local path.
    $response = [Net.WebRequest]::Create([uri]$Url).GetResponse()
    $download = $response.GetResponseStream()
    $file = [IO.File]::Create($Path)
    try {
        $buffer = New-Object byte[] 80KB
        $total = 0
        while (($read = $download.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $file.Write($buffer, 0, $read)
            $total += $read
            Set-Status ('הורדו {0:N1} MB' -f ($total / 1MB))
        }
    }
    finally {
        $file.Dispose()
        $response.Dispose()
    }
}

function Read-PackageConfig([string]$Zip) {
    # The archive holds a single "<repository>-<branch>" folder. Some ZIP tools separate
    # folders with \ instead of /.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entry = $archive.Entries | Where-Object FullName -Match '^[^/\\]+[/\\]Src[/\\]config\.json$' | Select-Object -First 1
        if (-not $entry) { throw 'The download has no Src/config.json.' }
        $reader = [IO.StreamReader]::new($entry.Open())
        try { return $reader.ReadToEnd() | ConvertFrom-Json }
        finally { $reader.Dispose() }
    }
    finally { $archive.Dispose() }
}

function Initialize-Installation {
    # Finds the user, downloads the repository and reads its config.json.
    $script:User = Get-DesktopUser
    # The user's own TEMP folder: this process may run as another (administrator) account.
    $script:LogFile = Join-Path $User.Profile 'AppData\Local\Temp\wallpaper_countdown_install.log'
    $script:AppDir = Join-Path $User.Profile 'AppData\Roaming\.wallpaper_countdown'
    Write-Log "Installing for $($User.Account) from $Source."

    Save-Download $Source $Zip
    $script:Config = Read-PackageConfig $Zip
    $script:TaskName = "$($Config.system.taskName)-$($User.Sid)"
    $script:TargetDate = $Config.wallpaper.targetDate -as [datetime]
    if (-not $TargetDate) { throw 'config.json has no valid wallpaper.targetDate.' }
    if (-not ($Config.wallpaper.time -as [datetime])) { throw 'config.json has no valid wallpaper.time.' }
    $script:DaysLeft = ($TargetDate - (Get-Date).Date).Days
    $script:Choices = @{
        Time       = $Config.wallpaper.time
        Desktop    = $Config.wallpaper.targets.desktop -ne $false
        LockScreen = $Config.wallpaper.targets.lockScreen -eq $true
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

function Install-Files([string]$Zip, [string]$AppDir, [string]$Account) {
    $staging = "$AppDir.new"
    try {
        if (Test-Path $staging) { Remove-Tree $staging }
        Expand-Archive -LiteralPath $Zip -DestinationPath $staging
        if (Test-Path $AppDir) { Remove-Tree $AppDir }
        Move-Item -LiteralPath (Get-ChildItem -LiteralPath $staging -Directory)[0].FullName -Destination $AppDir
    }
    finally {
        if (Test-Path $staging) { Remove-Tree $staging }
    }

    # This process created the files, so give the user (who runs the task) full use of them.
    $acl = Get-Acl -LiteralPath $AppDir
    $acl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($Account, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $AppDir -AclObject $acl
}

function Save-Settings([string]$AppDir, [bool]$Desktop, [bool]$LockScreen) {
    # The places the user chose. daily_run.ps1 prefers them to config.json, which the
    # repository may change.
    @{ targets = @{ desktop = $Desktop; lockScreen = $LockScreen } } | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $AppDir 'settings.json') -Encoding UTF8
}

function Register-Task([string]$Name, [string]$AppDir, [string]$Time, [string]$Account) {
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$AppDir\Src\run_hidden.vbs`""
    $triggers = @(
        New-ScheduledTaskTrigger -Daily -At $Time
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
        Wait-Moment 2000
        $info = Get-ScheduledTaskInfo -TaskName $TaskName
        # Just after it starts, the task can be reported as not running while its result
        # is still 0x41301, "is running".
        $finished = $info.LastRunTime -gt $before -and $info.LastTaskResult -ne 0x41301 -and
            (Get-ScheduledTask -TaskName $TaskName).State -ne 'Running'
    } until ($finished -or (Get-Date) -gt $deadline)

    if (-not $finished) { throw 'The first wallpaper update did not finish within 10 minutes.' }
    if ($info.LastTaskResult -ne 0) { throw "The first wallpaper update failed (code $($info.LastTaskResult))." }
}

$InstallSteps = @(
    @{ Name = 'העתקת הקבצים'; Action = { Install-Files $Zip $AppDir $User.Account } }
    @{ Name = 'שמירת ההגדרות'; Action = { Save-Settings $AppDir $Choices.Desktop $Choices.LockScreen } }
    @{ Name = 'רישום העדכון היומי'; Action = { Register-Task $TaskName $AppDir $Choices.Time $User.Account } }
    @{
        Name   = 'עדכון ראשון של הרקע'
        Action = {
            Set-Status 'אם ייפתח חלון של קוד גישה, הזינו בו את הקוד שקיבלתם.'
            Invoke-FirstRun $TaskName
        }
    }
)

function Install-App {
    # Returns whether the installation succeeded.
    Write-Log "Time $($Choices.Time), desktop $($Choices.Desktop), lock screen $($Choices.LockScreen)."
    $installed = Invoke-Steps $InstallSteps 'מתקין...'
    if ($installed) {
        Write-Log 'Installed.'
        $script:ExitCode = 0
    }
    return $installed
}

# --- The wizard's pages -------------------------------------------------------------

$Title = 'התקנת שעון הספירה לאחור'

function Start-Wizard {
    $Window.Busy = $true
    Show-Page 'מכינים את ההתקנה' 'מורידים את הקבצים...' @((New-ProgressBar -Marquee))
    try { Initialize-Installation }
    catch {
        Write-Log "Failed: $_"
        $Window.Busy = $false
        Show-Failure "$_"
        return
    }
    $Window.Busy = $false
    if ($DaysLeft -le 0) { Show-Ended } else { Show-Welcome }
}

function Get-HebrewDate([datetime]$Date) {
    return $Date.ToString('d בMMMM yyyy', [Globalization.CultureInfo]'he-IL')
}

function Show-Welcome {
    $preview = New-Label $Config.wallpaper.text.Replace('{days}', $DaysLeft) 22 White -Bold
    $preview.AutoSize = $false
    $preview.Size = [Drawing.Size]::new(580, 96)
    $preview.TextAlign = 'MiddleCenter'
    $preview.BackColor = Get-Color Dark
    $preview.Margin = [Windows.Forms.Padding]::new(0, 6, 0, 14)

    Show-Page 'ברוכים הבאים' 'מה יותקן' @(
        (New-Label "רקע המחשב יציג ספירה לאחור עד $(Get-HebrewDate $TargetDate), ויתעדכן בכל יום." 11)
        $preview
        (New-Label "ההתקנה היא עבור המשתמש $($User.Account)." 10 Gray)
    )
    Set-Buttons 'הבא' { Show-Settings } 'ביטול' { $Window.Form.Close() }
}

function Show-Ended {
    Show-Page 'הספירה כבר הסתיימה' '' @(
        (New-Label "תאריך היעד, $(Get-HebrewDate $TargetDate), כבר עבר, ולכן אין מה להתקין." 11)
    )
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

function Show-Settings {
    $script:TimeBox = New-Object Windows.Forms.DateTimePicker -Property @{
        Format = 'Custom'; CustomFormat = 'HH:mm'; ShowUpDown = $true; Width = 90
        RightToLeft = 'No'; Margin = [Windows.Forms.Padding]::new(0, 0, 0, 18)
    }
    $TimeBox.Value = [datetime]::Today + ([datetime]$Choices.Time).TimeOfDay

    $script:DesktopBox = New-Object Windows.Forms.CheckBox -Property @{ Text = 'רקע שולחן העבודה'; Checked = $Choices.Desktop; AutoSize = $true }
    $script:LockBox = New-Object Windows.Forms.CheckBox -Property @{ Text = 'מסך הנעילה'; Checked = $Choices.LockScreen; AutoSize = $true }
    $requireOne = { $Window.Primary.Enabled = $DesktopBox.Checked -or $LockBox.Checked }
    foreach ($box in $DesktopBox, $LockBox) { $box.add_CheckedChanged($requireOne) }

    Show-Page 'הגדרות' 'מתי ואיפה להציג את הספירה' @(
        (New-Label 'באיזו שעה לעדכן את הרקע בכל יום? (הוא מתעדכן גם בכל כניסה למחשב)' 11)
        $TimeBox
        (New-Label 'איפה להציג את הספירה?' 11)
        $DesktopBox
        $LockBox
    )
    Set-Buttons 'התקנה' { Start-Install } 'הקודם' { Show-Welcome }
    & $requireOne
}

function Start-Install {
    $Choices.Time = $TimeBox.Value.ToString('HH:mm')
    $Choices.Desktop = $DesktopBox.Checked
    $Choices.LockScreen = $LockBox.Checked

    $Window.Busy = $true
    $installed = Install-App
    $Window.Busy = $false
    if ($installed) { Show-Done } else { Show-Failure $script:LastError }
}

function Show-Done {
    $picture = New-Object Windows.Forms.PictureBox -Property @{
        Size = [Drawing.Size]::new(580, 200); SizeMode = 'Zoom'; BackColor = Get-Color Light
    }
    $wallpaper = Join-Path $AppDir 'cache\wallpaper.png'
    if (Test-Path $wallpaper) {
        $picture.Image = [Drawing.Image]::FromStream([IO.MemoryStream]::new([IO.File]::ReadAllBytes($wallpaper)))
    }

    $places = @(if ($Choices.Desktop) { 'שולחן העבודה' }; if ($Choices.LockScreen) { 'מסך הנעילה' }) -join ' ועל '
    Show-Page 'ההתקנה הסתיימה' 'הכול מוכן' @(
        (New-Label "הספירה מוצגת על $places ומתעדכנת בכל יום בשעה $($Choices.Time). כך היא נראית עכשיו:" 11)
        $picture
    )
    Set-Buttons 'סיום' { $Window.Form.Close() }
}

function Show-Failure([string]$Message) {
    # Shows where the log is instead of opening it: a program started from here would get
    # this process' rights, which may be an administrator's.
    $path = New-Object Windows.Forms.TextBox -Property @{
        Text = $LogFile; ReadOnly = $true; BorderStyle = 'None'; Width = 580
        BackColor = Get-Color White; ForeColor = Get-Color Gray; RightToLeft = 'No'
    }
    Show-Page 'ההתקנה נכשלה' '' @(
        (New-Label $Message 11 Red)
        (New-Label 'פרטים נוספים ביומן ההתקנה:' 9 Gray)
        $path
    )
    Set-Buttons 'סגירה' { $Window.Form.Close() }
}

# --- Main ---------------------------------------------------------------------------

try {
    if ($Silent) {
        Initialize-Installation
        if ($DaysLeft -le 0) { throw "The target date $($Config.wallpaper.targetDate) has passed; there is nothing to install." }
        Install-App | Out-Null
    }
    else {
        $Window = New-SetupWindow $Title
        $Window.Form.add_Shown({ Start-Wizard })
        [Windows.Forms.Application]::Run($Window.Form)
        if ($ExitCode -ne 0) { Write-Log 'The installer was closed.' }
    }
}
catch { Write-Log "Failed: $_" }
finally { Remove-Item -LiteralPath $Zip -Force -ErrorAction SilentlyContinue }
exit $ExitCode
