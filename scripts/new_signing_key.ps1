# Makes the key pair that signs updates of the program (see Src/Modules/Update.psm1). Run it
# once, on your own computer:
#
#   .\scripts\new_signing_key.ps1
#
# The private key is kept outside the repository, encrypted with a passphrase. Keep a copy of
# the file and the passphrase in another safe place, and never commit or send them: without
# them no update can be signed, and the installed copies have to be installed again. The public
# key, Src/update-key.xml, is committed; what is installed from then on accepts your updates.
param(
    [string]$KeyPath,   # of the private key; by default in your user folder
    [string]$Root       # of the repository; by default this one
)

$ErrorActionPreference = 'Stop'
if (-not $KeyPath) { $KeyPath = Join-Path $HOME '.wallpaper_signing/private-key.enc' }
if (-not $Root) { $Root = Split-Path $PSScriptRoot }
Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1"

if (Test-Path -LiteralPath $KeyPath) { throw "There already is a private key in $KeyPath. One key can sign for all your repositories and branches." }
$passphrase, $repeated = foreach ($question in 'Passphrase for the private key (at least 12 characters)', 'The same passphrase again') {
    [Net.NetworkCredential]::new('', (Read-Host $question -AsSecureString)).Password
}
if ($passphrase.Trim().Length -lt 12) { throw 'The passphrase is too short.' }
if ($passphrase -cne $repeated) { throw 'The two passphrases are different.' }

$rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(3072)
try {
    $private = Protect-WpeBytes ([Text.Encoding]::UTF8.GetBytes($rsa.ToXmlString($true))) $passphrase
    $public = $rsa.ToXmlString($false)
}
finally { $rsa.Dispose() }
New-Item -ItemType Directory -Force -Path (Split-Path $KeyPath) | Out-Null
[IO.File]::WriteAllBytes($KeyPath, $private)
[IO.File]::WriteAllText((Join-Path $Root 'Src/update-key.xml'), "$public`n")

Write-Host "The private key is in $KeyPath. Keep a copy of it and of its passphrase in another safe place."
Write-Host 'The public key is in Src/update-key.xml. Commit and push it.'
