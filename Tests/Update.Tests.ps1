BeforeAll {
    foreach ($module in 'Remote', 'Update') { Import-Module "$PSScriptRoot/../Src/Modules/$module.psm1" -Force }
    Import-Module "$PSScriptRoot/SignedRelease.psm1" -Force
    $key = New-SigningKey
    $config = '{ "github": { "username": "user", "repository": "repo", "branch": "main" } }' | ConvertFrom-Json

    function New-Src([string]$Folder, [int]$Version) {
        # A small program, in the Src folder of this folder.
        New-Item -ItemType Directory -Force -Path "$Folder/Src/Modules" | Out-Null
        foreach ($name in 'daily_run.ps1', 'run_hidden.vbs', 'uninstall.ps1', 'Modules/A.psm1') { Set-Content "$Folder/Src/$name" "$name of version $Version" }
        Set-Content "$Folder/Src/version.txt" $Version
        Set-Content "$Folder/Src/config.json" "config of version $Version"
    }
}

Describe 'Read-Release' {
    It 'returns the content that was signed' {
        (Read-Release (New-SignedText '{ "version": 7, "notes": "חדש" }' $key.Private) $key.Public).notes | Should -Be 'חדש'
    }

    It 'refuses <Case>' -TestCases @(
        @{ Case = 'another key'; Make = { New-SignedText '{ "version": 7 }' (New-SigningKey).Private } }
        @{ Case = 'content that changed after it was signed'; Make = {
                $package = [Text.Encoding]::UTF8.GetString((New-SignedText '{ "version": 7 }' $key.Private)) | ConvertFrom-Json
                $package.content = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{ "version": 8 }'))
                [Text.Encoding]::UTF8.GetBytes(($package | ConvertTo-Json))
            } }
        @{ Case = 'an empty signature'; Make = { [Text.Encoding]::UTF8.GetBytes('{ "content": "e30=", "signature": "" }') } }
    ) {
        $bytes = [byte[]](& $Make)
        { Read-Release $bytes $key.Public } | Should -Throw '*not signed with the key*'
    }
}

Describe 'Assert-Release' {
    BeforeEach {
        $release = [pscustomobject]@{
            repository = 'user/repo'; branch = 'main'; version = 2; commit = 'a' * 40; settingsVersion = 0
            files = @([pscustomobject]@{ path = 'Src/Modules/A.psm1'; sha256 = 'b' * 64 })
        }
    }

    It 'accepts a release for this repository and branch' {
        { Assert-Release $release $config } | Should -Not -Throw
    }

    It 'refuses <Name> "<Value>"' -TestCases @(
        @{ Name = 'repository'; Value = 'other/repo' }
        @{ Name = 'branch'; Value = 'Main' }
        @{ Name = 'version'; Value = 0 }
        @{ Name = 'version'; Value = 'x' }
        @{ Name = 'commit'; Value = 'main' }
        @{ Name = 'settingsVersion'; Value = $null }
    ) {
        $release.$Name = $Value
        { Assert-Release $release $config } | Should -Throw
    }

    It 'refuses the file "<Path>"' -TestCases @(
        @{ Path = 'Src/../evil.ps1' }, @{ Path = 'Src/a/../../evil.ps1' }, @{ Path = 'Src\evil.ps1' }, @{ Path = 'Src/a\..\evil.ps1' }
        @{ Path = 'C:/evil.ps1' }, @{ Path = 'Src/a.ps1:x' }, @{ Path = 'Src/a.' }, @{ Path = 'README.md' }, @{ Path = "Src/a`n" }, @{ Path = 'Src/' }
    ) {
        $release.files[0].path = $Path
        { Assert-Release $release $config } | Should -Throw '*file that is not valid*'
    }

    It 'refuses a file without a hash' {
        $release.files[0].sha256 = $null
        { Assert-Release $release $config } | Should -Throw '*file that is not valid*'
    }
}

Describe 'Save-Release and Install-Release' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $remote = Join-Path $root 'remote'
        $app = Join-Path $root '.wallpaper_rotation'
        New-Src $remote 2
        New-Src $app 1
        Set-Content "$app/Src/Modules/Removed.psm1" 'not in version 2'
        Set-Content "$app/settings.json" 'the choices'
        $staging = "$app/Src.new"
        Mock Invoke-WebRequest -ModuleName Remote {
            $path = ([uri]"$Uri").AbsolutePath -replace "^/user/repo/$('a' * 40)/"
            [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([IO.File]::ReadAllBytes((Join-Path $remote $path))) }
        }
        Mock Set-ItemProperty { } -ModuleName Update
        $release = Read-Release (New-SignedRelease $remote 2 $key.Private) $key.Public
    }

    It 'replaces the program, and keeps config.json and the settings' {
        Save-Release $config $release $staging
        Install-Release "$app/Src/.." $staging

        Get-ProgramVersion "$app/Src" | Should -Be 2
        Get-Content "$app/Src/Modules/A.psm1" | Should -Be 'Modules/A.psm1 of version 2'
        Get-Content "$app/Src/config.json" | Should -Be 'config of version 1'
        Get-Content "$app/settings.json" | Should -Be 'the choices'
        Test-Path "$app/Src/Modules/Removed.psm1" | Should -BeFalse
        Get-ChildItem $app -Directory -Force | ForEach-Object Name | Should -Be 'Src'
        Should -Invoke Set-ItemProperty -ModuleName Update -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like '*\Uninstall\.wallpaper_rotation' -and $Name -eq 'DisplayVersion' -and $Value -eq '2' }
    }

    It 'refuses <Case>' -TestCases @(
        @{ Case = 'a file that changed after it was signed'; Message = '*A.psm1 is not the file that was signed*'; Change = { Set-Content "$remote/Src/Modules/A.psm1" 'evil' } }
        @{ Case = 'a release without one of the scripts that are run'; Message = '*has no uninstall.ps1*'; Change = { $release.files = @($release.files | Where-Object path -NE 'Src/uninstall.ps1') } }
        @{ Case = 'a release that holds another version'; Message = '*another version*'; Change = { $release.version = 3 } }
    ) {
        . $Change
        { Save-Release $config $release $staging } | Should -Throw $Message
        Get-ProgramVersion "$app/Src" | Should -Be 1
    }

    It 'returns the old program when the new one cannot take its place' {
        Save-Release $config $release $staging
        # Gone once its version was read, as when another program moves it.
        Mock Get-Content { Remove-Item -LiteralPath $staging -Recurse -Force; '2' } -ModuleName Update
        { Install-Release $app $staging } | Should -Throw

        [IO.File]::ReadAllText("$app/Src/version.txt").Trim() | Should -Be '1'
        Test-Path "$app/Src.old" | Should -BeFalse
    }
}
