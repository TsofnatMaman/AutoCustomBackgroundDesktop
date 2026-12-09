Import-Module "$PSScriptRoot/Logging.psm1"

# Format "WPE1" - shared with docs/encrypt.html (the browser side) and with the
# key check inside Src/install.ps1. Keep all three in sync.
#
#   magic      4 bytes   "WPE1"
#   salt      16 bytes   random, per file
#   iv        16 bytes   random, per file
#   ciphertext  n bytes  AES-256-CBC, PKCS7 padding
#   tag       32 bytes   HMAC-SHA256 over magic || salt || iv || ciphertext
#
# Keys: PBKDF2-HMAC-SHA256(password UTF-8, salt, 200000 iterations) -> 64 bytes.
# Bytes 0-31 are the AES key, bytes 32-63 the HMAC key. The password is trimmed
# and NFC-normalized first so a pasted trailing space or different Unicode form
# does not make a correct key fail.
#
# Requires .NET Framework 4.7.2+ (Windows PowerShell 5.1 on current Windows 10/11)
# for the Rfc2898DeriveBytes overload that accepts a hash algorithm.

$script:WpeMagic = [byte[]](0x57, 0x50, 0x45, 0x31)
$script:WpeSaltLength = 16
$script:WpeIvLength = 16
$script:WpeTagLength = 32
$script:WpeIterations = 200000

function Get-WpeNormalizedKey {
    param([string]$Key)

    if ([string]::IsNullOrWhiteSpace($Key)) { throw "Encryption key is empty." }
    return $Key.Trim().Normalize([System.Text.NormalizationForm]::FormC)
}

function Get-WpeDerivedKeys {
    param([string]$Key, [byte[]]$Salt)

    $passwordBytes = [System.Text.Encoding]::UTF8.GetBytes((Get-WpeNormalizedKey -Key $Key))
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes -ArgumentList @(
        $passwordBytes, $Salt, $script:WpeIterations, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try {
        $material = $kdf.GetBytes(64)
    }
    finally {
        $kdf.Dispose()
    }

    $aesKey = New-Object byte[] 32
    $macKey = New-Object byte[] 32
    [Array]::Copy($material, 0, $aesKey, 0, 32)
    [Array]::Copy($material, 32, $macKey, 0, 32)
    return @{ Aes = $aesKey; Mac = $macKey }
}

function Test-WpeBytesEqual {
    # Constant-time comparison.
    param([byte[]]$A, [byte[]]$B)

    if ($A.Length -ne $B.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $A.Length; $i++) { $diff = $diff -bor ($A[$i] -bxor $B[$i]) }
    return ($diff -eq 0)
}

function Get-WpeTag {
    param([byte[]]$MacKey, [byte[]]$Data, [int]$Count)

    $hmac = New-Object System.Security.Cryptography.HMACSHA256 -ArgumentList (, $MacKey)
    try { return $hmac.ComputeHash($Data, 0, $Count) }
    finally { $hmac.Dispose() }
}

function Protect-WpeBytes {
    # Used by the tests and by tooling; the day-to-day encryption happens in docs/encrypt.html.
    param([byte[]]$Bytes, [string]$Key)

    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $salt = New-Object byte[] $script:WpeSaltLength
        $iv = New-Object byte[] $script:WpeIvLength
        $rng.GetBytes($salt)
        $rng.GetBytes($iv)
    }
    finally { $rng.Dispose() }

    $keys = Get-WpeDerivedKeys -Key $Key -Salt $salt
    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key = $keys.Aes
        $aes.IV = $iv
        $encryptor = $aes.CreateEncryptor()
        try { $cipher = $encryptor.TransformFinalBlock($Bytes, 0, $Bytes.Length) }
        finally { $encryptor.Dispose() }
    }
    finally { $aes.Dispose() }

    $headerLength = $script:WpeMagic.Length + $script:WpeSaltLength + $script:WpeIvLength
    $out = New-Object byte[] ($headerLength + $cipher.Length + $script:WpeTagLength)
    [Array]::Copy($script:WpeMagic, 0, $out, 0, $script:WpeMagic.Length)
    [Array]::Copy($salt, 0, $out, $script:WpeMagic.Length, $script:WpeSaltLength)
    [Array]::Copy($iv, 0, $out, $script:WpeMagic.Length + $script:WpeSaltLength, $script:WpeIvLength)
    [Array]::Copy($cipher, 0, $out, $headerLength, $cipher.Length)
    $tag = Get-WpeTag -MacKey $keys.Mac -Data $out -Count ($headerLength + $cipher.Length)
    [Array]::Copy($tag, 0, $out, $headerLength + $cipher.Length, $script:WpeTagLength)
    return , $out
}

function Unprotect-WpeBytes {
    param([byte[]]$Data, [string]$Key)

    $headerLength = $script:WpeMagic.Length + $script:WpeSaltLength + $script:WpeIvLength
    # Header + at least one AES block + tag.
    if ($Data.Length -lt ($headerLength + 16 + $script:WpeTagLength)) {
        throw "Encrypted file is too short or damaged."
    }
    for ($i = 0; $i -lt $script:WpeMagic.Length; $i++) {
        if ($Data[$i] -ne $script:WpeMagic[$i]) { throw "File is not in the expected encrypted format." }
    }

    $salt = New-Object byte[] $script:WpeSaltLength
    $iv = New-Object byte[] $script:WpeIvLength
    [Array]::Copy($Data, $script:WpeMagic.Length, $salt, 0, $script:WpeSaltLength)
    [Array]::Copy($Data, $script:WpeMagic.Length + $script:WpeSaltLength, $iv, 0, $script:WpeIvLength)

    $cipherLength = $Data.Length - $headerLength - $script:WpeTagLength
    if (($cipherLength % 16) -ne 0) { throw "Encrypted file is damaged." }

    $keys = Get-WpeDerivedKeys -Key $Key -Salt $salt

    # Authenticate before decrypting anything.
    $expectedTag = Get-WpeTag -MacKey $keys.Mac -Data $Data -Count ($headerLength + $cipherLength)
    $actualTag = New-Object byte[] $script:WpeTagLength
    [Array]::Copy($Data, $headerLength + $cipherLength, $actualTag, 0, $script:WpeTagLength)
    if (-not (Test-WpeBytesEqual -A $expectedTag -B $actualTag)) {
        throw "Decryption failed: wrong key or damaged file."
    }

    $aes = [System.Security.Cryptography.Aes]::Create()
    try {
        $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7
        $aes.Key = $keys.Aes
        $aes.IV = $iv
        $decryptor = $aes.CreateDecryptor()
        try { $plain = $decryptor.TransformFinalBlock($Data, $headerLength, $cipherLength) }
        finally { $decryptor.Dispose() }
    }
    finally { $aes.Dispose() }

    return , $plain
}

function Unprotect-WpeFile {
    param([string]$InputPath, [string]$OutputPath, [string]$Key)

    $data = [System.IO.File]::ReadAllBytes($InputPath)
    $plain = Unprotect-WpeBytes -Data $data -Key $Key
    [System.IO.File]::WriteAllBytes($OutputPath, $plain)
}

# ----- Key storage -----
# The key is kept per Windows user with DPAPI (ConvertFrom-SecureString without
# -Key), so the stored file is useless on another account or another PC.

function Save-WpeKey {
    param([string]$Path, [string]$Key)

    $normalized = Get-WpeNormalizedKey -Key $Key
    $secure = ConvertTo-SecureString -String $normalized -AsPlainText -Force
    ConvertFrom-SecureString -SecureString $secure | Set-Content -LiteralPath $Path -Encoding ASCII
}

function Get-WpeKey {
    # Returns the stored key, or $null when none is stored or it cannot be read
    # by the current user.
    param([string]$Path, [string]$LogFile = $null)

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }

    try {
        $secure = (Get-Content -LiteralPath $Path -Raw).Trim() | ConvertTo-SecureString
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
        finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    }
    catch {
        Write-Log -Message "Stored image key could not be read: $($_.Exception.Message)" -Level "Warning" -LogFile $LogFile
        return $null
    }
}

function Import-WpePendingKey {
    # The installer may run elevated as a different account than the wallpaper
    # user, and DPAPI would then protect the key for the wrong account. In that
    # case it leaves the key in a short-lived pending file, which the first run
    # as the real user converts to a DPAPI-protected file and then deletes.
    param([string]$PendingPath, [string]$KeyPath, [string]$LogFile = $null)

    if (-not (Test-Path -LiteralPath $PendingPath -PathType Leaf)) { return $false }

    try {
        $pending = (Get-Content -LiteralPath $PendingPath -Raw -Encoding UTF8)
        Save-WpeKey -Path $KeyPath -Key $pending
        Write-Log -Message "Image key moved into protected storage." -Level "Info" -LogFile $LogFile
        return $true
    }
    catch {
        Write-Log -Message "Could not protect the pending image key: $($_.Exception.Message)" -Level "Error" -LogFile $LogFile
        return $false
    }
    finally {
        Remove-Item -LiteralPath $PendingPath -Force -ErrorAction SilentlyContinue
    }
}

Export-ModuleMember -Function Protect-WpeBytes, Unprotect-WpeBytes, Unprotect-WpeFile, Save-WpeKey, Get-WpeKey, Import-WpePendingKey
