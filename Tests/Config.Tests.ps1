BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Config.psm1" -Force

    function New-TestConfig {
        '{
            "system": { "taskName": "Task" },
            "github": { "username": "user", "repository": "repo", "branch": "feat/x", "imageDir": "backgrounds" },
            "wallpaper": { "time": "00:30" }
        }' | ConvertFrom-Json
    }
}

Describe 'Get-SafeImageDir' {
    It 'normalizes <Value>' -TestCases @(
        @{ Value = 'backgrounds'; Expected = 'backgrounds' }
        @{ Value = 'backgrounds\'; Expected = 'backgrounds' }
        @{ Value = '/images/event 1'; Expected = 'images/event 1' }
        @{ Value = 'רקעים'; Expected = 'רקעים' }
    ) {
        Get-SafeImageDir $Value | Should -Be $Expected
    }

    It 'rejects <Value>' -TestCases @(
        @{ Value = '../x' }
        @{ Value = 'a/../../x' }
        @{ Value = 'C:\Users\me' }
        @{ Value = 'a/b?x=1' }
        @{ Value = 'a/b%2e' }
        @{ Value = 'a//b' }
        @{ Value = 'a./b' }
        @{ Value = 'a /b' }
        @{ Value = '' }
        @{ Value = '/' }
    ) {
        Get-SafeImageDir $Value | Should -BeNullOrEmpty
    }
}

Describe 'Test-ImageName' {
    It 'accepts <Name>' -TestCases @(
        @{ Name = '1.jpg' }
        @{ Name = '12.PNG' }
        @{ Name = 'photo.jpeg' }
        @{ Name = 'חוף הים 3.bmp' }
        @{ Name = 'a-b_c.d.png' }
        @{ Name = '3.bmp.enc' }
        @{ Name = 'summer/1.jpg' }
        @{ Name = 'חוף/a b/x.png.enc' }
    ) {
        Test-ImageName $Name | Should -BeTrue
    }

    It 'rejects <Name>' -TestCases @(
        @{ Name = 'readme.md' }
        @{ Name = '1.gif' }
        @{ Name = '1.enc' }
        @{ Name = '1.jpg.enc.enc' }
        @{ Name = '1.ps1' }
        @{ Name = '1.jpg.txt' }
        @{ Name = '.jpg' }
        @{ Name = '.hidden.jpg' }
        @{ Name = ' 1.jpg' }
        @{ Name = 'a#b.jpg' }
        @{ Name = 'a%2e.jpg' }
        @{ Name = 'a?b.jpg' }
        @{ Name = '..\b.jpg' }
        @{ Name = '../x.jpg' }
        @{ Name = 'a/../x.jpg' }
        @{ Name = 'a//x.jpg' }
        @{ Name = '/x.jpg' }
        @{ Name = 'a./x.jpg' }
        @{ Name = ' a/x.jpg' }
        @{ Name = 'a/readme.md' }
        @{ Name = 'a/' }
        @{ Name = '' }
    ) {
        Test-ImageName $Name | Should -BeFalse
    }
}

Describe 'Select-DailyImage' {
    It 'shows one image a day, in natural order of the names, and goes round' {
        $names = 'b.png', '10.jpg', '2.png', 'A.jpg', '1.jpg'
        $first = [datetime]'2026-04-10'
        $shown = 0..9 | ForEach-Object { Select-DailyImage $names $first.AddDays($_) }
        $shown[5..9] | Should -Be $shown[0..4]
        # Numbers as numbers (1, 2, 10), then the names regardless of case (A, b).
        $start = [array]::IndexOf($shown, '1.jpg')
        $shown[$start..($start + 4)] | Should -Be '1.jpg', '2.png', '10.jpg', 'A.jpg', 'b.png'
    }

    It 'orders pictures of subfolders by their path' {
        $names = 'sub/10.jpg', 'sub/2.jpg', 'b.png', 'a.png'
        $shown = 0..7 | ForEach-Object { Select-DailyImage $names ([datetime]'2026-04-10').AddDays($_) }
        $start = [array]::IndexOf($shown, 'a.png')
        $shown[$start..($start + 3)] | Should -Be 'a.png', 'b.png', 'sub/2.jpg', 'sub/10.jpg'
    }

    It 'shows the same image all day' {
        Select-DailyImage '1.jpg', '2.jpg', '3.jpg' ([datetime]'2026-04-10T00:01:00') |
            Should -Be (Select-DailyImage '1.jpg', '2.jpg', '3.jpg' ([datetime]'2026-04-10T23:59:00'))
    }

    It 'does not depend on the order the files are listed in' {
        $day = [datetime]'2026-04-10'
        Select-DailyImage 'c.jpg', 'a.jpg', 'b.jpg' $day | Should -Be (Select-DailyImage 'a.jpg', 'b.jpg', 'c.jpg' $day)
    }

    It 'follows the files that exist after one is added or deleted' {
        $day = [datetime]'2026-04-10'
        Select-DailyImage '1.jpg' $day | Should -Be '1.jpg'
        $three = Select-DailyImage '1.jpg', '2.jpg', '3.jpg' $day
        $three | Should -Not -BeNullOrEmpty
        # Deleting the file that was due leaves another one, never nothing.
        $rest = '1.jpg', '2.jpg', '3.jpg' | Where-Object { $_ -ne $three }
        Select-DailyImage $rest $day | Should -BeIn $rest
    }

    It 'skips names that are not images' {
        Select-DailyImage 'readme.md', 'notes.txt', 'a.jpg.bak', '5.png' ([datetime]'2026-04-10') | Should -Be '5.png'
    }

    It 'puts a plain file before the ".enc" one of the same name' {
        Select-DailyImage '4.jpg.enc', '4.jpg' ([datetime]'2000-01-01') | Should -Be '4.jpg'
    }

    It 'counts the days from the start of a period when it is given' {
        $names = '1.jpg', '2.jpg', '3.jpg'
        $start = [datetime]'2026-09-01'
        0..5 | ForEach-Object { Select-DailyImage $names $start.AddDays($_) $start } |
            Should -Be '1.jpg', '2.jpg', '3.jpg', '1.jpg', '2.jpg', '3.jpg'
    }

    It 'returns nothing without images' {
        Select-DailyImage 'a.txt', 'b.md' ([datetime]'2026-04-10') | Should -BeNullOrEmpty
        Select-DailyImage @() ([datetime]'2026-04-10') | Should -BeNullOrEmpty
    }
}

Describe 'Test-Config' {
    It 'accepts a complete config' {
        Test-Config (New-TestConfig) (New-TestConfig) | Should -BeTrue
    }

    It 'accepts a config with a schedule, even one with a faulty rule (that rule is skipped later)' {
        $config = New-TestConfig
        $config | Add-Member schedule ([pscustomobject]@{ enabled = $true; rules = @([pscustomobject]@{ name = 'x' }) })
        Test-Config $config (New-TestConfig) | Should -BeTrue
    }

    It 'rejects a config where <Change>' -TestCases @(
        @{ Change = 'the user changed'; Edit = { param($c) $c.github.username = 'attacker' } }
        @{ Change = 'the repository changed'; Edit = { param($c) $c.github.repository = 'other' } }
        @{ Change = 'the branch changed'; Edit = { param($c) $c.github.branch = 'main' } }
        @{ Change = 'the task name changed'; Edit = { param($c) $c.system.taskName = 'Other' } }
        @{ Change = 'the image folder leaves the app folder'; Edit = { param($c) $c.github.imageDir = '..\..\x' } }
        @{ Change = 'the branch contains ..'; Edit = { param($c) $c.github.branch = 'a/../b' } }
        @{ Change = 'includeSubfolders is not true or false'; Edit = { param($c) $c.github | Add-Member includeSubfolders 'yes' } }
        @{ Change = 'the time is invalid'; Edit = { param($c) $c.wallpaper.time = 'noon' } }
        @{ Change = 'the schedule is not an object'; Edit = { param($c) $c | Add-Member schedule 'daily' } }
        @{ Change = 'the schedule has no list of rules'; Edit = { param($c) $c | Add-Member schedule ([pscustomobject]@{ enabled = $true }) } }
    ) {
        $config = New-TestConfig
        & $Edit $config
        Test-Config $config (New-TestConfig) | Should -BeFalse
    }
}
