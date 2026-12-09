# Runs the real daily_run.ps1 in a separate Windows PowerShell process, inside a fake
# user profile, with a stand-in uninstall.ps1 and no network.

Describe 'daily_run.ps1 on the target date' {
    BeforeEach {
        $originalAppData = $env:APPDATA
        $originalLocalAppData = $env:LOCALAPPDATA
        # $TestDrive is shared by the tests of a Describe block, so each gets its own folder.
        $profileDir = Join-Path $TestDrive ([guid]::NewGuid())
        $env:APPDATA = Join-Path $profileDir 'Roaming'
        $env:LOCALAPPDATA = Join-Path $profileDir 'Local'
        $appDir = Join-Path $env:APPDATA '.wallpaper_countdown'
        $evidence = Join-Path $env:LOCALAPPDATA 'uninstalled.txt'

        New-Item -ItemType Directory -Path "$appDir\Src" -Force | Out-Null
        Copy-Item "$PSScriptRoot\..\Src\daily_run.ps1", "$PSScriptRoot\..\Src\Modules" -Destination "$appDir\Src" -Recurse
        'function Get-RawUrl { }; function Get-RemoteBytes { throw "offline" }' |
            Set-Content "$appDir\Src\Modules\Remote.psm1"
        # Records that it ran after daily_run.ps1 had exited, then deletes the app.
        @"
param([int]`$WaitForProcess)
Wait-Process -Id `$WaitForProcess -ErrorAction SilentlyContinue
Remove-Item -LiteralPath '$appDir' -Recurse -Force
Set-Content -LiteralPath '$evidence' -Value 'done'
"@ | Set-Content "$appDir\Src\uninstall.ps1"

        function Invoke-DailyRun([string]$TargetDate) {
            @{
                system    = @{ taskName = 'Test' }
                github    = @{ username = 'user'; repository = 'repo'; branch = 'main'; imagePath = 'backgrounds/missing.jpg' }
                wallpaper = @{ targetDate = $TargetDate; text = '{days}'; time = '00:30'; targets = @{ desktop = $false; lockScreen = $false } }
            } | ConvertTo-Json -Depth 3 | Set-Content "$appDir\Src\config.json"
            Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$appDir\Src\daily_run.ps1`"" -Wait -PassThru
        }
    }

    AfterEach {
        $env:APPDATA = $originalAppData
        $env:LOCALAPPDATA = $originalLocalAppData
    }

    It 'uninstalls the app once the countdown is over' {
        (Invoke-DailyRun '2000-01-01').ExitCode | Should -Be 0

        $deadline = (Get-Date).AddSeconds(30)
        while (-not (Test-Path $evidence) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
        Test-Path $evidence | Should -BeTrue
        Test-Path $appDir | Should -BeFalse
    }

    It 'keeps the app before the target date' {
        Invoke-DailyRun '2999-01-01' | Out-Null

        Start-Sleep -Seconds 3
        Test-Path $evidence | Should -BeFalse
        Test-Path $appDir | Should -BeTrue
    }
}
