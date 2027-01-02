# Updates of the program itself: the files of Src, other than config.json.
#
# The repository's release/update.json offers a version. It holds two Base64 texts:
#
#   content     UTF-8 JSON: repository, branch, version, commit, notes, settingsVersion (the last
#               version that has new settings to choose, or 0) and files (path, sha256)
#   signature   RSA (PKCS#1 v1.5) with SHA-256 over the bytes of the content
#
# It is made by scripts/publish_update.ps1 with a private key that is never on GitHub, and
# checked with the public key that was installed with the program, Src/update-key.xml. So who
# can change the repository, but has no private key, cannot make installed copies run code.
# The signed content also names the repository and the branch, so that a version signed for
# one branch is refused on another, and its version must be newer than the installed one, so
# that an old version cannot be offered again.

$ProgramFile = '^Src(?:/\w[\w\-]*(?:\.[\w\-]+)*)+\z'   # nothing that could leave the folder

function Get-Sha256([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-ProgramVersion([string]$Folder) {
    # The version of the program in this Src folder.
    return [int](Get-Content -LiteralPath (Join-Path $Folder 'version.txt') -Raw)
}

function Read-Release([byte[]]$Bytes, [string]$PublicKey) {
    # The signed content of an update.json. Nothing in it is read before its signature is checked.
    $package = [Text.Encoding]::UTF8.GetString($Bytes) | ConvertFrom-Json
    $content = [Convert]::FromBase64String($package.content)
    $signature = [Convert]::FromBase64String($package.signature)
    $rsa = [Security.Cryptography.RSA]::Create()
    try {
        $rsa.FromXmlString($PublicKey)
        $valid = $rsa.VerifyData($content, $signature, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    }
    finally { $rsa.Dispose() }
    if (-not $valid) { throw 'update.json is not signed with the key of this program.' }
    return [Text.Encoding]::UTF8.GetString($content) | ConvertFrom-Json
}

function Assert-Release($Release, $Config) {
    # Fails unless a release is for the repository and branch of this config and is well formed.
    $github = $Config.github
    if ($Release.repository -ne "$($github.username)/$($github.repository)" -or $Release.branch -cne $github.branch) {
        throw "The update is for another repository or branch: $($Release.repository) ($($Release.branch))."
    }
    if ("$($Release.version)" -notmatch '^[1-9]\d{0,8}\z') { throw "The update has no valid version: $($Release.version)" }
    if ("$($Release.settingsVersion)" -notmatch '^\d{1,9}\z') { throw "The update has no valid settingsVersion: $($Release.settingsVersion)" }
    if ($Release.commit -notmatch '^[0-9a-f]{40}\z') { throw "The update has no valid commit: $($Release.commit)" }
    foreach ($file in $Release.files) {
        if ($file.path -cnotmatch $ProgramFile -or $file.sha256 -cnotmatch '^[0-9a-f]{64}\z') { throw "The update has a file that is not valid: $($file.path)" }
    }
}

function Save-Release($Config, $Release, [string]$Folder) {
    # Downloads the files of a release, as they are in its commit, to a new Src folder. Each
    # is checked before it is written.
    Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $Folder | Out-Null
    foreach ($file in $Release.files) {
        $bytes = Get-RemoteBytes (Get-RawUrl $Config $file.path $Release.commit) 5MB
        if ((Get-Sha256 $bytes) -cne $file.sha256) { throw "$($file.path) is not the file that was signed." }
        $target = Join-Path $Folder $file.path.Substring('Src/'.Length)
        New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
        [IO.File]::WriteAllBytes($target, $bytes)
    }
    foreach ($name in 'daily_run.ps1', 'run_hidden.vbs', 'uninstall.ps1') {
        if (-not (Test-Path -LiteralPath (Join-Path $Folder $name))) { throw "The update has no $name." }
    }
    # Otherwise the same update would be offered again after it is installed.
    if ((Get-ProgramVersion $Folder) -ne $Release.version) { throw 'The update holds another version than it says.' }
}

function Install-Release([string]$AppDir, [string]$Folder) {
    # Replaces the installed Src folder with a downloaded one, keeping its config.json. Whole
    # folders are renamed, so that old and new files never mix, and if the new one cannot take
    # the place of the old one, the old one returns.
    $AppDir = [IO.Path]::GetFullPath($AppDir)
    $installed = Join-Path $AppDir 'Src'
    $previous = Join-Path $AppDir 'Src.old'
    Copy-Item -LiteralPath (Join-Path $installed 'config.json') -Destination $Folder
    $version = Get-ProgramVersion $Folder
    Remove-Item -LiteralPath $previous -Recurse -Force -ErrorAction SilentlyContinue
    [IO.Directory]::Move($installed, $previous)
    try { [IO.Directory]::Move($Folder, $installed) }
    catch {
        [IO.Directory]::Move($previous, $installed)
        throw
    }
    Remove-Item -LiteralPath $previous -Recurse -Force -ErrorAction SilentlyContinue

    # The version that Settings > Installed apps shows; see install.ps1.
    $entry = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$(Split-Path $AppDir -Leaf)"
    Set-ItemProperty -LiteralPath $entry -Name DisplayVersion -Value "$version" -ErrorAction SilentlyContinue
}

Export-ModuleMember -Function Get-Sha256, Get-ProgramVersion, Read-Release, Assert-Release, Save-Release, Install-Release
