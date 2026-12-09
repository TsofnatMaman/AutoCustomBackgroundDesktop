Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1" -Force

Describe "Crypto (WPE1 format)" {
    BeforeAll {
        $script:key = "correct horse battery staple"
        # Produced by the code inside docs/encrypt.html (the browser side), with
        # surrounding spaces around the key to prove they are ignored.
        $script:fixture = Join-Path $PSScriptRoot "fixtures/wpe1-sample.enc"
        $script:expectedText = "wallpaper-test-vector-" + [string]::new([char[]](0x05E9, 0x05DC, 0x05D5, 0x05DD))
    }

    Context "Interoperability with the browser encryptor" {
        It "decrypts a file made by docs/encrypt.html" {
            $plain = Unprotect-WpeBytes -Data ([System.IO.File]::ReadAllBytes($script:fixture)) -Key $script:key
            [System.Text.Encoding]::UTF8.GetString($plain) | Should -Be $script:expectedText
        }

        It "ignores surrounding whitespace in the key" {
            $plain = Unprotect-WpeBytes -Data ([System.IO.File]::ReadAllBytes($script:fixture)) -Key "  $($script:key)`r`n"
            [System.Text.Encoding]::UTF8.GetString($plain) | Should -Be $script:expectedText
        }

        It "rejects the wrong key" {
            { Unprotect-WpeBytes -Data ([System.IO.File]::ReadAllBytes($script:fixture)) -Key "some other key entirely" } |
                Should -Throw "*wrong key or damaged file*"
        }
    }

    Context "Round trip and tamper detection" {
        It "round-trips arbitrary bytes, including empty and block-aligned input" {
            foreach ($size in 0, 1, 15, 16, 17, 100000) {
                $bytes = New-Object byte[] $size
                (New-Object System.Random 42).NextBytes($bytes)
                $enc = Protect-WpeBytes -Bytes $bytes -Key $script:key
                $dec = Unprotect-WpeBytes -Data $enc -Key $script:key
                $dec.Length | Should -Be $size
                [System.Convert]::ToBase64String($dec) | Should -Be ([System.Convert]::ToBase64String($bytes))
            }
        }

        It "uses a fresh salt and IV every time" {
            $a = Protect-WpeBytes -Bytes ([byte[]](1, 2, 3)) -Key $script:key
            $b = Protect-WpeBytes -Bytes ([byte[]](1, 2, 3)) -Key $script:key
            [System.Convert]::ToBase64String($a) | Should -Not -Be ([System.Convert]::ToBase64String($b))
        }

        It "detects a flipped ciphertext byte" {
            $enc = Protect-WpeBytes -Bytes ([byte[]](1..64)) -Key $script:key
            $enc[40] = $enc[40] -bxor 0x01
            { Unprotect-WpeBytes -Data $enc -Key $script:key } | Should -Throw "*wrong key or damaged file*"
        }

        It "detects a modified tag" {
            $enc = Protect-WpeBytes -Bytes ([byte[]](1..64)) -Key $script:key
            $enc[$enc.Length - 1] = $enc[$enc.Length - 1] -bxor 0x80
            { Unprotect-WpeBytes -Data $enc -Key $script:key } | Should -Throw "*wrong key or damaged file*"
        }

        It "rejects data that is not in the format" {
            { Unprotect-WpeBytes -Data ([byte[]](1..200)) -Key $script:key } | Should -Throw "*expected encrypted format*"
            { Unprotect-WpeBytes -Data ([byte[]](1..10)) -Key $script:key } | Should -Throw "*too short*"
        }

        It "rejects an empty key" {
            { Protect-WpeBytes -Bytes ([byte[]](1)) -Key "  " } | Should -Throw "*empty*"
        }
    }

    Context "Files" {
        It "decrypts a file on disk" {
            $out = Join-Path $TestDrive "plain.bin"
            Unprotect-WpeFile -InputPath $script:fixture -OutputPath $out -Key $script:key
            [System.Text.Encoding]::UTF8.GetString([System.IO.File]::ReadAllBytes($out)) | Should -Be $script:expectedText
        }
    }

    Context "Key storage" -Skip:(-not $IsWindows -and $PSVersionTable.PSVersion.Major -ge 6) {
        It "stores the key protected and reads it back" {
            $path = Join-Path $TestDrive "key.dat"
            Save-WpeKey -Path $path -Key "  my secret key 123 "
            (Get-Content -LiteralPath $path -Raw) | Should -Not -Match "my secret key"
            Get-WpeKey -Path $path | Should -Be "my secret key 123"
        }

        It "returns null when no key file exists" {
            Get-WpeKey -Path (Join-Path $TestDrive "missing.dat") | Should -BeNullOrEmpty
        }

        It "moves a pending key into protected storage and deletes the pending file" {
            $pending = Join-Path $TestDrive "key.pending"
            $keyPath = Join-Path $TestDrive "key2.dat"
            Set-Content -LiteralPath $pending -Value "pending key 456789" -Encoding UTF8
            Mock Write-Log {} -ModuleName Crypto
            Import-WpePendingKey -PendingPath $pending -KeyPath $keyPath | Should -Be $true
            Test-Path $pending | Should -Be $false
            Get-WpeKey -Path $keyPath | Should -Be "pending key 456789"
        }
    }
}
