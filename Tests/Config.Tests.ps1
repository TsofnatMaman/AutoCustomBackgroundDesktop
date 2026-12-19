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

Describe 'Get-ImageNumber' {
    It 'reads the number of <Name>' -TestCases @(
        @{ Name = '1.jpg'; Expected = 1 }
        @{ Name = '12.PNG'; Expected = 12 }
        @{ Name = '007.jpeg'; Expected = 7 }
        @{ Name = '3.bmp.enc'; Expected = 3 }
    ) {
        Get-ImageNumber $Name | Should -Be $Expected
    }

    It 'ignores <Name>' -TestCases @(
        @{ Name = 'photo.jpg' }
        @{ Name = '1a.jpg' }
        @{ Name = '1.gif' }
        @{ Name = '1.enc' }
        @{ Name = '1.jpg.enc.enc' }
        @{ Name = '1.ps1' }
        @{ Name = '-1.jpg' }
        @{ Name = '1.jpg.txt' }
        @{ Name = '1234567890.jpg' }
    ) {
        Get-ImageNumber $Name | Should -BeNullOrEmpty
    }
}

Describe 'Select-DailyImage' {
    It 'shows one image a day, in numeric order, and goes round' {
        $names = '10.jpg', '2.png', '1.jpg'
        $first = [datetime]'2026-04-10'
        $shown = 0..5 | ForEach-Object { Select-DailyImage $names $first.AddDays($_) }
        $shown[3..5] | Should -Be $shown[0..2]
        # Numeric, not alphabetic: 1, 2, 10.
        $start = [array]::IndexOf($shown, '1.jpg')
        $shown[$start..($start + 2)] | Should -Be '1.jpg', '2.png', '10.jpg'
    }

    It 'shows the same image all day' {
        Select-DailyImage '1.jpg', '2.jpg', '3.jpg' ([datetime]'2026-04-10T00:01:00') |
            Should -Be (Select-DailyImage '1.jpg', '2.jpg', '3.jpg' ([datetime]'2026-04-10T23:59:00'))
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

    It 'skips names that are not numbered images' {
        Select-DailyImage 'readme.md', 'photo.jpg', '5.png' ([datetime]'2026-04-10') | Should -Be '5.png'
    }

    It 'prefers the plain file when a number has both' {
        Select-DailyImage '4.jpg.enc', '4.jpg' ([datetime]'2000-01-01') | Should -Be '4.jpg'
    }

    It 'returns nothing without numbered images' {
        Select-DailyImage 'a.jpg', 'b.png' ([datetime]'2026-04-10') | Should -BeNullOrEmpty
        Select-DailyImage @() ([datetime]'2026-04-10') | Should -BeNullOrEmpty
    }
}

Describe 'Test-Config' {
    It 'accepts a complete config' {
        Test-Config (New-TestConfig) (New-TestConfig) | Should -BeTrue
    }

    It 'rejects a config where <Change>' -TestCases @(
        @{ Change = 'the user changed'; Edit = { param($c) $c.github.username = 'attacker' } }
        @{ Change = 'the repository changed'; Edit = { param($c) $c.github.repository = 'other' } }
        @{ Change = 'the branch changed'; Edit = { param($c) $c.github.branch = 'main' } }
        @{ Change = 'the task name changed'; Edit = { param($c) $c.system.taskName = 'Other' } }
        @{ Change = 'the image folder leaves the app folder'; Edit = { param($c) $c.github.imageDir = '..\..\x' } }
        @{ Change = 'the branch contains ..'; Edit = { param($c) $c.github.branch = 'a/../b' } }
        @{ Change = 'the time is invalid'; Edit = { param($c) $c.wallpaper.time = 'noon' } }
    ) {
        $config = New-TestConfig
        & $Edit $config
        Test-Config $config (New-TestConfig) | Should -BeFalse
    }
}
