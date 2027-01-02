# Runs daily_run.ps1 for an app in a fake user profile (and TEMP folder). The network, the
# wallpaper calls and the key window are replaced by stand-ins that read from and write to
# test folders. Tests/EndToEnd.ps1 runs it the way the scheduled task does.

BeforeAll {
    foreach ($module in 'Crypto', 'Config', 'Remote', 'KeyPrompt', 'Wallpaper', 'Update', 'UpdatePrompt') { Import-Module "$PSScriptRoot/../Src/Modules/$module.psm1" -Force }
    Import-Module "$PSScriptRoot/SignedRelease.psm1" -Force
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
        [string]$Time = '00:30', [bool]$IncludeSubfolders = $false, $Rules = @()) {
        # A rule for every day, and the given ones.
        $general = [ordered]@{ name = 'general'; enabled = $null; calendar = 'gregorian'; when = '* * * *'; dir = $ImageDir; includeSubfolders = $IncludeSubfolders; rotation = $null }
        $config = @{
            system    = @{ taskName = 'Test' }
            github    = @{ username = $Username; repository = 'repo'; branch = 'main' }
            schedule  = @{ rules = @($general) + $Rules }
            wallpaper = @{ time = $Time; targets = @{ desktop = $true; lockScreen = $false } }
        }
        $config | ConvertTo-Json -Depth 6
    }

    function New-TodayRule([string]$Dir, $Rotation = $null, $Enabled = $null) {
        # A schedule rule that covers today only, with all its fields.
        $today = Get-Date
        $day = '{0} {1}' -f $today.Day, $today.ToString('MMM', [cultureinfo]::InvariantCulture)
        [ordered]@{ name = 'today'; enabled = $Enabled; calendar = 'gregorian'; when = $day; dir = $Dir; includeSubfolders = $false; rotation = $Rotation }
    }

    function Set-File([string]$Path, $Content) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        if ($Content -is [byte[]]) { [IO.File]::WriteAllBytes($Path, $Content) }
        else { Set-Content -LiteralPath $Path -Value $Content -Encoding UTF8 }
    }

    function Invoke-DailyRun {
        # Its exit code: 0 unless it ends with "exit".
        $global:LASTEXITCODE = 0
        & "$PSScriptRoot/../Src/daily_run.ps1" -AppDir $appDir | Out-Null
        $LASTEXITCODE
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

        # GitHub, with the files of $env:TEST_REMOTE.
        Mock Invoke-WebRequest -ModuleName Remote {
            $path = [uri]::UnescapeDataString(([uri]"$Uri").AbsolutePath) -replace '^/user/repo/(?:main|a{40})/|^/repos/user/repo/contents/'
            $item = Get-Item -LiteralPath (Join-Path $env:TEST_REMOTE $path) -ErrorAction SilentlyContinue
            if (-not $item) { throw "404: $path" }
            $bytes = if ($item.PSIsContainer) {
                $entries = @(Get-ChildItem -LiteralPath $item.FullName | ForEach-Object { @{ name = $_.Name; type = if ($_.PSIsContainer) { 'dir' } else { 'file' } } })
                [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json $entries))
            }
            else { [IO.File]::ReadAllBytes($item.FullName) }
            [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([byte[]]$bytes) }
        }
        Mock Set-DesktopWallpaper { Set-Content (Join-Path $env:TEST_OUT 'desktop.txt') $Path }
        Mock Set-LockScreenImage { Set-Content (Join-Path $env:TEST_OUT 'lockscreen.txt') $Path }
        Mock Read-KeyFromUser {
            Add-Content (Join-Path $env:TEST_OUT 'prompts.txt') 'asked'
            if ($env:TEST_TYPED_KEY) { $env:TEST_TYPED_KEY }
        }
        Set-File "$appDir\settings.json" '{ "targets": { "desktop": true, "lockScreen": false } }'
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
            @{ Case = 'has no rule that can be used'; Remote = { New-ConfigJson -ImageDir '../../x' } }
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

    Context 'the registration' {
        BeforeEach {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            Set-File "$appDir\email.txt" 'dana@example.com'
        }

        It 'is sent once, and noted for uninstall.ps1' {
            Mock Send-Registration { }

            Invoke-DailyRun | Should -Be 0
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Send-Registration -Times 1 -Exactly -ParameterFilter {
                $Config.github.branch -eq 'main' -and $Answers.action -eq 'התקנה' -and $Answers.email -eq 'dana@example.com'
            }
            Test-Path "$appDir\email.txt" | Should -BeFalse
            Test-Path "$appDir\cache\registered.flag" | Should -BeTrue
        }

        It 'is kept for the next run when it cannot be sent, and the wallpaper is set anyway' {
            Mock Send-Registration { throw 'no network' }

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
            Get-Content "$appDir\email.txt" | Should -Be 'dana@example.com'
            Test-Path "$appDir\cache\registered.flag" | Should -BeFalse
        }
    }

    Context 'a new version of the program' {
        BeforeAll { $signingKey = New-SigningKey }

        BeforeEach {
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)
            foreach ($name in 'daily_run.ps1', 'run_hidden.vbs', 'uninstall.ps1') {
                Set-File "$appDir\Src\$name" 'old'
                Set-File "$env:TEST_REMOTE\Src\$name" 'new'
            }
            Set-File "$appDir\Src\version.txt" '1'
            Set-File "$env:TEST_REMOTE\Src\version.txt" '2'
            foreach ($src in "$appDir\Src", "$env:TEST_REMOTE\Src") { Set-File "$src\update-key.xml" $signingKey.Public }
            Set-File "$env:TEST_REMOTE\release\update.json" (New-SignedRelease $env:TEST_REMOTE 2 $signingKey.Private)
            $answer = @{ Value = 'Update' }
            Mock Read-UpdateAnswer { $answer.Value }
            Mock Set-ItemProperty { } -ModuleName Update
            Mock Start-Process { }
            function Get-DailyLog { (Get-ChildItem "$appDir\logs" | Get-Content -Raw -Encoding UTF8) -join "`n" }
        }

        It 'is installed when the user agrees, and the day goes on as usual' {
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 1 -Exactly -ParameterFilter { $Version -eq 2 -and $Notes -eq 'תיקונים' }
            Get-Content "$appDir\Src\daily_run.ps1" | Should -Be 'new'
            Get-Content "$appDir\Src\version.txt" | Should -Be '2'
            Get-Content "$appDir\settings.json" | Should -Match 'targets'
            Test-Path "$appDir\Src\config.json" | Should -BeTrue
            Get-WallpaperColor | Should -Be $red
            Get-DailyLog | Should -Match 'Updated to version 2'

            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 1 -Exactly -Because 'it is installed'
        }

        It 'opens the settings after it, if version <SettingsVersion> had new ones: <Opens>' -TestCases @(
            @{ SettingsVersion = 2; Installed = 1; Opens = $true }
            @{ SettingsVersion = 2; Installed = 2; Opens = $false }
            @{ SettingsVersion = 0; Installed = 1; Opens = $false }
        ) {
            Set-File "$appDir\Src\version.txt" "$Installed"
            Set-File "$env:TEST_REMOTE\Src\version.txt" '3'
            Set-File "$env:TEST_REMOTE\release\update.json" (New-SignedRelease $env:TEST_REMOTE 3 $signingKey.Private -SettingsVersion $SettingsVersion)

            Invoke-DailyRun | Should -Be 0
            Get-Content "$appDir\Src\version.txt" | Should -Be '3'
            Should -Invoke Read-UpdateAnswer -Times 1 -Exactly -ParameterFilter { [bool]$NewSettings -eq $Opens }
            Should -Invoke Start-Process -Times ([int]$Opens) -Exactly -ParameterFilter { "$ArgumentList" -like '*\Src\install.ps1" -ChangeSettings' }
        }

        It 'is offered also when the wallpaper cannot be changed' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\1.png"
            Invoke-DailyRun | Should -Be 1
            Get-Content "$appDir\Src\version.txt" | Should -Be '2'
        }

        It 'is offered again 3 days after the user put it off' {
            $answer.Value = 'Later'
            Invoke-DailyRun | Should -Be 0
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 1 -Exactly
            Get-Content "$appDir\Src\daily_run.ps1" | Should -Be 'old'
            Test-Path "$appDir\Src.new" | Should -BeFalse

            (Get-Item "$appDir\cache\update-postponed.txt").LastWriteTime = (Get-Date).AddDays(-4)
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 2 -Exactly
        }

        It 'is offered again in the next run when nobody answered' {
            $answer.Value = 'None'
            Invoke-DailyRun | Should -Be 0
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 2 -Exactly
            Get-Content "$appDir\Src\daily_run.ps1" | Should -Be 'old'
        }

        It 'is not offered when <Case>' -TestCases @(
            @{ Case = 'none was published'; Log = 'Not downloaded: .*update\.json'; Prepare = { Remove-Item "$env:TEST_REMOTE\release\update.json" } }
            @{ Case = 'another key signed it'; Log = 'not signed with the key'; Prepare = { Set-File "$env:TEST_REMOTE\release\update.json" (New-SignedRelease $env:TEST_REMOTE 2 (New-SigningKey).Private) } }
            @{ Case = 'it is for another branch'; Log = 'another repository or branch'; Prepare = { Set-File "$env:TEST_REMOTE\release\update.json" (New-SignedRelease $env:TEST_REMOTE 2 $signingKey.Private -Branch 'other') } }
            @{ Case = 'a file changed after it was signed'; Log = 'not the file that was signed'; Prepare = { Set-File "$env:TEST_REMOTE\Src\daily_run.ps1" 'evil' } }
            @{ Case = 'it is older than the installed one'; Log = 'Desktop wallpaper set'; Prepare = { Set-File "$appDir\Src\version.txt" '3' } }
            @{ Case = 'the installation has no key'; Log = 'Desktop wallpaper set'; Prepare = { Remove-Item "$appDir\Src\update-key.xml" } }
        ) {
            . $Prepare
            Invoke-DailyRun | Should -Be 0
            Should -Invoke Read-UpdateAnswer -Times 0 -Exactly
            Get-Content "$appDir\Src\daily_run.ps1" | Should -Be 'old'
            Test-Path "$appDir\Src.new" | Should -BeFalse
            Get-DailyLog | Should -Match $Log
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
            Test-Path $env:LOCALAPPDATA | Should -BeFalse
        }

        It 'keeps the logs of the last 30 runs' {
            foreach ($day in 10..45) { Set-File "$appDir\logs\daily_run_2020-01-$day.log" 'old' }
            Set-File "$env:TEST_REMOTE\backgrounds\1.png" (New-ImageBytes $red)

            Invoke-DailyRun | Should -Be 0
            $logs = Get-ChildItem "$appDir\logs" | ForEach-Object Name | Sort-Object
            $logs | Should -HaveCount 31
            $logs[0] | Should -Be 'daily_run_2020-01-16.log'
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

        It 'sets only the desktop when only it was chosen' {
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

        It 'sets the lock screen too when it was chosen, and records it for uninstall.ps1' {
            Set-File "$appDir\settings.json" '{ "targets": { "desktop": true, "lockScreen": true } }'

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
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Rules (New-TodayRule 'backgrounds/event' 'fromStart'))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            # The first day of the period shows the first picture.
            Get-WallpaperColor | Should -Be $green
        }

        It 'uses a schedule that comes with a new config.json from the repository' {
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -Rules (New-TodayRule 'backgrounds/event' 'fromStart'))

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
        }

        It 'uses the rule for every day when <Case>' -TestCases @(
            @{ Case = 'the folder of today''s rule does not exist'; Rule = { New-TodayRule 'backgrounds/missing' } }
            @{ Case = 'today''s rule is off'; Rule = { New-TodayRule 'backgrounds/event' -Enabled $false } }
        ) {
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Rules (& $Rule))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
        }

        It 'takes the image of the next rule that covers today when the folder of the first one <Case>' -TestCases @(
            @{ Case = 'does not exist'; Files = @() }
            @{ Case = 'has no image'; Files = @('notes.txt') }
        ) {
            foreach ($file in $Files) { Set-File "$env:TEST_REMOTE\backgrounds\specific\$file" 'no pictures here' }
            $month = New-TodayRule 'backgrounds/event' 'fromStart'
            $month.when = '* {0}' -f (Get-Date).ToString('MMM', [cultureinfo]::InvariantCulture)
            Remove-Item "$env:TEST_REMOTE\backgrounds\event\2.png"
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -Rules @($month, (New-TodayRule 'backgrounds/specific')))

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $green
        }

        It 'uses the rule for every day when the folder of today''s rule has no image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\event\*"
            Set-File "$env:TEST_REMOTE\backgrounds\event\notes.txt" 'no pictures here'
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Rules (New-TodayRule 'backgrounds/event'))
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
            Get-Content (Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log').FullName -Raw | Should -Match 'No images .* in backgrounds/event \(schedule rule "today"\)'
        }

        It 'skips a rule with a missing field and says so in the log' {
            $rule = New-TodayRule 'backgrounds/event'
            $rule.Remove('rotation')
            Set-File "$appDir\Src\config.json" (New-ConfigJson -Rules $rule)
            Remove-Item "$env:TEST_REMOTE\Src\config.json"

            Invoke-DailyRun | Should -Be 0
            Get-WallpaperColor | Should -Be $red
            Get-Content (Get-ChildItem "$appDir\logs" -Filter 'daily_run_*.log').FullName -Raw | Should -Match 'rule 2 is skipped'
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

        It 'fails when neither the folder nor its subfolders have an image' {
            Remove-Item "$env:TEST_REMOTE\backgrounds\*.png"
            Set-File "$env:TEST_REMOTE\Src\config.json" (New-ConfigJson -IncludeSubfolders $true)

            Invoke-DailyRun | Should -Be 1
            Get-Content (Get-ChildItem "$appDir\logs").FullName -Raw | Should -Match 'No images .* in backgrounds and its subfolders'
        }
    }
}
