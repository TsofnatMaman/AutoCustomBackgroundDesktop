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
        Copy-Item "$PSScriptRoot/../Src/Modules/Wallpaper.psm1", "$PSScriptRoot/../Src/Modules/Remote.psm1" -Destination "$app\Src\Modules"
        Set-Content "$app\Src\config.json" '{ "github": { "branch": "main" } }'
        $app
    }

    function New-AppTask([string]$Folder = '.wallpaper_rotation') {
        # As install.ps1 makes it, but not registered.
        New-ScheduledTask -Action (New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$env:APPDATA\$Folder\Src\run_hidden.vbs`"")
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
        Import-Module "$PSScriptRoot/../Src/Modules/Wallpaper.psm1", "$PSScriptRoot/../Src/Modules/Remote.psm1" -Force
        Mock Send-Registration { }
        Mock Set-ItemProperty { }
        Mock Set-DesktopWallpaper { }
        Mock Set-LockScreenImage { }
        Mock Get-ItemProperty { [pscustomobject]@{ Wallpaper = 'C:\Users\Me\AppData\Local\Temp\wallpaper_rotation_images\desktop-20270101003000.png' } }
        $tasks = [Collections.ArrayList]@(New-AppTask)
        Mock Get-ScheduledTask { $tasks }
        Mock Unregister-ScheduledTask { $tasks.Clear() }
        # The app's entry in Settings.
        Mock Test-Path { $true } -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
        Mock Remove-Item { } -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
    }

    AfterEach {
        $env:APPDATA = $originalEnvironment.APPDATA
        $env:TEMP = $originalEnvironment.TEMP
        # The ones that uninstall.ps1 loaded from the app.
        Get-Module Wallpaper, Remote | Where-Object Path -Like "$root*" | Remove-Module
    }

    It 'removes the app, its task and its pictures' {
        $app = New-App

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Test-Path "$env:TEMP\wallpaper_rotation_images" | Should -BeFalse
        Should -Invoke Set-DesktopWallpaper -Times 1 -Exactly -ParameterFilter { $Path -eq '' }
        Should -Invoke Get-ScheduledTask -ParameterFilter { "$TaskName" -like '[*]-S-1-*' }
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
        Should -Invoke Set-LockScreenImage -Times 0
        Should -Invoke Send-Registration -Times 0
        Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like 'HKCU:*\Uninstall\.wallpaper_rotation' }
        Get-UninstallLog | Should -Match 'Uninstalled\.'
    }

    It 'restores the lock screen if the app changed it' {
        Set-Content "$(New-App)\cache\lockscreen-applied.flag" ''

        Invoke-Uninstall -Silent | Should -Be 0
        Should -Invoke Set-LockScreenImage -Times 1 -Exactly -ParameterFilter { $Path -like '*.jpg' }
    }

    It 'registers the removal of an installation that was registered, without an address' {
        $app = New-App
        Set-Content "$app\cache\registered.flag" ''

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Should -Invoke Send-Registration -Times 1 -Exactly -ParameterFilter {
            $Config.github.branch -eq 'main' -and $Answers.action -eq 'הסרה' -and $Answers.Count -eq 1
        }
    }

    It 'removes the app also when the removal cannot be registered' {
        $app = New-App
        Set-Content "$app\cache\registered.flag" ''
        Mock Send-Registration { throw 'no network' }

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Get-UninstallLog | Should -Match 'not registered: no network'
    }

    It 'removes the countdown version too' {
        $app = New-App '.wallpaper_countdown'
        $tasks = [Collections.ArrayList]@(New-AppTask '.wallpaper_countdown')

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
        Should -Invoke Remove-Item -Times 1 -Exactly -ParameterFilter { "$LiteralPath" -like 'HKCU:*\Uninstall\.wallpaper_countdown' }
    }

    It 'clears the desktop when it shows the picture <Case>' -TestCases @(
        @{ Case = 'of this version, with a short TEMP path'; Picture = 'C:\Users\LONGNA~1\AppData\Local\Temp\wallpaper_rotation_images\desktop-20270101003000.png' }
        @{ Case = 'of the countdown version'; Picture = 'C:\Users\Me\AppData\Local\Temp\wallpaper_countdown_images\desktop-20270101003000.png' }
        @{ Case = 'that an earlier version kept in the app folder'; Picture = 'C:\Users\Me\AppData\Roaming\.wallpaper_rotation\cache\desktop-20261219003000.png' }
    ) {
        New-App | Out-Null
        Mock Get-ItemProperty { [pscustomobject]@{ Wallpaper = $Picture } }

        Invoke-Uninstall -Silent | Should -Be 0
        Should -Invoke Set-DesktopWallpaper -Times 1 -Exactly -ParameterFilter { $Path -eq '' }
    }

    It 'keeps the desktop when it shows <Case>' -TestCases @(
        @{ Case = 'a picture of the user'; Picture = 'C:\Users\Me\Pictures\wallpaper.png' }
        @{ Case = 'a solid color'; Picture = '' }
        @{ Case = 'no recorded picture'; Picture = $null }
    ) {
        New-App | Out-Null
        Mock Get-ItemProperty { [pscustomobject]@{ Wallpaper = $Picture } }

        Invoke-Uninstall -Silent | Should -Be 0
        Should -Invoke Set-DesktopWallpaper -Times 0
        Should -Invoke Set-ItemProperty -Times 0
    }

    It 'leaves a task that runs something else' {
        $app = New-App
        $tasks = [Collections.ArrayList]@(New-AppTask '.wallpaper_countdown')

        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
        Should -Invoke Unregister-ScheduledTask -Times 0
    }

    It 'keeps the files while the task remains, so that uninstalling again works' {
        $app = New-App
        Mock Unregister-ScheduledTask { throw 'access is denied' }

        Invoke-Uninstall -Silent | Should -Be 1
        Test-Path $app | Should -BeTrue
        Should -Invoke Remove-Item -Times 0 -ParameterFilter { "$LiteralPath" -like 'HKCU:*' }
        Get-UninstallLog | Should -Match 'access is denied'
        Get-UninstallLog | Should -Match 'Could not uninstall completely\.'

        Mock Unregister-ScheduledTask { $tasks.Clear() }
        Invoke-Uninstall -Silent | Should -Be 0
        Test-Path $app | Should -BeFalse
    }

    It 'removes the rest when a step fails' {
        $app = New-App
        Mock Set-DesktopWallpaper { throw 'rejected' }

        Invoke-Uninstall -Silent | Should -Be 1
        Test-Path $app | Should -BeFalse
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
        Get-UninstallLog | Should -Match 'rejected'
    }

    Context 'as uninstall.exe' {
        BeforeEach {
            Mock Get-Process { [pscustomobject]@{ ProcessName = 'uninstall' } }
            Mock Start-Process { [pscustomobject]@{ ExitCode = 7 } }
            $app = New-App
            foreach ($name in 'uninstall.ps1', 'SetupWindow.ps1') { Set-Content "$app\Src\$name" 'exit 0' }
        }

        It 'runs the uninstaller of the installed version, silently: <Silent>' -TestCases @(@{ Silent = $true }, @{ Silent = $false }) {
            $ending = if ($Silent) { 'uninstall.ps1" -Silent' } else { 'uninstall.ps1"' }
            Invoke-Uninstall -Silent:$Silent | Should -Be 7
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { "$ArgumentList".EndsWith("-File `"$app\Src\$ending") }
            Test-Path $app | Should -BeTrue -Because 'the other uninstaller removes it'
        }

        It 'removes the app itself when the installed <File> is <Case>' -TestCases @(
            @{ File = 'uninstall.ps1'; Case = 'missing'; Prepare = { Remove-Item "$app\Src\uninstall.ps1" } }
            @{ File = 'uninstall.ps1'; Case = 'damaged'; Prepare = { Set-Content "$app\Src\uninstall.ps1" 'if (' } }
            @{ File = 'SetupWindow.ps1'; Case = 'missing'; Prepare = { Remove-Item "$app\Src\SetupWindow.ps1" } }
        ) {
            . $Prepare
            Invoke-Uninstall -Silent | Should -Be 0
            Should -Invoke Start-Process -Times 0
            Test-Path $app | Should -BeFalse
        }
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

    It 'tells that the removal is sent, only for an installation that was registered: <Registered>' -TestCases @(
        @{ Registered = $true }
        @{ Registered = $false }
    ) {
        $app = New-App
        if ($Registered) { Set-Content "$app\cache\registered.flag" '' }
        $told = {
            param($form)
            if (-not (Find-Control $form 'הסרה')) { return }   # the page is not ready yet
            $true
        }
        Invoke-WithWindow { Invoke-Uninstall } $told, 'הסרה', 'סגירה' | Should -Be 0
        Should -Invoke Send-Registration -Times ([int]$Registered) -Exactly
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
