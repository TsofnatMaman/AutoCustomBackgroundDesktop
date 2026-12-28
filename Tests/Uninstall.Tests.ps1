# Runs uninstall.ps1 for an app in a fake user profile. Tests/EndToEnd.ps1 removes a real one.

BeforeAll {
    Import-Module "$PSScriptRoot/WindowDriver.psm1"

    function Invoke-Uninstall([switch]$Silent) {
        & "$PSScriptRoot/../Src/uninstall.ps1" -Silent:$Silent | Out-Null
        $LASTEXITCODE
    }

    function New-App([string]$Folder = '.wallpaper_rotation') {
        $app = Join-Path $env:APPDATA $Folder
        New-Item -ItemType Directory -Force -Path "$app\Src\Modules", "$app\cache", "$env:TEMP\wallpaper_rotation_images" | Out-Null
        Copy-Item "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Destination "$app\Src\Modules"
        Set-Content "$app\Src\config.json" '{ "system": { "taskName": "Test" } }'
        $app
    }

    function Get-UninstallLog { Get-Content "$env:TEMP\wallpaper_rotation_uninstall.log" -Raw -Encoding UTF8 }
}

Describe 'uninstall.ps1' {
    BeforeEach {
        $originalEnvironment = @{ APPDATA = $env:APPDATA; TEMP = $env:TEMP }
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $env:APPDATA = Join-Path $root 'Roaming'
        $env:TEMP = Join-Path $root 'Temp'
        New-Item -ItemType Directory -Force -Path $env:APPDATA, $env:TEMP | Out-Null
        Import-Module "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Force
        Mock Set-ItemProperty { }
        Mock Set-DesktopWallpaper { }
        Mock Set-LockScreenImage { }
        Mock Unregister-ScheduledTask { }
    }

    AfterEach {
        $env:APPDATA = $originalEnvironment.APPDATA
        $env:TEMP = $originalEnvironment.TEMP
        # The one that uninstall.ps1 loaded from the app.
        Get-Module Wallpaper | Where-Object Path -Like "$root*" | Remove-Module
    }

    It 'removes the app, its task and its pictures' {
        $app = New-App

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Test-Path "$env:TEMP\wallpaper_rotation_images" | Should -BeFalse
        Should -Invoke Set-DesktopWallpaper -Times 1 -Exactly -ParameterFilter { $Path -eq '' }
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly -ParameterFilter { "$TaskName" -like 'Test-S-1-*' }
        Should -Invoke Set-LockScreenImage -Times 0
        Get-UninstallLog | Should -Match 'Uninstalled\.'
    }

    It 'restores the lock screen if the app changed it' {
        Set-Content "$(New-App)\cache\lockscreen-applied.flag" ''

        Invoke-Uninstall -Silent | Should -Be 0
        Should -Invoke Set-LockScreenImage -Times 1 -Exactly -ParameterFilter { $Path -like '*.jpg' }
    }

    It 'removes the countdown version too' {
        $app = New-App '.wallpaper_countdown'

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
    }

    It 'removes the rest when a step fails' {
        $app = New-App
        Mock Unregister-ScheduledTask { throw 'no such task' }

        Invoke-Uninstall -Silent | Should -Be 1
        Test-Path $app | Should -BeFalse
        Get-UninstallLog | Should -Match 'no such task'
        Get-UninstallLog | Should -Match 'Could not uninstall completely\.'
    }

    It 'does nothing when the app is not installed' {
        Invoke-Uninstall -Silent | Should -Be 0
        Get-UninstallLog | Should -Match 'Not installed'
        Should -Invoke Set-DesktopWallpaper -Times 0
    }

    It 'asks first, and shows that it is done' {
        $app = New-App
        Invoke-WithWindow { Invoke-Uninstall } 'הסרה', { param($form) [bool](Find-Control $form 'הוסר בהצלחה') }, 'סגירה' | Should -Be 0
        Test-Path $app | Should -BeFalse
    }

    It 'shows that a step failed' {
        New-App | Out-Null
        Mock Unregister-ScheduledTask { throw 'no such task' }
        Invoke-WithWindow { Invoke-Uninstall } 'הסרה', { param($form) [bool](Find-Control $form 'ההסרה לא הושלמה') }, 'סגירה' | Should -Be 1
    }

    It 'removes nothing when it is cancelled' {
        $app = New-App
        Invoke-WithWindow { Invoke-Uninstall } 'ביטול' | Should -Be 1
        Test-Path $app | Should -BeTrue
    }

    It 'shows that there is nothing to remove' {
        Invoke-WithWindow { Invoke-Uninstall } { param($form) [bool](Find-Control $form 'אין מה להסיר') }, 'סגירה' | Should -Be 0
    }
}
