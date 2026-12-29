# Runs uninstall.ps1 for an app in a fake user profile, with the desktop's picture, the
# wallpaper calls and the app's entry in Settings replaced. Tests/EndToEnd.ps1 removes a real one.

Describe 'uninstall.ps1' {
    BeforeEach {
        $originalEnvironment = @{ APPDATA = $env:APPDATA; TEMP = $env:TEMP }
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $env:APPDATA = Join-Path $root 'Roaming'
        $env:TEMP = Join-Path $root 'Temp'
        $modules = Join-Path $env:APPDATA '.wallpaper_countdown\Src\Modules'
        New-Item -ItemType Directory -Force -Path $modules, $env:TEMP | Out-Null
        Copy-Item "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Destination $modules
        Import-Module "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Force
        Mock Get-ItemProperty { [pscustomobject]@{ Wallpaper = $Picture } }
        Mock Set-ItemProperty { }
        Mock Set-DesktopWallpaper { }
        Mock Get-ScheduledTask { }
        Mock Test-Path { $true } -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
        Mock Remove-Item { } -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
    }

    AfterEach {
        $env:APPDATA = $originalEnvironment.APPDATA
        $env:TEMP = $originalEnvironment.TEMP
        # The one that uninstall.ps1 loaded from the app.
        Get-Module Wallpaper | Where-Object Path -Like "$root*" | Remove-Module
    }

    It 'clears the desktop when it shows the picture <Case>' -TestCases @(
        @{ Case = 'of the countdown version'; Picture = 'C:\Users\Me\AppData\Local\Temp\wallpaper_countdown_images\desktop-20270101003000.png' }
        @{ Case = 'of the rotation version, with a short TEMP path'; Picture = 'C:\Users\LONGNA~1\AppData\Local\Temp\wallpaper_rotation_images\desktop-20270101003000.png' }
        @{ Case = 'that an earlier countdown version kept in the app folder'; Picture = 'C:\Users\Me\AppData\Roaming\.wallpaper_countdown\cache\desktop-20261215003000.png' }
        @{ Case = 'that the first countdown versions kept in the app folder'; Picture = 'C:\Users\Me\AppData\Roaming\.wallpaper_countdown\cache\backgrounds/1.jpg' }
        @{ Case = 'that an earlier rotation version kept in the app folder'; Picture = 'C:\Users\Me\AppData\Roaming\.wallpaper_rotation\cache\desktop-20261219003000.png' }
    ) {
        & "$PSScriptRoot/../Src/uninstall.ps1" -Silent
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Set-DesktopWallpaper -Times 1 -Exactly -ParameterFilter { $Path -eq '' }
    }

    It 'keeps the desktop when it shows <Case>' -TestCases @(
        @{ Case = 'a picture of the user'; Picture = 'C:\Users\Me\Pictures\wallpaper.png' }
        @{ Case = 'a picture of a Windows theme'; Picture = 'C:\Users\Me\AppData\Roaming\Microsoft\Windows\Themes\TranscodedWallpaper' }
        @{ Case = 'a solid color'; Picture = '' }
        @{ Case = 'no recorded picture'; Picture = $null }
    ) {
        & "$PSScriptRoot/../Src/uninstall.ps1" -Silent
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Set-DesktopWallpaper -Times 0
        Should -Invoke Set-ItemProperty -Times 0
    }

    It 'removes the entry in Settings with the app folder' {
        $Picture = ''
        & "$PSScriptRoot/../Src/uninstall.ps1" -Silent
        Test-Path (Join-Path $env:APPDATA '.wallpaper_countdown') | Should -BeFalse
        Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like 'HKCU:*\Uninstall\.wallpaper_countdown' }
    }

    It 'keeps the entry in Settings when the task, and so the app folder, remains' {
        $Picture = ''
        $arguments = "`"$(Join-Path $env:APPDATA '.wallpaper_countdown')\Src\run_hidden.vbs`""
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = [pscustomobject]@{ Arguments = $arguments } } }
        Mock Unregister-ScheduledTask { throw 'Access is denied.' }
        & "$PSScriptRoot/../Src/uninstall.ps1" -Silent
        $LASTEXITCODE | Should -Be 1
        Test-Path (Join-Path $env:APPDATA '.wallpaper_countdown') | Should -BeTrue
        Should -Invoke Remove-Item -Times 0 -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
    }
}
