$githubUsername = 'TsofnatMaman'
$githubRepoName = 'AutoCustomBackgroundDesktop'
$githubBranchName = 'main'

$RepoUrl = "https://github.com/$githubUsername/$githubRepoName/archive/refs/heads/$githubBranchName.zip"

# Release signing (see docs/RELEASE_SIGNING.md). When a public key is set here, the
# installer only installs the exact commit named in the signed release manifest and
# checks the SHA-256 of every executable file under Src/ before installing anything.
# Leave empty until the signing key has been generated; an empty value keeps the
# previous behaviour (unverified download of the branch ZIP) and logs a warning.
$releasePublicKeyXml = ''

# PS2EXE runs this script in a PowerShell runspace. The user's local
# execution policy may be Restricted even though the EXE itself can start.
# Allow only this installer process to load the downloaded .psm1 modules.
# Domain Group Policy (MachinePolicy/UserPolicy) takes precedence; do not
# override it or silently change the system/user execution policy.
$policyList = Get-ExecutionPolicy -List
$managedPolicy = @($policyList | Where-Object {
    $_.Scope -in @('MachinePolicy', 'UserPolicy') -and $_.ExecutionPolicy -ne 'Undefined'
})
if ($managedPolicy.Count -eq 0) {
    try {
        Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction Stop
    }
    catch {
        Add-Type -AssemblyName System.Windows.Forms
        $msg = "Could not enable PowerShell modules for this installation process: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($msg, 'Wallpaper Installer') | Out-Null
        exit 1
    }
}
else {
    # Respect Group Policy. Local PowerShell modules may still be allowed
    # under RemoteSigned/Unrestricted; let Import-Module check the policy.
    Write-Host "Execution policy is managed by Group Policy: $(Get-ExecutionPolicy)"
}



# An elevated installer can run as a *different* administrator account.
# Resolve the desktop user from explorer.exe in this Windows session, not the
# elevated process token. Never silently pick a user if the session is ambiguous.
function Get-InstallTarget {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $sid = $identity.User.Value

    if ($elevated) {
        $sessionId = (Get-Process -Id $PID).SessionId
        $explorers = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop |
            Where-Object { $_.SessionId -eq $sessionId })
        $candidates = @($explorers | ForEach-Object {
            $owner = Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid -ErrorAction SilentlyContinue
            if ($owner.ReturnValue -eq 0 -and $owner.Sid -match '^S-1-5-21-') { $owner.Sid }
        } | Sort-Object -Unique)
        if ($candidates.Count -ne 1) {
            throw "Could not uniquely identify the desktop user in session $sessionId (found $($candidates.Count)). Sign in as the target user and run the installer from that desktop."
        }
        $sid = $candidates[0]
    }

    $profileKey = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid"
    $profile = (Get-ItemProperty -LiteralPath $profileKey -ErrorAction Stop).ProfileImagePath
    $profile = [Environment]::ExpandEnvironmentVariables($profile)
    if (-not (Test-Path -LiteralPath $profile -PathType Container)) {
        throw "Target profile directory does not exist: $profile"
    }
    $account = ([Security.Principal.SecurityIdentifier]$sid).Translate([Security.Principal.NTAccount]).Value
    return [PSCustomObject]@{ Sid = $sid; Account = $account; Profile = $profile; Elevated = $elevated }
}

Add-Type -AssemblyName System.Windows.Forms
try {
    $target = Get-InstallTarget
}
catch {
    $message = "Cannot determine target Windows user: $($_.Exception.Message)"
    Write-Host $message
    [System.Windows.Forms.MessageBox]::Show($message, "Wallpaper Installer") | Out-Null
    exit 1
}
$localPath = Join-Path $target.Profile "AppData\Roaming\.wallpaper_countdown"
$logDir = Join-Path $target.Profile "AppData\Local\WallpaperCountdown\logs"
$logFile = Join-Path $logDir "install.log"
New-Item -ItemType Directory -Path $logDir -Force -ErrorAction Stop | Out-Null

# download zip and extract it to $env:APPDATA/.wallpaper_countdown
function Write-Log {
    param(
        [string]$Message,
        [string]$Level,
        [string]$LogFile
    )

    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
}

function Extract-Zip {
    param(
        [string]$ZipPath,
        [string]$Destination
    )

    if(-not (Test-Path $ZipPath)) {
        throw "ZIP not found: $ZipPath"
    }

    if(-not (Test-Path $Destination)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # Refuse archives whose entries would be written outside the destination.
    $destinationFull = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $archive.Entries) {
            $entryFull = [System.IO.Path]::GetFullPath((Join-Path $Destination $entry.FullName))
            if (-not $entryFull.StartsWith($destinationFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsafe ZIP entry path: $($entry.FullName)"
            }
        }
    }
    finally {
        $archive.Dispose()
    }

    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $Destination)
}

# Delete a tree without following junctions/symlinks: the install folder lives in a
# user-writable profile, but this may run elevated.
function Remove-TreeSafely {
    param([string]$Path)

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        if ($item.PSIsContainer) { [System.IO.Directory]::Delete($item.FullName, $false) }
        else { [System.IO.File]::Delete($item.FullName) }
    }
    elseif ($item.PSIsContainer) {
        foreach ($child in Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction Stop) {
            Remove-TreeSafely -Path $child.FullName
        }
        Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
    }
    else {
        Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
    }
}

# --- Release integrity -------------------------------------------------------
# These run inside the (possibly elevated) installer EXE and must not depend on
# any downloaded file.
function Get-VerifiedManifestPayload {
    param(
        [string]$PublicKeyXml,
        [string]$ManifestJson
    )

    $manifest = $ManifestJson | ConvertFrom-Json
    if (-not $manifest.payload -or -not $manifest.signature) {
        throw 'Release manifest is malformed.'
    }

    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.FromXmlString($PublicKeyXml)
        $data = [System.Text.Encoding]::UTF8.GetBytes([string]$manifest.payload)
        $signature = [Convert]::FromBase64String([string]$manifest.signature)
        $valid = $rsa.VerifyData($data, 'SHA256', $signature)
    }
    finally {
        $rsa.Dispose()
    }
    if (-not $valid) { throw 'Release manifest signature is invalid.' }

    $payload = [string]$manifest.payload | ConvertFrom-Json
    if ($payload.version -ne 1) { throw 'Unsupported release manifest version.' }
    if ([string]$payload.source_commit -notmatch '^[0-9a-f]{40}$') { throw 'Release manifest has an invalid source commit.' }
    if (-not $payload.files) { throw 'Release manifest lists no files.' }
    return $payload
}

function Assert-TreeMatchesManifest {
    param(
        $Payload,
        [string]$Root
    )

    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $expected = @{}
    foreach ($entry in $Payload.files.PSObject.Properties) {
        $relative = ([string]$entry.Name).Replace('/', '\')
        $expected[$relative.ToLowerInvariant()] = ([string]$entry.Value).ToLowerInvariant()

        $full = [System.IO.Path]::GetFullPath((Join-Path $Root $relative))
        if (-not $full.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "Manifest path escapes the install tree: $($entry.Name)"
        }
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
            throw "File listed in the release manifest is missing: $($entry.Name)"
        }
        $actual = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne ([string]$entry.Value).ToLowerInvariant()) {
            throw "Hash mismatch for $($entry.Name)"
        }
    }

    # Nothing executable may exist under Src\ without being covered by the manifest.
    $executable = @('.ps1', '.psm1', '.psd1', '.vbs', '.exe', '.dll', '.bat', '.cmd', '.js', '.wsf')
    $srcRoot = Join-Path $Root 'Src'
    if (Test-Path -LiteralPath $srcRoot) {
        foreach ($file in Get-ChildItem -LiteralPath $srcRoot -Recurse -File -Force) {
            if ($executable -contains $file.Extension.ToLowerInvariant()) {
                $relative = $file.FullName.Substring($rootFull.Length).ToLowerInvariant()
                if (-not $expected.ContainsKey($relative)) {
                    throw "Unexpected executable file not covered by the release manifest: $relative"
                }
            }
        }
    }
}

function Get-Repo {
    Write-Log "===== INSTALL STARTED =====" "Info" $logFile

    $zipPath = Join-Path $env:TEMP ("wallpaper_" + [guid]::NewGuid().ToString("N") + ".zip")
    $stagingPath = Join-Path $env:TEMP ("wallpaper_extract_" + [guid]::NewGuid().ToString())

    $downloadUrl = $RepoUrl
    $verifiedPayload = $null
    if (-not [string]::IsNullOrWhiteSpace($releasePublicKeyXml)) {
        Write-Log "Verifying signed release manifest..." "Info" $logFile
        $manifestPath = Join-Path $env:TEMP ("wallpaper_manifest_" + [guid]::NewGuid().ToString("N") + ".json")
        try {
            $manifestUrl = "https://raw.githubusercontent.com/$githubUsername/$githubRepoName/$githubBranchName/release/manifest.json"
            Invoke-WebRequest -Uri $manifestUrl -OutFile $manifestPath -Headers @{ "Cache-Control" = "no-cache" } -ErrorAction Stop
            if ((Get-Item -LiteralPath $manifestPath).Length -gt 1048576) { throw "Release manifest is unreasonably large." }
            $verifiedPayload = Get-VerifiedManifestPayload -PublicKeyXml $releasePublicKeyXml -ManifestJson (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8)
        }
        catch {
            Write-Log "Release verification failed: $($_.Exception.Message)" "Error" $logFile
            throw "Release verification failed: $($_.Exception.Message)"
        }
        finally {
            Remove-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
        }
        # Install the exact signed commit, not whatever the branch points to now.
        $downloadUrl = "https://github.com/$githubUsername/$githubRepoName/archive/$($verifiedPayload.source_commit).zip"
    }
    else {
        Write-Log "WARNING: no release public key configured; downloaded code is NOT verified." "Warning" $logFile
    }

    Write-Log "Downloading ZIP..." "Info" $logFile
    try {
        Invoke-WebRequest -Uri $downloadUrl -OutFile $zipPath -ErrorAction Stop
    }
    catch {
        Write-Log "Download failed!" "Error" $logFile
        if (Test-Path $zipPath) { Remove-Item $zipPath -Force -ErrorAction SilentlyContinue }
        throw "Download failed!"
    }

    Write-Log "Extracting ZIP..." "Info" $logFile
    try {
        Extract-Zip -ZipPath $zipPath -Destination $stagingPath
    }
    catch {
        Write-Log "Extraction failed!" "Error" $logFile
        Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
        Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue
        throw "Extraction failed!"
    }

    $innerFolder = Get-ChildItem $stagingPath -Directory | Select-Object -First 1

    if ($verifiedPayload) {
        # Verify before the existing installation is touched.
        try {
            if (-not $innerFolder) { throw "Archive has no content." }
            Assert-TreeMatchesManifest -Payload $verifiedPayload -Root $innerFolder.FullName
            Write-Log "Release integrity verified for commit $($verifiedPayload.source_commit)." "Info" $logFile
        }
        catch {
            Write-Log "Release verification failed: $($_.Exception.Message)" "Error" $logFile
            Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
            Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue
            throw "Release verification failed: $($_.Exception.Message)"
        }
    }

    if ($innerFolder) {
        try {
            foreach ($existing in Get-ChildItem -LiteralPath $localPath -Force -ErrorAction Stop) {
                Remove-TreeSafely -Path $existing.FullName
            }
        }
        catch {
            Write-Log "Failed to clear existing installation!" "Error" $logFile
            Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
            Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue
            throw "Failed to clear existing installation!"
        }

        Get-ChildItem $innerFolder.FullName -Force | ForEach-Object {
            Move-Item $_.FullName -Destination $localPath -Force
        }
        Remove-Item $innerFolder.FullName -Recurse -Force
    }

    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
    Remove-Item $stagingPath -Recurse -Force -ErrorAction SilentlyContinue
}

# config ScheduledTask to run in $cfg.wallpaper.time that runs the daily_run every day. when possible, for example, if the computer is off, it will run when it turns on and the user logs in. also runs on battery mode.
function Set-ScheduledTask {
    $configFilePath = Join-Path $localPath "Src\config.json"

    Write-Log "Get configuration..." "Info" $logFile

    # Do not Import-Module anything from the downloaded tree here: this process may
    # be elevated, and downloaded module code must only ever run as the limited user.
    if (-not (Test-Path -LiteralPath $configFilePath)) {
        throw "Config File Path ($configFilePath) not provided or does not exist."
    }
    $cfg = Get-Content -LiteralPath $configFilePath -Raw | ConvertFrom-Json
    Write-Log "Configuration loaded successfully" "Info" $logFile

    if ([string]$cfg.system.taskName -notmatch '^[A-Za-z0-9._-]{1,64}$') {
        throw "Invalid system.taskName in configuration."
    }
    $parsedTime = [datetime]::MinValue
    if (-not [datetime]::TryParse([string]$cfg.wallpaper.time, [ref]$parsedTime)) {
        throw "Invalid wallpaper.time in configuration."
    }
    
    Write-Log "Creating scheduled task..." "Info" $logFile
    # $action = New-ScheduledTaskAction `
    #     -Execute "powershell.exe" `
    #     -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$env:APPDATA\.wallpaper_countdown\Src\daily_run.ps1`"" # -NoExit

    $action = New-ScheduledTaskAction `
        -Execute "wscript.exe" `
        -Argument "`"$(Join-Path $localPath 'Src\run_hidden.vbs')`""

    $dailyTrigger = New-ScheduledTaskTrigger -Daily -At $cfg.wallpaper.time
    $logonTrigger = New-ScheduledTaskTrigger -AtLogOn

    $setting = New-ScheduledTaskSettingsSet `
        -StartWhenAvailable `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew `
        -Compatibility Win8 `
        -Hidden

    $user = $target.Account
    $sid = $target.Sid
    $taskName = "$($cfg.system.taskName)-$sid"
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited

    try {
        Write-Log "try register task" "Info" $logFile
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        Register-ScheduledTask -TaskName $taskName -Action $action -Trigger @($dailyTrigger, $logonTrigger) -Settings $setting -Principal $principal -Description "Change wallpaper daily and on logon" -ErrorAction Stop | Out-Null
        $registered = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        $registeredUserId = $registered.Principal.UserId
        if ($registeredUserId -match "^S-1-") {
            $registeredSid = $registeredUserId
        }
        else {
            $registeredSid = ([Security.Principal.NTAccount]$registeredUserId).Translate([Security.Principal.SecurityIdentifier]).Value
        }
        if ($registeredSid -ne $sid) {
            throw "Task owner mismatch: expected $sid but found $registeredSid"
        }
        if ($registered.State -eq "Disabled" -or $registered.Actions.Count -lt 1) {
            throw "Task is disabled or has no action: $taskName"
        }
        Write-Log "Scheduled task verified: $taskName; SID=$registeredSid; state=$($registered.State); script=$($action.Arguments)" "Info" $logFile
        Write-Log "register task succeed!" "Info" $logFile
    }
    catch {
        Write-Log "Register task failed: $($_.Exception.Message). If access is denied, run the installer as administrator from the target user desktop." "Error" $logFile
        throw
    }
}

Add-Type -AssemblyName System.Windows.Forms
New-Item -ItemType Directory -Path $localPath -Force | Out-Null
Write-Log "Start installing for $($target.Account) ($($target.Profile)); elevated=$($target.Elevated)" "Info" $logFile

try {
    Get-Repo
    # Elevated-created files must be writable by the limited interactive task.
    if ($target.Elevated) {
        $acl = Get-Acl -LiteralPath $localPath -ErrorAction Stop
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule -ArgumentList @(
            $target.Account, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $acl.SetAccessRule($rule)
        Set-Acl -LiteralPath $localPath -AclObject $acl -ErrorAction Stop
    }
    Set-ScheduledTask
    Write-Log "Running initial wallpaper update as $($target.Account) via scheduled task..." "Info" $logFile
    $taskName = "$((Get-Content (Join-Path $localPath 'Src\config.json') -Raw | ConvertFrom-Json).system.taskName)-$($target.Sid)"
    $before = (Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction Stop).LastRunTime
    Start-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $deadline = (Get-Date).AddMinutes(3)
    $completed = $false
    do {
        Start-Sleep -Seconds 2
        $status = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction Stop
        if ($status.LastRunTime -gt $before -and $status.LastTaskResult -eq 0 -and (Get-ScheduledTask -TaskName $taskName).State -ne "Running") {
            $completed = $true
            break
        }
        if ($status.LastRunTime -gt $before -and $status.LastTaskResult -notin @(0,267009,267011)) {
            throw "Initial scheduled run returned code $($status.LastTaskResult)"
        }
    } while ((Get-Date) -lt $deadline)
    if (-not $completed) { throw "Initial task run did not complete successfully within 3 minutes. Check Task Scheduler and user cache logs." }
    Write-Log "Install success!" "Info" $logFile
    Write-Host "Install success! Log: $logFile"
    [System.Windows.Forms.MessageBox]::Show("Installation completed successfully.`nLog: $logFile", "Wallpaper Installer") | Out-Null
}
catch {
    $message = "Install failed: $($_.Exception.Message)`nLog: $logFile"
    Write-Log $message "Error" $logFile
    Write-Host $message
    [System.Windows.Forms.MessageBox]::Show($message, "Wallpaper Installer") | Out-Null
    exit 1
}
