# Runs the real daily_run.ps1 in a separate Windows PowerShell process, inside a fake user
# profile. The network, the wallpaper calls, the key window and uninstall.ps1 are replaced
# by stand-ins that read from and write to test folders.

BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1" -Force
    Add-Type -AssemblyName System.Drawing

    $red = '255,0,0'
    $green = '0,255,0'
    $blue = '0,0,255'
    $key = 'correct horse battery staple'

    function New-ImageBytes([string]$Rgb) {
        $r, $g, $b = $Rgb -split ','
        $bitmap = [Drawing.Bitmap]::new(1000, 600)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $stream = [IO.MemoryStream]::new()
        try {
            $graphics.Clear([Drawing.Color]::FromArgb($r, $g, $b))
            $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
            return , $stream.ToArray()
        }
        finally { $graphics.Dispose(); $bitmap.Dispose(); $stream.Dispose() }
    }

    function New-ConfigJson([string]$Username = 'user', [string]$ImagePath = 'backgrounds/1.png',
        [string]$TargetDate = '2999-01-01', [string]$Text = '{days}', [bool]$LockScreen = $false) {
        @{
            system    = @{ taskName = 'Test' }
            github    = @{ username = $Username; repository = 'repo'; branch = 'main'; imagePath = $ImagePath }
            wallpaper = @{ targetDate = $TargetDate; text = $Text; time = '00:30'; targets = @{ desktop = $true; lockScreen = $LockScreen } }
        } | ConvertTo-Json -Depth 3
    }

    function Set-File([string]$Path, $Content) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        if ($Content -is [byte[]]) { [IO.File]::WriteAllBytes($Path, $Content) }
        else { Set-Content -LiteralPath $Path -Value $Content -Encoding UTF8 }
    }

    function Invoke-DailyRun {
        (Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$appDir\Src\daily_run.ps1`"" -Wait -PassThru).ExitCode
    }

    function Get-WallpaperColor {
        # The corner keeps the base image's color; the text is drawn in the middle.
        $bitmap = [Drawing.Bitmap]::new("$env:TEMP\wallpaper_countdown_images\wallpaper.png")
        try { $pixel = $bitmap.GetPixel(0, 0); "$($pixel.R),$($pixel.G),$($pixel.B)" } finally { $bitmap.Dispose() }
    }

    function Get-PromptCount {
        $file = Join-Path $env:TEST_OUT 'prompts.txt'
        if (Test-Path $file) { @(Get-Content $file).Count } else { 0 }
    }
}

Describe 'daily_run.ps1' {
    BeforeEach {
        $originalEnvironment = @{ APPDATA = $env:APPDATA; LOCALAPPDATA = $env:LOCALAPPDATA; TEMP = $env:TEMP; TMP = $env:TMP }
        # $TestDrive is shared by the tests of a Describe block, so each gets its own folder.
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $env:APPDATA = Join-Path $root 'Roaming'
        $env:LOCALAPPDATA = Join-Path $root 'Local'
        $env:TEMP = $env:TMP = Join-Path $root 'Temp'
        New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
        $env:TEST_REMOTE = Join-Path $root 'remote'
        $env:TEST_OUT = Join-Path $root 'out'
        $env:TEST_TYPED_KEY = ''
        $appDir = Join-Path $env:APPDATA '.wallpaper_countdown'
        New-Item -ItemType Directory -Force -Path "$appDir\Src", $env:TEST_REMOTE, $env:TEST_OUT | Out-Null
        Copy-Item "$PSScriptRoot\..\Src\daily_run.ps1", "$PSScriptRoot\..\Src\Modules" -Destination "$appDir\Src" -Recurse

        Set-File "$appDir\Src\Modules\Remote.psm1" @'
function Get-RawUrl($Config, [string]$File) { $File }
function Get-RemoteBytes([string]$Url, [long]$MaxBytes) {
    $path = Join-Path $env:TEST_REMOTE $Url
    if (-not (Test-Path -LiteralPath $path)) { throw "404: $Url" }
    return , [IO.File]::ReadAllBytes($path)
}
'@
        Set-File "$appDir\Src\Modules\Wallpaper.psm1" @'
function Set-DesktopWallpaper([string]$Path) { Set-Content (Join-Path $env:TEST_OUT 'desktop.txt') $Path }
function Set-LockScreenImage([string]$Path) { Set-Content (Join-Path $env:TEST_OUT 'lockscreen.txt') $Path }
'@
        Set-File "$appDir\Src\Modules\KeyPrompt.psm1" @'
function Read-KeyFromUser([switch]$WrongKey) {
    Add-Content (Join-Path $env:TEST_OUT 'prompts.txt') 'asked'
    if ($env:TEST_TYPED_KEY) { return $env:TEST_TYPED_KEY }
    return $null
}
'@
        # Records that it ran after daily_run.ps1 exited, with its window code beside it,
        # then deletes the app.
        Set-File "$appDir\Src\SetupWindow.ps1" '# window code'
        Set-File "$appDir\Src\uninstall.ps1" @'
param([int]$WaitForProcess)
Wait-Process -Id $WaitForProcess -ErrorAction SilentlyContinue
if (-not (Test-Path "$PSScriptRoot\SetupWindow.ps1")) { exit 1 }
Remove-Item -LiteralPath (Join-Path $env:APPDATA '.wallpaper_countdown') -Recurse -Force
Set-Content -LiteralPath (Join-Path $env:TEST_OUT 'uninstalled.txt') -Value $PSScriptRoot
'@

        Set-File "$appDir\Src\config.json" (New-ConfigJson)
        Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson)
    }

    AfterEach {
        $env:APPDATA = $originalEnvironment.APPDATA
        $env:LOCALAPPDATA = $originalEnvironment.LOCALAPPDATA
        $env:TEMP = $originalEnvironment.TEMP
        $env:TMP = $originalEnvironment.TMP
    }

    Context 'config.json' {
        It 'replaces the local config with a valid one from the repository' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -Text 'new text {days}')
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-Content "$appDir\Src\config.json" -Raw | Should -Match 'new text'
        }

        It 'keeps the local config when the repository copy <Case>' -TestCases @(
            @{ Case = 'names another repository'; Remote = { New-ConfigJson -Username 'attacker' } }
            @{ Case = 'has an unsafe image path'; Remote = { New-ConfigJson -ImagePath '../../x.png' } }
            @{ Case = 'is not JSON'; Remote = { 'not json' } }
        ) {
            Set-File "$env:TEST_REMOTE\Src\config.json" (& $Remote)
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            $before = Get-Content "$appDir\Src\config.json" -Raw

            Invoke-DailyRun | Should -Be 0
            Get-Content "$appDir\Src\config.json" -Raw | Should -Be $before
        }

        It 'keeps the local config when the repository cannot be reached' {
            Remove-Item "$env:TEST_REMOTE\Src\config.json"
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $green)
            $before = Get-Content "$appDir\Src\config.json" -Raw

            Invoke-DailyRun | Should -Be 0
            Get-Content "$appDir\Src\config.json" -Raw | Should -Be $before
        }

        It 'changes nothing when the local image path leaves the app folder' {
            Set-File "$appDir\Src\config.json" (New-ConfigJson -ImagePath '../outside.png')
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }
    }

    Context 'the base image' {
        It 'uses the downloaded image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'uses the last downloaded image when the download fails' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Invoke-DailyRun | Should -Be 0
            Remove-Item "$env:TEST_REMOTE\backgrounds\1.png", "$env:TEMP\wallpaper_countdown_images\wallpaper.png"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'writes its log inside the app folder and nothing elsewhere in the profile' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log' | Should -HaveCount 1
            Get-ChildItem $env:APPDATA -Force | ForEach-Object Name | Should -Be '.wallpaper_countdown'
            # No picture in the app folder: they are in TEMP.
            Get-ChildItem $appDir -Recurse -File | Where-Object Extension -In '.png', '.jpg', '.enc' | Should -BeNullOrEmpty
            # Windows PowerShell keeps its own caches in %LOCALAPPDATA%\Microsoft.
            $files = Get-ChildItem $env:LOCALAPPDATA -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object FullName
            Write-Host ($files -join "`n")
            $files | Where-Object { $_ -notlike "$env:LOCALAPPDATA\Microsoft\*" } | Should -BeNullOrEmpty
        }

        It 'ignores a downloaded file that is not an image, and keeps the last image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Invoke-DailyRun | Should -Be 0
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" ([byte[]](1..100))

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'fails when the only download is not an image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" ([byte[]](1..100))

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }

        It 'fails without changing the wallpaper when there is no image at all' {
            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }
    }

    Context 'encrypted images' {
        BeforeEach {
            # The config names the file as it is in the repository.
            Set-File "$appDir\Src\config.json" (New-ConfigJson -ImagePath 'backgrounds/1.png.enc')
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -ImagePath 'backgrounds/1.png.enc')
            Set-File "$env:TEST_REMOTE\backgrounds\1.png.enc" (Protect-WpeBytes (New-ImageBytes $blue) $key)
        }

        It 'decrypts with the stored key without asking' {
            Save-WpeKey "$appDir\key.dat" $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $blue
            Get-PromptCount | Should -Be 0
        }

        It 'does not ask for the key for a plain path' {
            Set-File "$appDir\Src\config.json" (New-ConfigJson)
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson)
            Remove-Item "$env:TEST_REMOTE\backgrounds\1.png.enc"
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $green)
            Save-WpeKey "$appDir\key.dat" $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
            Get-PromptCount | Should -Be 0
        }

        It 'fails when the download fails and there is no earlier image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\1.png.enc"
            Save-WpeKey "$appDir\key.dat" $key

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }

        It 'asks for the key and stores it when it opens the image' {
            $env:TEST_TYPED_KEY = $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $blue
            Get-PromptCount | Should -Be 1
            Read-WpeKey "$appDir\key.dat" | Should -Be $key
        }

        It 'asks again when the stored key no longer works' {
            Save-WpeKey "$appDir\key.dat" 'an old key'
            $env:TEST_TYPED_KEY = $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $blue
            Read-WpeKey "$appDir\key.dat" | Should -Be $key
        }

        It 'stores nothing when the typed key is wrong, and allows three tries' {
            $env:TEST_TYPED_KEY = 'a wrong key'

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
            Get-PromptCount | Should -Be 3
            Test-Path "$appDir\key.dat" | Should -BeFalse
        }

        It 'asks at most once every 20 hours' {
            Invoke-DailyRun | Should -Be 1
            Invoke-DailyRun | Should -Be 1
            Get-PromptCount | Should -Be 1
        }
    }

    Context 'wallpaper targets' {
        BeforeEach {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
        }

        It 'sets only the desktop by default' {
            Invoke-DailyRun | Should -Be 0
            Get-Content "$env:TEST_OUT\desktop.txt" | Should -BeLike '*\wallpaper_countdown_images\desktop-*.png'
            Test-Path "$env:TEST_OUT\lockscreen.txt" | Should -BeFalse
        }

        It 'sets the desktop from a file with a new name each run, and keeps only the latest' {
            Invoke-DailyRun | Should -Be 0
            $first = Get-Content "$env:TEST_OUT\desktop.txt"
            Start-Sleep -Seconds 2
            Invoke-DailyRun | Should -Be 0
            $second = Get-Content "$env:TEST_OUT\desktop.txt"

            $second | Should -Not -Be $first
            Test-Path $first | Should -BeFalse
            Test-Path $second | Should -BeTrue
        }

        It 'sets the lock screen too when asked, and records it for uninstall.ps1' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -LockScreen $true)

            Invoke-DailyRun | Should -Be 0
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeTrue
            Test-Path "$env:TEST_OUT\lockscreen.txt" | Should -BeTrue
            Test-Path "$appDir\cache\lockscreen-applied.flag" | Should -BeTrue
        }

        It 'follows the places chosen in the installer over config.json' {
            Set-File "$appDir\settings.json" '{ "targets": { "desktop": false, "lockScreen": true } }'

            Invoke-DailyRun | Should -Be 0
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
            Test-Path "$env:TEST_OUT\lockscreen.txt" | Should -BeTrue
        }
    }

    Context 'the target date' {
        It 'uninstalls the app once the countdown is over' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -TargetDate '2000-01-01')

            Invoke-DailyRun | Should -Be 0
            $deadline = (Get-Date).AddSeconds(30)
            while (-not (Test-Path "$env:TEST_OUT\uninstalled.txt") -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
            Test-Path "$env:TEST_OUT\uninstalled.txt" | Should -BeTrue
            # A copy in TEMP ran, since uninstall.ps1 deletes the app folder.
            Get-Content "$env:TEST_OUT\uninstalled.txt" | Should -BeLike '*\Temp\wallpaper_countdown_uninstall'
            Test-Path $appDir | Should -BeFalse
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }

        It 'keeps the app before the target date' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Start-Sleep -Seconds 2
            Test-Path "$env:TEST_OUT\uninstalled.txt" | Should -BeFalse
            Test-Path $appDir | Should -BeTrue
        }
    }
}
