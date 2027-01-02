# Makes key pairs and signed update.json files for the tests, apart from the code of
# scripts/publish_update.ps1, so that the two check each other.

function New-SigningKey {
    $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(2048)
    try { return @{ Private = $rsa.ToXmlString($true); Public = $rsa.ToXmlString($false) } } finally { $rsa.Dispose() }
}

function New-SignedText([string]$Content, [string]$PrivateKey) {
    # The bytes of an update.json with this content.
    $bytes = [Text.Encoding]::UTF8.GetBytes($Content)
    $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new()
    try {
        $rsa.FromXmlString($PrivateKey)
        $signature = $rsa.SignData($bytes, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    }
    finally { $rsa.Dispose() }
    $package = @{ content = [Convert]::ToBase64String($bytes); signature = [Convert]::ToBase64String($signature) }
    return , [Text.Encoding]::UTF8.GetBytes(($package | ConvertTo-Json))
}

function New-SignedRelease([string]$Root, [int]$Version, [string]$PrivateKey, [string]$Repository = 'user/repo', [string]$Branch = 'main', [int]$SettingsVersion = 0) {
    # The update.json of the files in $Root\Src, other than config.json.
    $src = (Get-Item -LiteralPath (Join-Path $Root 'Src')).FullName
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File | Where-Object Name -NE 'config.json' | ForEach-Object {
        @{ path = 'Src' + $_.FullName.Substring($src.Length).Replace('\', '/'); sha256 = (Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant() }
    })
    $release = @{ repository = $Repository; branch = $Branch; version = $Version; commit = 'a' * 40; notes = 'תיקונים'; settingsVersion = $SettingsVersion; files = $files }
    return , (New-SignedText ($release | ConvertTo-Json -Depth 3) $PrivateKey)
}

Export-ModuleMember -Function New-SigningKey, New-SignedText, New-SignedRelease
