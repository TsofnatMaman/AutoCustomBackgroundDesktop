# Installs the app for the current Windows user: downloads the files it needs from this repository, keeps only its
# Src folder in their %APPDATA%\.wallpaper_countdown, registers a scheduled task that runs Src/daily_run.ps1
# daily and at logon, and runs it once.
#
# It needs no administrator rights: the files, the task and the wallpaper are all the
# user's own.
#
#   install.exe           a wizard: shows what will be installed, lets the user choose the
#                         daily time and where to show the countdown, and installs.
#   install.exe -Silent   installs with the time and places in the repository's config.json.
param(
    [switch]$Silent,
    # A ZIP of the repository to install from instead of GitHub (for tests); by default
    # the branch below on GitHub, of which only the needed files are downloaded.
    [string]$Source
)

# Set by .github/workflows/auto-update-config.yml from the repository and branch.
$githubUsername = 'TsofnatMaman'
$githubRepoName = 'AutoCustomBackgroundDesktop'
$githubBranchName = 'test'

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 'Tls12'
$AppDir = Join-Path $env:APPDATA '.wallpaper_countdown'
$LogFile = Join-Path $env:TEMP 'wallpaper_countdown_install.log'
$Zip = Join-Path $env:TEMP "wallpaper_countdown_$([guid]::NewGuid()).zip"
$ExitCode = 1
$Window = $null
. "$PSScriptRoot\SetupWindow.ps1"

function Write-Log([string]$Message) {
    Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8
}

# --- Installing ---------------------------------------------------------------------

function Get-InstallUser {
    # The user running this, who must be the one signed in to this desktop: started as
    # another account (for example with "Run as administrator" and an administrator's
    # password), the installer would set the countdown up for that account instead.
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    $session = (Get-Process -Id $PID).SessionId
    $desktopUsers = @(Get-CimInstance Win32_Process -Filter "Name = 'explorer.exe' AND SessionId = $session" |
        ForEach-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid).Sid } | Where-Object { $_ })
    if ($desktopUsers -and $desktopUsers -notcontains $me.User.Value) {
        throw "The installer runs as $($me.Name), who is not the user signed in to this desktop. Start it again with a double-click, without ""Run as administrator""."
    }
    return [pscustomobject]@{ Sid = $me.User.Value; Account = $me.Name }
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

# --- The repository's files -----------------------------------------------------------
# Only what is needed is downloaded: the repository's file list (one request), its Src
# folder (the program, about 600 KB) and, to check the access key, the encrypted picture.
# Not the whole repository: the picture can be many megabytes.

$PackageNames = @()   # the paths of all the repository's files, such as "Src/config.json"

function Get-WebBytes([string]$Url) {
    $request = [Net.WebRequest]::Create([uri]$Url)
    $request.UserAgent = 'wallpaper-installer'   # GitHub's API refuses requests without one
    $request.Timeout = 60000
    $response = $request.GetResponse()
    try {
        $copy = [IO.MemoryStream]::new()
        $response.GetResponseStream().CopyTo($copy)
        return , $copy.ToArray()
    }
    finally { $response.Dispose() }
}

function Get-EscapedPath([string]$Path) {
    return ($Path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
}

function Open-Package {
    # Reads the list of the repository's files. With -Source, from that ZIP instead.
    if ($Source) {
        Save-Download $Source $Zip
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
        try {
            # A single "<repository>-<branch>" folder holds everything. Some ZIP tools
            # separate folders with \ instead of /.
            $script:PackageNames = @($archive.Entries | Where-Object Name |
                ForEach-Object { $_.FullName -replace '\\', '/' -replace '^[^/]+/', '' })
        }
        finally { $archive.Dispose() }
        return
    }
    Set-Status 'מחפשים את הקבצים...'
    $url = "https://api.github.com/repos/$githubUsername/$githubRepoName/git/trees/$(Get-EscapedPath $githubBranchName)?recursive=1"
    $tree = [Text.Encoding]::UTF8.GetString((Get-WebBytes $url)) | ConvertFrom-Json
    if ($tree.truncated) { throw 'The repository has too many files to list.' }
    $script:PackageNames = @($tree.tree | Where-Object type -eq 'blob' | ForEach-Object { $_.path })
}

function Get-PackageFile([string]$Path) {
    # The bytes of a file of the repository, given its path, or $null if there is none.
    $Path = $Path.Replace('\', '/').TrimStart('/')
    if ($PackageNames -cnotcontains $Path) { return $null }
    if (-not $Source) {
        return , (Get-WebBytes "https://raw.githubusercontent.com/$githubUsername/$githubRepoName/$githubBranchName/$(Get-EscapedPath $Path)")
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entry = $archive.Entries | Where-Object { ($_.FullName -replace '\\', '/' -replace '^[^/]+/', '') -ceq $Path } | Select-Object -First 1
        $stream = $entry.Open()
        $copy = [IO.MemoryStream]::new()
        try { $stream.CopyTo($copy); return , $copy.ToArray() }
        finally { $stream.Dispose(); $copy.Dispose() }
    }
    finally { $archive.Dispose() }
}

function Read-PackageConfig {
    $bytes = Get-PackageFile 'Src/config.json'
    if (-not $bytes) { throw 'The download has no Src/config.json.' }
    return [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json
}

function Import-PackageCrypto {
    # Loads the repository's Src/Modules/Crypto.psm1, to check the access key here. From
    # its text, not as a file: Windows can refuse to load script files.
    $bytes = Get-PackageFile 'Src/Modules/Crypto.psm1'
    if (-not $bytes) { return $false }
    $text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
    New-Module -Name WpeCrypto -ScriptBlock ([scriptblock]::Create($text)) | Import-Module -Global
    return $true
}

function Initialize-Installation {
    # Checks the user, lists the repository's files and reads its config.json.
    $script:User = Get-InstallUser
    Write-Log "Installing for $($User.Account) from $(if ($Source) { $Source } else { "$githubUsername/$githubRepoName ($githubBranchName)" })."

    Open-Package
    $script:Config = Read-PackageConfig
    $script:TaskName = "$($Config.system.taskName)-$($User.Sid)"
    $script:TargetDate = $Config.wallpaper.targetDate -as [datetime]
    if (-not $TargetDate) { throw 'config.json has no valid wallpaper.targetDate.' }
    if (-not ($Config.wallpaper.time -as [datetime])) { throw 'config.json has no valid wallpaper.time.' }
    $script:DaysLeft = ($TargetDate - (Get-Date).Date).Days
    $script:Choices = @{
        Time       = $Config.wallpaper.time
        Desktop    = $Config.wallpaper.targets.desktop -ne $false
        LockScreen = $Config.wallpaper.targets.lockScreen -eq $true
        Key        = $null
    }

    # An encrypted image ("<image>.enc") needs the access key. It is asked for here, and
    # checked against the image in the repository, so that the first update has it. If the
    # image cannot be checked, daily_run.ps1 asks for the key itself.
    $script:EncryptedImage = $null
    if ($Config.github.imagePath -match '\.enc$') {
        try {
            $image = Get-PackageFile $Config.github.imagePath
            if ($image -and (Import-PackageCrypto)) { $script:EncryptedImage = $image }
        }
        catch { Write-Log "The access key cannot be checked here: $_" }
    }
}

function Install-Files([string]$AppDir) {
    # Only the program (the repository's Src folder), not the rest of the repository: the
    # pictures are downloaded one at a time when they are needed.
    $staging = "$AppDir.new"
    try {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $staging | Out-Null
        $root = [IO.Path]::GetFullPath($staging) + [IO.Path]::DirectorySeparatorChar
        $files = @($PackageNames | Where-Object { $_ -match '^Src/.+' })
        $done = 0
        foreach ($name in $files) {
            Set-Status ('הורדו {0} מתוך {1} קבצים' -f $done, $files.Count)
            $target = [IO.Path]::GetFullPath((Join-Path $staging $name))
            if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { throw "Unsafe path in the download: $name" }
            New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
            [IO.File]::WriteAllBytes($target, (Get-PackageFile $name))
            $done++
        }
        if (-not (Test-Path (Join-Path $staging 'Src\daily_run.ps1'))) { throw 'The download has no Src folder.' }
        # The note that the app changed the lock screen outlives a reinstall: without it
        # uninstall.ps1 would leave that picture on the lock screen.
        $flag = Join-Path $AppDir 'cache\lockscreen-applied.flag'
        if (Test-Path $flag) {
            New-Item -ItemType Directory -Force -Path (Join-Path $staging 'cache') | Out-Null
            Copy-Item -LiteralPath $flag -Destination (Join-Path $staging 'cache')
        }
        if (Test-Path $AppDir) { Remove-Item -LiteralPath $AppDir -Recurse -Force }
        Move-Item -LiteralPath $staging -Destination $AppDir
    }
    finally { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
}

function Save-Settings([string]$AppDir, [bool]$Desktop, [bool]$LockScreen) {
    # The places the user chose. daily_run.ps1 prefers them to config.json, which the
    # repository may change.
    @{ targets = @{ desktop = $Desktop; lockScreen = $LockScreen } } | ConvertTo-Json |
        Set-Content -LiteralPath (Join-Path $AppDir 'settings.json') -Encoding UTF8
    # The access key, stored for this Windows user only.
    if ($Choices.Key) { Save-WpeKey (Join-Path $AppDir 'key.dat') $Choices.Key }
}

function Register-Task([string]$Name, [string]$AppDir, [string]$Time, [string]$Account) {
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$AppDir\Src\run_hidden.vbs`""
    # The logon of this user only: a task that starts at any user's logon needs
    # administrator rights.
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
    @{ Name = 'העתקת הקבצים'; Action = { Install-Files $AppDir } }
    @{ Name = 'שמירת ההגדרות'; Action = { Save-Settings $AppDir $Choices.Desktop $Choices.LockScreen } }
    @{ Name = 'רישום העדכון היומי'; Action = { Register-Task $TaskName $AppDir $Choices.Time $User.Account } }
    @{
        Name   = 'עדכון ראשון של הרקע'
        Action = {
            Set-Status $(if ($Choices.Key) { 'מעדכנים את הרקע...' } else { 'אם ייפתח חלון של קוד גישה, הזינו בו את הקוד שקיבלתם.' })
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

function Write-Scene($Screen, $Graphics) {
    # A small screen with the sunrise scene of the guide page's wallpaper mock-up.
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Screen $Graphics
    $w = $Screen.Width; $h = $Screen.Height
    $frame = New-RoundedPath 2.5 2.5 ($w - 5) ($h - 5) 14
    $Graphics.SetClip($frame)
    $sky = New-GradientBrush ([Drawing.RectangleF]::new(0, 0, $w, $h)) '#0a1d4d', '#3b2a9e', '#c2448f', '#ff8a3d' 90 0, .45, .75, 1
    $Graphics.FillRectangle($sky, 0, 0, $w, $h)
    $sky.Dispose()
    Add-Glow $Graphics ($w * .5) ($h * .62) 320 180 Sun 170
    $sun = [Drawing.SolidBrush]::new((Get-Color Sun))
    $Graphics.FillEllipse($sun, [single]($w * .5 - 38), [single]($h * .62 - 38), [single]76, [single]76)
    $sun.Dispose()
    foreach ($ridge in @(
            @('#5b2bb0', @(0, .78), @(.18, .52), @(.34, .7), @(.55, .46), @(.74, .68), @(.9, .5), @(1, .62)),
            @('#0b2a6b', @(0, .9), @(.22, .66), @(.42, .86), @(.62, .7), @(.84, .9), @(1, .76)))) {
        $points = [Drawing.PointF[]]@(
            [Drawing.PointF]::new(0, $h)
            foreach ($point in $ridge[1..($ridge.Count - 1)]) { [Drawing.PointF]::new($w * $point[0], $h * $point[1]) }
            [Drawing.PointF]::new($w, $h))
        $brush = [Drawing.SolidBrush]::new((Get-Color $ridge[0]))
        $Graphics.FillPolygon($brush, $points)
        $brush.Dispose()
    }
    $Graphics.ResetClip()
    $border = [Drawing.Pen]::new((Get-Color Dark), 5)
    $Graphics.DrawPath($border, $frame)
    $border.Dispose()
    $frame.Dispose()
}

function New-WallpaperPreview([string]$Text) {
    $screen = New-Object Windows.Forms.Panel -Property @{
        Size = [Drawing.Size]::new(580, 176); Margin = [Windows.Forms.Padding]::new(0, 4, 0, 14)
    }
    Set-DoubleBuffered $screen
    $screen.add_Paint({ param($screen, $paint) Write-Scene $screen $paint.Graphics })
    $caption = New-Label $Text 17 White -Bold
    $caption.MinimumSize = [Drawing.Size]::Empty
    $caption.MaximumSize = [Drawing.Size]::new(540, 0)
    $caption.BackColor = Get-Color Dark 140
    $caption.Padding = [Windows.Forms.Padding]::new(12, 4, 12, 4)
    $size = $caption.PreferredSize
    $caption.Location = [Drawing.Point]::new([int]((580 - $size.Width) / 2), [int](176 * .3 - $size.Height / 2))
    $screen.Controls.Add($caption)
    return $screen
}

function Show-Welcome {
    Show-Page 'ברוכים הבאים' 'מה יותקן' @(
        (New-Label "רקע המחשב יציג ספירה לאחור עד $(Get-HebrewDate $TargetDate), ויתעדכן בכל יום." 11)
        (New-WallpaperPreview $Config.wallpaper.text.Replace('{days}', $DaysLeft))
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
    $script:TimeBox = New-TimeField ([datetime]$Choices.Time).ToString('HH:mm')
    $script:DesktopBox = New-Option 'רקע שולחן העבודה' $Choices.Desktop
    $script:LockBox = New-Option 'מסך הנעילה' $Choices.LockScreen
    # A valid time and at least one place.
    $requireOne = { $Window.Primary.Enabled = (Get-TimeField $TimeBox) -and ($DesktopBox.Checked -or $LockBox.Checked) }
    foreach ($box in $DesktopBox, $LockBox) { $box.add_CheckedChanged($requireOne) }
    $TimeBox.Controls[0].add_TextChanged($requireOne)

    Show-Page 'הגדרות' 'מתי ואיפה להציג את הספירה' @(
        (New-Card @(
            (New-Label 'באיזו שעה לעדכן את הרקע בכל יום?' 11 -Bold)
            (New-Label 'בשעון של 24 שעות. הרקע מתעדכן גם בכל כניסה למחשב.' 9.5 Gray)
            $TimeBox
        ))
        (New-Card @(
            (New-Label 'איפה להציג את הספירה?' 11 -Bold)
            $DesktopBox
            $LockBox
        ))
    )
    Set-Buttons $(if ($EncryptedImage) { 'הבא' } else { 'התקנה' }) { Save-Choices; if ($EncryptedImage) { Show-Key } else { Start-Install } } 'הקודם' { Show-Welcome }
    & $requireOne
}

function Save-Choices {
    $Choices.Time = Get-TimeField $TimeBox
    $Choices.Desktop = $DesktopBox.Checked
    $Choices.LockScreen = $LockBox.Checked
}

function Show-Key {
    $script:KeyField = New-KeyField
    $script:KeyBox = $KeyField.Controls[0]
    $script:KeyError = New-Label '' 9.5 Red
    $KeyBox.add_TextChanged({ $KeyError.Text = ''; $KeyField.Tag.Valid = $true; $KeyField.Invalidate(); $Window.Primary.Enabled = [bool]$KeyBox.Text.Trim() })

    Show-Page 'קוד גישה' 'התמונות מוצפנות' @(
        (New-Card @(
            (New-Label 'הזינו את קוד הגישה שקיבלתם' 11 -Bold)
            (New-Label 'הקוד נשמר רק במחשב הזה, ופותח את התמונות בכל עדכון.' 9.5 Gray)
            $KeyField
            $KeyError
        ))
    )
    Set-Buttons 'התקנה' { Confirm-Key } 'הקודם' { Show-Settings }
    $Window.Primary.Enabled = $false
    $KeyBox.Focus() | Out-Null
}

function Confirm-Key {
    $Window.Primary.Enabled = $false
    Set-Status 'בודקים את הקוד...'
    $correct = try { Unprotect-WpeBytes $EncryptedImage $KeyBox.Text | Out-Null; $true } catch { $false }
    Set-Status ''
    if (-not $correct) {
        $KeyError.Text = 'הקוד שגוי, נסו שוב.'
        $KeyField.Tag.Valid = $false
        $KeyField.Invalidate()
        $KeyBox.SelectAll()
        $KeyBox.Focus() | Out-Null
        $Window.Primary.Enabled = $true
        return
    }
    $Choices.Key = $KeyBox.Text
    Start-Install
}

function Start-Install {
    $Window.Busy = $true
    $installed = Install-App
    $Window.Busy = $false
    if ($installed) { Show-Done } else { Show-Failure $script:LastError }
}

function Show-Done {
    $picture = New-Object Windows.Forms.PictureBox -Property @{
        Size = [Drawing.Size]::new(580, 200); SizeMode = 'Zoom'; BackColor = Get-Color Dark
        Padding = [Windows.Forms.Padding]::new(5)
    }
    $wallpaper = Join-Path $env:TEMP 'wallpaper_countdown_images\wallpaper.png'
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
    # this process' rights, which are an administrator's if it was run as one.
    $path = New-Object Windows.Forms.TextBox -Property @{
        Text = $LogFile; ReadOnly = $true; BorderStyle = 'None'; Width = 580
        BackColor = Get-Color Bg; ForeColor = Get-Color Gray; RightToLeft = 'No'
    }
    Show-Page 'ההתקנה נכשלה' '' @(
        (New-Card @((New-Label $Message 11 Red)) Error)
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
