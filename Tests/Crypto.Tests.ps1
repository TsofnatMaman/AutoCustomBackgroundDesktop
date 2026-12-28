BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1" -Force

    $key = 'correct horse battery staple'
    # Encrypted by the website's encryption page (the browser side) with this key.
    $fixture = [IO.File]::ReadAllBytes("$PSScriptRoot/fixtures/wpe1-sample.enc")
    $fixtureText = 'wallpaper-test-vector-' + [string]::new([char[]](0x05E9, 0x05DC, 0x05D5, 0x05DD))

    function ConvertTo-Text([byte[]]$Bytes) { [Text.Encoding]::UTF8.GetString($Bytes) }
}

Describe 'Unprotect-WpeBytes' {
    It 'decrypts a file made by the encryption page' {
        ConvertTo-Text (Unprotect-WpeBytes $fixture $key) | Should -Be $fixtureText
    }

    It 'ignores whitespace around the key' {
        ConvertTo-Text (Unprotect-WpeBytes $fixture "  $key`r`n") | Should -Be $fixtureText
    }

    It 'rejects a wrong key' {
        { Unprotect-WpeBytes $fixture 'another key' } | Should -Throw '*wrong key*'
    }

    It 'rejects a changed byte' {
        $data = Protect-WpeBytes ([byte[]](1..64)) $key
        $data[40] = $data[40] -bxor 1
        { Unprotect-WpeBytes $data $key } | Should -Throw '*wrong key*'
    }

    It 'rejects other files' {
        { Unprotect-WpeBytes ([byte[]](1..200)) $key } | Should -Throw '*WPE1*'
        { Unprotect-WpeBytes ([byte[]](1..10)) $key } | Should -Throw '*too short*'
        { Unprotect-WpeBytes ((Protect-WpeBytes ([byte[]](1..64)) $key)[0..126]) $key } | Should -Throw '*damaged*'
    }
}

Describe 'Protect-WpeBytes' {
    It 'round-trips <Size> bytes' -TestCases @(
        @{ Size = 0 }, @{ Size = 1 }, @{ Size = 16 }, @{ Size = 17 }, @{ Size = 100000 }
    ) {
        $bytes = [byte[]]::new($Size)
        [Random]::new(42).NextBytes($bytes)
        $result = Unprotect-WpeBytes (Protect-WpeBytes $bytes $key) $key
        [Convert]::ToBase64String($result) | Should -Be ([Convert]::ToBase64String($bytes))
    }

    It 'uses a new salt and IV every time' {
        $first = Protect-WpeBytes ([byte[]](1, 2, 3)) $key
        $second = Protect-WpeBytes ([byte[]](1, 2, 3)) $key
        [Convert]::ToBase64String($first) | Should -Not -Be ([Convert]::ToBase64String($second))
    }

    It 'rejects an empty key' {
        { Protect-WpeBytes ([byte[]](1)) '  ' } | Should -Throw '*empty*'
    }
}

Describe 'Save-WpeKey and Read-WpeKey' {
    It 'store the key unreadably and read it back trimmed' {
        $path = Join-Path $TestDrive 'key.dat'
        Save-WpeKey $path '  my secret key '
        Get-Content $path -Raw | Should -Not -Match 'secret'
        Read-WpeKey $path | Should -Be 'my secret key'
    }

    It 'read nothing when no key is stored' {
        Read-WpeKey (Join-Path $TestDrive 'missing.dat') | Should -BeNullOrEmpty
    }
}
