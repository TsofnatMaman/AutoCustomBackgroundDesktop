# Publishes the program in the current commit as a new version, which installed copies offer
# to their users (see Src/Modules/Update.psm1). Run it on your own computer, on the branch the
# app is installed from, when what is in it has been tested:
#
#   .\scripts\publish_update.ps1 -Notes 'What is new, as the users will read it'
#
# Add -NewSettings when the version has something new to choose in the installer, or changes the
# scheduled task: after the update each user gets the page of the settings, with the choices made
# before. Without it, the update is installed and nothing else is asked.
#
# It raises Src/version.txt, signs the files of Src with your private key (made by
# new_signing_key.ps1) and commits both. Nothing is published until you push.
param(
    [Parameter(Mandatory)][string]$Notes,
    [switch]$NewSettings,
    [string]$KeyPath,   # of the private key; by default in your user folder
    [string]$Root       # of the repository; by default this one
)

$ErrorActionPreference = 'Stop'
if (-not $KeyPath) { $KeyPath = Join-Path $HOME '.wallpaper_signing/private-key.enc' }
if (-not $Root) { $Root = Split-Path $PSScriptRoot }
foreach ($module in 'Crypto', 'Update') { Import-Module "$PSScriptRoot/../Src/Modules/$module.psm1" }

function Invoke-Git {
    $output = & git -C $Root @args
    if ($LASTEXITCODE) { throw "git $args failed." }
    return $output
}

function Get-CommittedBytes([string]$Path) {
    # A file exactly as it is in the commit, and so on GitHub: the copy in the folder can have
    # other line endings.
    $start = [Diagnostics.ProcessStartInfo]::new('git', "-C `"$Root`" cat-file blob `"HEAD:$Path`"")
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $process = [Diagnostics.Process]::Start($start)
    $copy = [IO.MemoryStream]::new()
    $process.StandardOutput.BaseStream.CopyTo($copy)
    $process.WaitForExit()
    if ($process.ExitCode) { throw "git could not read $Path." }
    return , $copy.ToArray()
}

if (Invoke-Git status --porcelain) { throw 'There are changes that are not committed.' }
$config = [Text.Encoding]::UTF8.GetString((Get-CommittedBytes 'Src/config.json')).TrimStart([char]0xFEFF) | ConvertFrom-Json
$branch = Invoke-Git rev-parse --abbrev-ref HEAD
if ($branch -cne $config.github.branch) { throw "This is the branch $branch, and the app is installed from $($config.github.branch)." }

# What changed since the last version that this key signed. Only you can tell whether all of
# it is yours: a signature on someone else's change makes every installed copy accept it.
$publicKey = [Text.Encoding]::UTF8.GetString((Get-CommittedBytes 'Src/update-key.xml')).Trim()
$releaseFile = Join-Path $Root 'release/update.json'
$last = try { Read-Release ([IO.File]::ReadAllBytes($releaseFile)) $publicKey } catch { $null }
if ($last) {
    Invoke-Git --no-pager log --oneline "$($last.commit)..HEAD" '--' Src | Out-Host
    Invoke-Git --no-pager diff --stat $last.commit HEAD '--' Src | Out-Host
}
else { Write-Host 'This is the first version signed with this key: check all of Src.' }
if ((Read-Host 'Do you know all of these changes, and want to sign them? (yes/no)') -ne 'yes') { throw 'Nothing was signed.' }

$passphrase = [Net.NetworkCredential]::new('', (Read-Host 'Passphrase of the private key' -AsSecureString)).Password
$rsa = [Security.Cryptography.RSACryptoServiceProvider]::new()
try {
    $rsa.FromXmlString([Text.Encoding]::UTF8.GetString((Unprotect-WpeBytes ([IO.File]::ReadAllBytes($KeyPath)) $passphrase)))
    if ($rsa.ToXmlString($false) -cne $publicKey) { throw 'The private key does not belong to Src/update-key.xml.' }

    $versionFile = Join-Path $Root 'Src/version.txt'
    $version = (Get-ProgramVersion (Join-Path $Root 'Src')) + 1
    [IO.File]::WriteAllText($versionFile, "$version`n")
    Invoke-Git add '--' Src/version.txt | Out-Null
    Invoke-Git commit --quiet -m "Version $version" | Out-Null

    $files = foreach ($path in Invoke-Git ls-tree -r --name-only HEAD Src/) {
        # Each installed copy has its own config.json, and refreshes it every day.
        if ($path -ne 'Src/config.json') { [ordered]@{ path = $path; sha256 = Get-Sha256 (Get-CommittedBytes $path) } }
    }
    $release = [ordered]@{
        repository      = "$($config.github.username)/$($config.github.repository)"
        branch          = $branch
        version         = $version
        commit          = Invoke-Git rev-parse HEAD
        notes           = $Notes
        # Kept from the last version, for computers that skip versions.
        settingsVersion = if ($NewSettings) { $version } elseif ($last) { $last.settingsVersion } else { 0 }
        files           = @($files)
    }
    $content = [Text.Encoding]::UTF8.GetBytes(($release | ConvertTo-Json -Depth 3))
    $signature = $rsa.SignData($content, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
}
finally { $rsa.Dispose() }

$package = [ordered]@{ content = [Convert]::ToBase64String($content); signature = [Convert]::ToBase64String($signature) } | ConvertTo-Json
# The installed copies check the same.
Assert-Release (Read-Release ([Text.Encoding]::UTF8.GetBytes($package)) $publicKey) $config
[IO.File]::WriteAllText($releaseFile, "$package`n")
Invoke-Git add '--' release/update.json | Out-Null
Invoke-Git commit --quiet -m "Publish version $version" | Out-Null

Write-Host "After the update, users $(if ($NewSettings) { 'choose their settings again' } else { 'are asked nothing (-NewSettings was not given)' })."
Write-Host "Version $version is signed. To publish it: git push origin $branch"
