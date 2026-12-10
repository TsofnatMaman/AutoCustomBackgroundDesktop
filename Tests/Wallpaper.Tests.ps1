BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Force
}

Describe 'Set-LockScreenImage' {
    It 'fails before calling Windows when the image is missing' {
        { Set-LockScreenImage (Join-Path $TestDrive 'missing.png') } | Should -Throw '*missing.png*'
    }
}
