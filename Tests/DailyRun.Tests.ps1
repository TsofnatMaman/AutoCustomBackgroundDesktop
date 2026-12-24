# Runs the real daily_run.ps1 in a separate Windows PowerShell process, inside a fake user
# profile (and TEMP folder). The network, the wallpaper calls and the key window are
# replaced by stand-ins that read from and write to test folders.

BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1" -Force
    Import-Module "$PSScriptRoot/../Src/Modules/Config.psm1" -Force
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

    function New-ConfigJson([string]$Username = 'user', [string]$ImageDir = 'backgrounds',
        [string]$Time = '00:30', [bool]$LockScreen = $false, [bool]$IncludeSubfolders = $false, $Schedule = $null) {
        $config = @{
            system    = @{ taskName = 'Test' }
            github    = @{ username = $Username; repository = 'repo'; branch = 'main'; imageDir = $ImageDir; includeSubfolders = $IncludeSubfolders }
            wallpaper = @{ time = $Time; targets = @{ desktop = $true; lockScreen = $LockScreen } }
        }
        if ($null -ne $Schedule) { $config.schedule = $Schedule }
        $config | ConvertTo-Json -Depth 6
    }

    function New-TodayRule([string]$Dir, $Rotation = $null, $Enabled = $null) {
        # A schedule rule that covers today only, with all its fields.
        $today = Get-Date
        $day = '{0} {1}' -f $today.Day, $today.ToString('MMM', [cultureinfo]::InvariantCulture)
        [ordered]@{ name = 'today'; enabled = $Enabled; calendar = 'gregorian'; from = $day; to = $day; year = $null; dir = $Dir; includeSubfolders = $false; rotation = $Rotation }
    }

    function New-Schedule($Rules, $Enabled = $null) {
        [ordered]@{ enabled = $Enabled; rules = @($Rules) }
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
        $bitmap = [Drawing.Bitmap]::new("$env:TEMP\wallpaper_rotation_images\wallpaper.png")
        try { $pixel = $bitmap.GetPixel(0, 0); "$($pixel.R),$($pixel.G),$($pixel.B)" } finally { $bitmap.Dispose() }
    }

    function Get-ColorOf([string]$Name) {
        # The color the test images of this name were made with.
        @{ '1.png' = $red; '2.png' = $green; '3.png' = $blue }[$Name]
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
        $appDir = Join-Path $env:APPDATA '.wallpaper_rotation'
        New-Item -ItemType Directory -Force -Path "$appDir\Src", $env:TEST_REMOTE, $env:TEST_OUT | Out-Null
        Copy-Item "$PSScriptRoot\..\Src\daily_run.ps1", "$PSScriptRoot\..\Src\Modules" -Destination "$appDir\Src" -Recurse

        Set-File "$appDir\Src\Modules\Remote.psm1" @'
function Get-RawUrl($Config, [string]$File) { $File }
function Get-RemoteFileNames($Config, [string]$Folder, [switch]$Recurse) {
    $path = Join-Path $env:TEST_REMOTE $Folder
    if (-not (Test-Path -LiteralPath $path)) { throw "404: $Folder" }
    $root = (Resolve-Path -LiteralPath $path).ProviderPath.TrimEnd('\') + '\'
    return @(Get-ChildItem -LiteralPath $path -File -Recurse:$Recurse | ForEach-Object { $_.FullName.Substring($root.Length).Replace('\', '/') })
}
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
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -Time '04:15')
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-Content "$appDir\Src\config.json" -Raw | Should -Match '"time":\s*"04:15"'
        }

        It 'keeps the local config when the repository copy <Case>' -TestCases @(
            @{ Case = 'names another repository'; Remote = { New-ConfigJson -Username 'attacker' } }
            @{ Case = 'has an unsafe image folder'; Remote = { New-ConfigJson -ImageDir '../../x' } }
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

        It 'changes nothing when the local image folder leaves the app folder' {
            Set-File "$appDir\Src\config.json" (New-ConfigJson -ImageDir '../outside')
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }
    }

    Context 'the image' {
        It 'uses the downloaded image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'replaces the stored image with the new download, keeping just one' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Invoke-DailyRun | Should -Be 0
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $green)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
            Get-ChildItem "$env:TEMP\wallpaper_rotation_images" -Filter 'wallpaper*' | Should -HaveCount 1
        }

        It 'keeps the last image when the download fails' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Invoke-DailyRun | Should -Be 0
            Remove-Item "$env:TEST_REMOTE\backgrounds" -Recurse

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'downloads only the image of the day, and keeps only the app and its logs in the profile' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log' | Should -HaveCount 1
            Get-ChildItem $env:APPDATA -Force | ForEach-Object Name | Should -Be '.wallpaper_rotation'
            # No picture in the app folder: they are in TEMP.
            Get-ChildItem $appDir -Recurse -File | Where-Object Extension -In '.png', '.jpg', '.enc' | Should -BeNullOrEmpty
            # Windows PowerShell keeps its own caches in %LOCALAPPDATA%\Microsoft.
            $files = Get-ChildItem $env:LOCALAPPDATA -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object FullName
            Write-Host ($files -join "`n")
            $files | Where-Object { $_ -notlike "$env:LOCALAPPDATA\Microsoft\*" } | Should -BeNullOrEmpty
        }

        It 'ignores a downloaded file that is not an image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" ([byte[]](1..100))

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }

        It 'keeps the last image when the download is not an image' {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Invoke-DailyRun | Should -Be 0
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" ([byte[]](1..100))

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'fails without changing the wallpaper when there is no image at all' {
            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }
    }

    Context 'encrypted images' {
        BeforeEach {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png.enc" (Protect-WpeBytes (New-ImageBytes $blue) $key)
        }

        It 'decrypts with the stored key without asking' {
            Save-WpeKey "$appDir\key.dat" $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $blue
            Get-PromptCount | Should -Be 0
        }

        It 'does not ask for the key for a plain image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\1.png.enc"
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $green)
            Save-WpeKey "$appDir\key.dat" $key

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
            Get-PromptCount | Should -Be 0
        }

        It 'fails when the download fails and there is no earlier image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds" -Recurse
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
            Get-Content "$env:TEST_OUT\desktop.txt" | Should -BeLike '*\wallpaper_rotation_images\desktop-*.png'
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

    Context 'the schedule' {
        BeforeEach {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Set-File "$env:TEST_REMOTE\backgrounds\event\1.png" (New-ImageBytes $green)
            Set-File "$env:TEST_REMOTE\backgrounds\event\2.png" (New-ImageBytes $blue)
        }

        It 'takes the image from the folder of the rule that covers today' {
            $schedule = New-Schedule (New-TodayRule 'backgrounds/event' 'fromStart')
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Schedule $schedule)
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            # The first day of the period shows the first picture.
            Get-WallpaperColor | Should -Be $green
        }

        It 'uses a schedule that comes with a new config.json from the repository' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -Schedule (New-Schedule (New-TodayRule 'backgrounds/event' 'fromStart')))

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
        }

        It 'uses github.imageDir when <Case>' -TestCases @(
            @{ Case = 'the rule''s folder does not exist'; Schedule = { New-Schedule (New-TodayRule 'backgrounds/missing') } }
            @{ Case = 'the rule is off'; Schedule = { New-Schedule (New-TodayRule 'backgrounds/event' -Enabled $false) } }
            @{ Case = 'the whole schedule is off'; Schedule = { New-Schedule (New-TodayRule 'backgrounds/event') -Enabled $false } }
            @{ Case = 'there are no rules'; Schedule = { New-Schedule @() } }
        ) {
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Schedule (& $Schedule))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'uses github.imageDir when the rule''s folder has no image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\event\*"
            Set-File "$env:TEST_REMOTE\backgrounds\event\notes.txt" 'no pictures here'
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Schedule (New-Schedule (New-TodayRule 'backgrounds/event')))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
            Get-Content (Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log').FullName -Raw | Should -Match 'has no images'
        }

        It 'skips a rule with a missing field and says so in the log' {
            $rule = New-TodayRule 'backgrounds/event'
            $rule.Remove('rotation')
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Schedule (New-Schedule $rule))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
            Get-Content (Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log').FullName -Raw | Should -Match 'rule 1 is skipped'
        }
    }

    Context 'the image of the day' {
        BeforeEach {
            foreach ($name in '1.png', '2.png', '3.png') {
                Set-File "$env:TEST_REMOTE\backgrounds\$name" (New-ImageBytes (Get-ColorOf $name))
            }
            Set-File "$env:TEST_REMOTE\backgrounds\readme.txt" 'not an image'
        }

        It 'shows the image that is due today' {
            $due = Select-DailyImage @('1.png', '2.png', '3.png') (Get-Date)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be (Get-ColorOf $due)
        }

        It 'follows a deleted image at once' {
            $due = Select-DailyImage @('1.png', '2.png', '3.png') (Get-Date)
            Remove-Item "$env:TEST_REMOTE\backgrounds\$due"
            $left = @('1.png', '2.png', '3.png') | Where-Object { $_ -ne $due }

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be (Get-ColorOf (Select-DailyImage $left (Get-Date)))
        }

        It 'follows an added image at once' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\2.png", "$env:TEST_REMOTE\backgrounds\3.png"
            Set-File "$env:TEST_REMOTE\backgrounds\10.png" (New-ImageBytes $blue)
            $due = Select-DailyImage @('1.png', '10.png') (Get-Date)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $(if ($due -eq '1.png') { $red } else { $blue })
        }

        It 'shows pictures with any name, spaces and Hebrew included' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\*.png"
            Set-File "$env:TEST_REMOTE\backgrounds\חוף ים.png" (New-ImageBytes $red)
            Set-File "$env:TEST_REMOTE\backgrounds\a b.png" (New-ImageBytes $green)
            $due = Select-DailyImage @('חוף ים.png', 'a b.png') (Get-Date)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $(if ($due -eq 'a b.png') { $green } else { $red })
        }

        It 'picks from the folder named in the config, and ignores the others' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -ImageDir 'backgrounds/summer')
            Set-File "$env:TEST_REMOTE\backgrounds\summer\1.png" (New-ImageBytes $green)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
        }

        It 'ignores subfolders unless asked' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\*.png"
            Set-File "$env:TEST_REMOTE\backgrounds\summer\1.png" (New-ImageBytes $green)

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }

        It 'includes the subfolders when asked' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\*.png"
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -IncludeSubfolders $true)
            Set-File "$env:TEST_REMOTE\backgrounds\summer\deep\1.png" (New-ImageBytes $green)

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
        }

        It 'fails when the folder has no image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\*.png"

            Invoke-DailyRun | Should -Be 1
            Test-Path "$env:TEST_OUT\desktop.txt" | Should -BeFalse
        }
    }
}
