# Runs new_signing_key.ps1 and publish_update.ps1 in a small git repository.

BeforeAll {
    foreach ($module in 'Crypto', 'Update') { Import-Module "$PSScriptRoot/../Src/Modules/$module.psm1" -Force }
    $scripts = "$PSScriptRoot/../scripts"
    $passphrase = 'correct horse battery staple'

    function Invoke-TestGit {
        $output = & git -C $root @args
        if ($LASTEXITCODE) { throw "git $args failed." }
        $output
    }

    function New-TestCommit([string]$Message) {
        Invoke-TestGit add -A | Out-Null
        Invoke-TestGit commit --quiet -m $Message | Out-Null
    }

    function Set-Answers([string[]]$Answers) {
        # What is typed, in order.
        $typed = [Collections.Generic.Queue[string]]::new($Answers)
        Mock Read-Host {
            $answer = $typed.Dequeue()
            if ($AsSecureString) { ConvertTo-SecureString $answer -AsPlainText -Force } else { $answer }
        }.GetNewClosure()
    }

    function Invoke-NewKey { & "$scripts/new_signing_key.ps1" -KeyPath $keyPath -Root $root 6>$null }
    function Invoke-Publish([switch]$NewSettings) { & "$scripts/publish_update.ps1" -Notes 'חדש' -NewSettings:$NewSettings -KeyPath $keyPath -Root $root 6>$null | Out-Null }
    function Read-Published { Read-Release ([IO.File]::ReadAllBytes("$root/release/update.json")) (Get-Content "$root/Src/update-key.xml" -Raw) }
}

Describe 'signing updates' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $keyPath = Join-Path $TestDrive "$([guid]::NewGuid())/private-key.enc"
        New-Item -ItemType Directory -Path "$root/Src/Modules", "$root/release" | Out-Null
        & git init --quiet $root
        Invoke-TestGit symbolic-ref HEAD refs/heads/main
        foreach ($setting in 'user.name=Test', 'user.email=test@example.com', 'commit.gpgsign=false', 'core.autocrlf=false') {
            $name, $value = $setting -split '='
            Invoke-TestGit config $name $value
        }
        [IO.File]::WriteAllText("$root/Src/config.json", '{ "github": { "username": "user", "repository": "repo", "branch": "main" } }')
        [IO.File]::WriteAllText("$root/Src/version.txt", "1`n")
        [IO.File]::WriteAllText("$root/Src/Modules/A.psm1", "one`ntwo`n")
    }

    It 'works on this repository by default, and changes nothing in it without the answers' {
        Set-Answers 'short', 'short', 'no'
        { & "$scripts/new_signing_key.ps1" 6>$null } | Should -Throw
        { & "$scripts/publish_update.ps1" -Notes 'x' 6>$null | Out-Null } | Should -Throw
    }

    Context 'new_signing_key.ps1' {
        It 'keeps the private key encrypted outside the repository, and only the public one in it' {
            Set-Answers $passphrase, $passphrase
            Invoke-NewKey

            $private = [Text.Encoding]::UTF8.GetString((Unprotect-WpeBytes ([IO.File]::ReadAllBytes($keyPath)) $passphrase))
            $private | Should -Match '<D>'
            $public = Get-Content "$root/Src/update-key.xml" -Raw
            $public | Should -Match '^<RSAKeyValue><Modulus>'
            $public | Should -Not -Match '<(D|P|Q)>'
            [IO.File]::ReadAllText($keyPath) | Should -Not -Match 'RSAKeyValue'
        }

        It 'makes no key when <Case>' -TestCases @(
            @{ Case = 'the passphrase is short'; Answers = 'short', 'short'; Message = '*too short*' }
            @{ Case = 'the passphrases differ'; Answers = 'correct horse battery', 'correct horse batter'; Message = '*different*' }
        ) {
            Set-Answers $Answers
            { Invoke-NewKey } | Should -Throw $Message
            Test-Path $keyPath | Should -BeFalse
            Test-Path "$root/Src/update-key.xml" | Should -BeFalse
        }

        It 'does not replace a private key' {
            Set-Answers $passphrase, $passphrase
            Invoke-NewKey
            { Invoke-NewKey } | Should -Throw '*already is a private key*'
        }
    }

    Context 'publish_update.ps1' {
        BeforeEach {
            Set-Answers $passphrase, $passphrase
            Invoke-NewKey
            New-TestCommit 'First'
        }

        It 'signs the committed files as the next version' {
            # Files of the folder can have other line endings than the commit has.
            Invoke-TestGit config core.autocrlf true
            Remove-Item "$root/Src/Modules/A.psm1"
            Invoke-TestGit checkout --quiet '--' Src/Modules/A.psm1
            [IO.File]::ReadAllText("$root/Src/Modules/A.psm1") | Should -Be "one`r`ntwo`r`n"
            Set-Answers 'yes', $passphrase
            Invoke-Publish

            $release = Read-Published
            $release.repository | Should -Be 'user/repo'
            $release.branch | Should -Be 'main'
            $release.version | Should -Be 2
            $release.notes | Should -Be 'חדש'
            $release.settingsVersion | Should -Be 0
            $release.commit | Should -Be (Invoke-TestGit rev-parse 'HEAD~1')
            Invoke-TestGit show "$($release.commit):Src/version.txt" | Should -Be '2'
            $release.files.path | Should -Be 'Src/Modules/A.psm1', 'Src/update-key.xml', 'Src/version.txt'
            $release.files[0].sha256 | Should -Be (Get-Sha256 ([Text.Encoding]::UTF8.GetBytes("one`ntwo`n")))
            Invoke-TestGit status --porcelain | Should -BeNullOrEmpty
        }

        It 'says which version last had new settings' {
            Set-Answers 'yes', $passphrase
            Invoke-Publish -NewSettings
            (Read-Published).settingsVersion | Should -Be 2
            Set-Answers 'yes', $passphrase
            Invoke-Publish
            (Read-Published).version | Should -Be 3
            (Read-Published).settingsVersion | Should -Be 2 -Because 'a computer can skip version 2'
        }

        It 'shows what changed since the last signed version' {
            Set-Answers 'yes', $passphrase
            Invoke-Publish
            [IO.File]::WriteAllText("$root/Src/Modules/A.psm1", "three`n")
            New-TestCommit 'A change to review'
            $shown = [Collections.Generic.List[string]]::new()
            Mock Out-Host { $shown.Add("$InputObject") }
            Set-Answers 'yes', $passphrase
            Invoke-Publish

            $shown -join "`n" | Should -Match 'A change to review'
            $shown -join "`n" | Should -Match 'A\.psm1'
            (Read-Published).version | Should -Be 3
        }

        It 'signs nothing when <Case>' -TestCases @(
            @{ Case = 'something is not committed'; Message = '*not committed*'; Prepare = { Set-Content "$root/new.txt" '' } }
            @{ Case = 'it is another branch'; Message = '*This is the branch other*'; Prepare = { Invoke-TestGit checkout --quiet -b other } }
            @{ Case = 'the changes are not approved'; Message = '*Nothing was signed*'; Prepare = { Set-Answers 'no' } }
            @{ Case = 'the passphrase is wrong'; Message = '*Wrong key*'; Prepare = { Set-Answers 'yes', 'a wrong passphrase' } }
            @{ Case = 'the private key is another one'; Message = '*does not belong*'; Prepare = {
                    $public = Get-Content "$root/Src/update-key.xml" -Raw
                    Remove-Item $keyPath
                    Set-Answers $passphrase, $passphrase
                    Invoke-NewKey
                    [IO.File]::WriteAllText("$root/Src/update-key.xml", $public)
                    Set-Answers 'yes', $passphrase
                } }
            @{ Case = 'there is no public key'; Message = '*could not read Src/update-key.xml*'; Prepare = { Remove-Item "$root/Src/update-key.xml"; New-TestCommit 'No key' } }
            @{ Case = 'git fails'; Message = '*git status*failed*'; Prepare = { Remove-Item "$root/.git" -Recurse -Force } }
        ) {
            . $Prepare
            { Invoke-Publish } | Should -Throw $Message
            Test-Path "$root/release/update.json" | Should -BeFalse
            [IO.File]::ReadAllText("$root/Src/version.txt") | Should -Be "1`n"
        }
    }
}
