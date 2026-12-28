# The "WPE1" format that the website's encryption page encrypts images with:
#
#   "WPE1" | salt (16 bytes) | IV (16 bytes) | AES-256-CBC ciphertext | HMAC-SHA256 tag (32 bytes)
#
# PBKDF2-HMAC-SHA256(key, salt, 200000 rounds) gives 64 bytes: the AES key, then the
# HMAC key. The tag covers everything before it. The key is trimmed and NFC-normalized
# first, so a pasted trailing space does not break it.

$Magic = [byte[]](0x57, 0x50, 0x45, 0x31)
$HeaderLength = 36
$TagLength = 32

function Get-DerivedKeys([string]$Key, [byte[]]$Salt) {
    if ([string]::IsNullOrWhiteSpace($Key)) { throw 'The key is empty.' }
    $password = [Text.Encoding]::UTF8.GetBytes($Key.Trim().Normalize([Text.NormalizationForm]::FormC))
    $kdf = [Security.Cryptography.Rfc2898DeriveBytes]::new($password, $Salt, 200000, [Security.Cryptography.HashAlgorithmName]::SHA256)
    try { $bytes = $kdf.GetBytes(64) } finally { $kdf.Dispose() }
    return @{ Aes = [byte[]]$bytes[0..31]; Mac = [byte[]]$bytes[32..63] }
}

function Get-Tag([byte[]]$MacKey, [byte[]]$Data, [int]$Count) {
    $hmac = [Security.Cryptography.HMACSHA256]::new($MacKey)
    try { return , $hmac.ComputeHash($Data, 0, $Count) } finally { $hmac.Dispose() }
}

function Invoke-Aes([byte[]]$Key, [byte[]]$IV, [bool]$Encrypt, [byte[]]$Data, [int]$Offset, [int]$Count) {
    $aes = [Security.Cryptography.Aes]::Create()
    try {
        $aes.Mode = 'CBC'
        $aes.Padding = 'PKCS7'
        $transform = if ($Encrypt) { $aes.CreateEncryptor($Key, $IV) } else { $aes.CreateDecryptor($Key, $IV) }
        try { return , $transform.TransformFinalBlock($Data, $Offset, $Count) } finally { $transform.Dispose() }
    }
    finally { $aes.Dispose() }
}

function Protect-WpeBytes([byte[]]$Bytes, [string]$Key) {
    $salt = [byte[]]::new(16)
    $iv = [byte[]]::new(16)
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($salt); $random.GetBytes($iv) } finally { $random.Dispose() }

    $keys = Get-DerivedKeys $Key $salt
    $cipher = Invoke-Aes $keys.Aes $iv $true $Bytes 0 $Bytes.Length
    $body = [byte[]]($Magic + $salt + $iv + $cipher)
    return , [byte[]]($body + (Get-Tag $keys.Mac $body $body.Length))
}

function Unprotect-WpeBytes([byte[]]$Data, [string]$Key) {
    if ($Data.Length -lt $HeaderLength + 16 + $TagLength) { throw 'The encrypted file is too short.' }
    for ($i = 0; $i -lt $Magic.Length; $i++) {
        if ($Data[$i] -ne $Magic[$i]) { throw 'The file is not in the WPE1 format.' }
    }
    $cipherLength = $Data.Length - $HeaderLength - $TagLength
    if ($cipherLength % 16) { throw 'The encrypted file is damaged.' }

    $keys = Get-DerivedKeys $Key ([byte[]]$Data[4..19])

    # Check the tag before decrypting, comparing every byte so timing reveals nothing.
    $expected = Get-Tag $keys.Mac $Data ($HeaderLength + $cipherLength)
    $difference = 0
    for ($i = 0; $i -lt $TagLength; $i++) {
        $difference = $difference -bor ($expected[$i] -bxor $Data[$HeaderLength + $cipherLength + $i])
    }
    if ($difference) { throw 'Wrong key or damaged file.' }

    return , (Invoke-Aes $keys.Aes ([byte[]]$Data[20..35]) $false $Data $HeaderLength $cipherLength)
}

# The key is stored with Windows DPAPI, so only the same Windows user can read it back.

function Save-WpeKey([string]$Path, [string]$Key) {
    ConvertTo-SecureString $Key.Trim() -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -LiteralPath $Path
}

function Read-WpeKey([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $secure = (Get-Content -LiteralPath $Path -Raw).Trim() | ConvertTo-SecureString
    return [Net.NetworkCredential]::new('', $secure).Password
}

Export-ModuleMember -Function Protect-WpeBytes, Unprotect-WpeBytes, Save-WpeKey, Read-WpeKey
