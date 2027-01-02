# Runs install.ps1 into a fake user profile, from a fake GitHub or a ZIP, with stand-ins for
# the scheduled task and the app's entry in Settings. Tests/EndToEnd.ps1 installs for real.

BeforeAll {
    Import-Module "$PSScriptRoot/WindowDriver.psm1"
    Import-Module "$PSScriptRoot/FakeWeb.psm1"
    . "$PSScriptRoot/../Src/SetupWindow.ps1"
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $src = (Resolve-Path "$PSScriptRoot/../Src").ProviderPath
    $key = 'correct horse battery staple'
    # The repository that install.ps1 names; a fork has its own.
    $code = Get-Content "$src\install.ps1" -Raw -Encoding UTF8
    $user, $repository, $branch = foreach ($name in 'githubUsername', 'githubRepoName', 'githubBranchName') {
        [regex]::Match($code, "(?m)^\`$$name = '(.*)'").Groups[1].Value
    }

    function New-Files([string]$Time = '04:15', [bool]$Subfolders = $false, [string]$FormOwner) {
        # The files of a small repository, by path.
        $config = @{
            system    = @{ taskName = 'Test' }
            schedule  = @{ rules = @(
                    @{ enabled = $false; dir = 'backgrounds/off'; includeSubfolders = $false }
                    @{ enabled = $true; dir = 'backgrounds/event'; includeSubfolders = $false }
                    @{ enabled = $true; dir = 'backgrounds'; includeSubfolders = $Subfolders }) }
            wallpaper = @{ time = $Time; targets = @{ desktop = $true; lockScreen = $false } }
        }
        if ($FormOwner) {
            $config.github = @{ username = $user }
            $config.registration = @{ owner = $FormOwner; formUrl = 'https://example.com/formResponse'; fields = @{ email = 'entry.1' } }
        }
        $files = @{
            'Src/config.json' = [Text.Encoding]::UTF8.GetBytes([char]0xFEFF + ($config | ConvertTo-Json -Depth 4))
            'README.md'       = [byte[]](1, 2, 3)
        }
        foreach ($name in 'daily_run.ps1', 'run_hidden.vbs', 'uninstall.ps1', 'version.txt', 'Modules/Crypto.psm1') { $files["Src/$name"] = [IO.File]::ReadAllBytes("$src\$name") }
        $files
    }

    function Set-Repository([hashtable]$Files, [bool]$Truncated = $false, [string[]]$Lost = @()) {
        # Puts the files on the fake GitHub; the lost ones are listed but cannot be downloaded.
        $tree = @(@{ path = 'Src'; type = 'tree' }) + @($Files.Keys | ForEach-Object { @{ path = $_; type = 'blob' } })
        $web = @{ "https://api.github.com/repos/$user/$repository/git/trees/$($branch)?recursive=1" = @{ tree = $tree; truncated = $Truncated } | ConvertTo-Json -Depth 4 }
        foreach ($path in $Files.Keys | Where-Object { $_ -notin $Lost }) { $web["https://raw.githubusercontent.com/$user/$repository/$branch/$path"] = $Files[$path] }
        Set-WebFile $web
    }

    function New-Zip([hashtable]$Files) {
        $folder = Join-Path $root "zip\$repository-main"
        foreach ($path in $Files.Keys) {
            New-Item -ItemType Directory -Force -Path (Split-Path "$folder\$path") | Out-Null
            [IO.File]::WriteAllBytes("$folder\$path", $Files[$path])
        }
        [IO.Compression.ZipFile]::CreateFromDirectory("$root\zip", "$root\package.zip")
        "$root\package.zip"
    }

    function Invoke-Install([switch]$Silent, [switch]$ChangeSettings, [string]$Source) {
        & "$src\install.ps1" -Silent:$Silent -ChangeSettings:$ChangeSettings -Source $Source | Out-Null
        $LASTEXITCODE
    }

    function Get-InstallLog { Get-Content "$env:TEMP\wallpaper_rotation_install.log" -Raw -Encoding UTF8 }
}

Describe 'install.ps1' {
    BeforeEach {
        # Each time: install.ps1 loads the same commands as a module, which AfterEach removes.
        Import-Module "$PSScriptRoot/../Src/Modules/Crypto.psm1" -Force -Global
        $originalEnvironment = @{ APPDATA = $env:APPDATA; TEMP = $env:TEMP }
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $env:APPDATA = Join-Path $root 'Roaming'
        $env:TEMP = Join-Path $root 'Temp'
        New-Item -ItemType Directory -Force -Path $env:APPDATA, $env:TEMP | Out-Null
        $app = Join-Path $env:APPDATA '.wallpaper_rotation'
        $countdown = Join-Path $env:APPDATA '.wallpaper_countdown'

        $desktopSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        Mock Get-CimInstance { New-CimInstance -ClassName Win32_Process -Property @{ Name = 'explorer.exe' } -ClientOnly }
        Mock Invoke-CimMethod { [pscustomobject]@{ Sid = $desktopSid } }
        # The first run of the task: it can finish, with a result, once it was started.
        $task = @{ Started = $false; Finishes = $true; Result = 0 }
        Mock Register-ScheduledTask { }
        $entry = @{}
        Mock New-Item { } -ParameterFilter { "$Path" -like 'HKCU:*' }
        Mock Set-ItemProperty { $entry["$LiteralPath|$Name"] = $Value }
        Mock Start-ScheduledTask { $task.Started = $true }
        Mock Get-ScheduledTask { [pscustomobject]@{ State = 'Ready' } }
        Mock Get-ScheduledTaskInfo {
            [pscustomobject]@{ LastRunTime = [datetime]$(if ($task.Started -and $task.Finishes) { '2026-01-02' } else { '2026-01-01' }); LastTaskResult = $task.Result }
        }
        # The downloaded uninstall.ps1, which removes one version each time (see Uninstall.Tests.ps1)
        # and is still running when it is first looked at.
        Mock Start-Process {
            $folder = $app, $countdown | Where-Object { Test-Path $_ } | Select-Object -First 1
            [pscustomobject]@{ Folder = $folder; Looks = 0 } | Add-Member -PassThru ScriptProperty HasExited {
                $this.Looks++
                if ($this.Looks -eq 1) { return $false }
                Remove-Item -LiteralPath $this.Folder -Recurse -Force
                $true
            }
        }
        Set-Repository (New-Files)
    }

    AfterEach {
        $env:APPDATA = $originalEnvironment.APPDATA
        $env:TEMP = $originalEnvironment.TEMP
        Remove-Module WpeCrypto -ErrorAction SilentlyContinue
    }

    Context 'without a window' {
        BeforeEach { Mock Wait-Moment { } }

        It 'installs the program from <From>' -TestCases @(@{ From = 'GitHub' }, @{ From = 'a ZIP' }) {
            $source = if ($From -eq 'a ZIP') { New-Zip (New-Files) } else { '' }

            Invoke-Install -Silent -Source $source | Should -Be 0
            Get-ChildItem $app -Recurse -File | ForEach-Object { $_.FullName.Substring($app.Length + 1) } | Sort-Object |
                Should -Be 'settings.json', 'Src\config.json', 'Src\daily_run.ps1', 'Src\Modules\Crypto.psm1', 'Src\run_hidden.vbs', 'Src\uninstall.ps1', 'Src\version.txt'
            Get-FileHash "$app\Src\daily_run.ps1" | ForEach-Object Hash | Should -Be (Get-FileHash "$src\daily_run.ps1").Hash
            $targets = (Get-Content "$app\settings.json" -Raw | ConvertFrom-Json).targets
            $targets.desktop | Should -BeTrue
            $targets.lockScreen | Should -BeFalse
            Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { "$TaskName" -eq "Test-$desktopSid" -and @($Trigger).Count -eq 2 }
            $settings = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\.wallpaper_rotation'
            $entry["$settings|DisplayName"] | Should -Be 'זרקור של השראה'
            $entry["$settings|DisplayVersion"] | Should -Be (Get-Content "$src\version.txt")
            $entry["$settings|EstimatedSize"] | Should -BeGreaterThan 0
            $entry["$settings|UninstallString"] | Should -Be "wscript.exe `"$app\Src\run_hidden.vbs`" uninstall.ps1"
            Get-InstallLog | Should -Match 'Installed\.'
            Get-InstallLog | Should -Not -Match 'הסרת ההתקנה הקודמת' -Because 'nothing was installed'
            Get-ChildItem $env:TEMP -Filter '*.zip' | Should -BeNullOrEmpty
        }

        It 'uninstalls what is installed, of either version, once the new files are here' {
            foreach ($folder in $app, $countdown) { New-Item -ItemType Directory -Path $folder | Out-Null; Set-Content "$folder\old.txt" '' }

            Invoke-Install -Silent | Should -Be 0
            Get-InstallLog | Should -Match 'Step 2/7: הסרת ההתקנה הקודמת'
            Should -Invoke Start-Process -Times 2 -Exactly -ParameterFilter { "$ArgumentList" -like "*-File `"$app.new\Src\uninstall.ps1`" -Silent" }
            Test-Path $countdown | Should -BeFalse
            Test-Path "$app\old.txt" | Should -BeFalse
            Test-Path "$app\Src\daily_run.ps1" | Should -BeTrue
        }

        It 'keeps what is installed when <Case>' -TestCases @(
            @{ Case = 'the download fails'; Log = 'no Src folder'; Prepare = { $files = New-Files; $files.Remove('Src/daily_run.ps1'); Set-Repository $files } }
            @{ Case = 'it cannot be uninstalled'; Log = 'could not be removed \(\.wallpaper_countdown\)'; Prepare = { Mock Start-Process { [pscustomobject]@{ HasExited = $true } } } }
        ) {
            New-Item -ItemType Directory -Path $countdown | Out-Null
            . $Prepare
            Invoke-Install -Silent | Should -Be 1
            Get-InstallLog | Should -Match $Log
            Test-Path $countdown | Should -BeTrue
            Test-Path $app | Should -BeFalse
            Test-Path "$app.new" | Should -BeFalse
        }

        It 'installs nothing when <Case>' -TestCases @(
            @{ Case = 'the repository is too big'; Log = 'too many files'; Prepare = { Set-Repository (New-Files) -Truncated $true } }
            @{ Case = 'it has no config.json'; Log = 'no Src/config.json'; Prepare = { $files = New-Files; $files.Remove('Src/config.json'); Set-Repository $files } }
            @{ Case = 'it has no program'; Log = 'no Src folder'; Prepare = { $files = New-Files; $files.Remove('Src/daily_run.ps1'); Set-Repository $files } }
            @{ Case = 'the time is not valid'; Log = 'no valid wallpaper.time'; Prepare = { Set-Repository (New-Files -Time 'noon') } }
            @{ Case = 'a file would leave the folder'; Log = 'Unsafe path'; Prepare = { $files = New-Files; $files['Src/../../evil.ps1'] = [byte[]](1); Set-Repository $files } }
            @{ Case = 'another user is signed in'; Log = 'not the user signed in'; Prepare = { Mock Invoke-CimMethod { [pscustomobject]@{ Sid = 'S-1-5-21-1' } } } }
        ) {
            . $Prepare
            Invoke-Install -Silent | Should -Be 1
            Get-InstallLog | Should -Match $Log
            Test-Path $app | Should -BeFalse
            Test-Path "$app.new" | Should -BeFalse
        }

        It 'fails when the first update fails' {
            $task.Result = 5
            Invoke-Install -Silent | Should -Be 1
            Get-InstallLog | Should -Match 'failed \(code 5\)'
        }

        It 'does not wait for the first update for ever' {
            $task.Finishes = $false
            $clock = @{ Now = [datetime]'2026-01-01' }
            Mock Get-Date { $clock.Now = $clock.Now.AddMinutes(1); $clock.Now }
            Invoke-Install -Silent | Should -Be 1
            Get-InstallLog | Should -Match 'did not finish within 10 minutes'
        }

        It 'asks for no e-mail address' {
            Set-Repository (New-Files -FormOwner $user)
            Invoke-Install -Silent | Should -Be 0
            Test-Path "$app\email.txt" | Should -BeFalse
        }

        It 'installs also when the key cannot be checked, as <Case>' -TestCases @(
            @{ Case = 'the picture is lost'; Prepare = { Set-Repository $files -Lost 'backgrounds/1.jpg.enc' } }
            @{ Case = 'there is no Crypto.psm1'; Prepare = { $files.Remove('Src/Modules/Crypto.psm1'); Set-Repository $files } }
        ) {
            $files = New-Files
            $files['backgrounds/1.jpg.enc'] = [byte[]](1, 2, 3)
            . $Prepare
            Invoke-Install -Silent | Should -Be 0
            Test-Path "$app\key.dat" | Should -BeFalse
        }

        It 'checks the key with a picture of any rule that is on: <Picture>' -TestCases @(
            @{ Picture = 'backgrounds/event/1.jpg.enc'; Checked = $true }
            @{ Picture = 'backgrounds/off/1.jpg.enc'; Checked = $false }
        ) {
            $files = New-Files
            $files[$Picture] = [byte[]](1, 2, 3)
            Set-Repository $files -Lost $Picture
            Invoke-Install -Silent | Should -Be 0
            (Get-InstallLog) -match 'cannot be checked' | Should -Be $Checked
        }
    }

    Context 'installing again' {
        BeforeEach {
            # Installed with other choices than config.json's: 04:15, on the desktop.
            New-Item -ItemType Directory -Path $app | Out-Null
            Set-Content "$app\settings.json" '{ "targets": { "desktop": false, "lockScreen": true } }'
            Save-WpeKey "$app\key.dat" $key
            Mock Get-ScheduledTask { [pscustomobject]@{ State = 'Ready'; Triggers = @(
                        [pscustomobject]@{ StartBoundary = $null }
                        [pscustomobject]@{ DaysInterval = 1; StartBoundary = '2026-01-01T06:45:00' }) } }
            Mock Wait-Moment { } -ParameterFilter { $Milliseconds -gt 1000 }
            $files = New-Files
            $files['backgrounds/1.jpg.enc'] = Protect-WpeBytes ([byte[]](1, 2, 3)) $key
            Set-Repository $files
        }

        It 'keeps the time, the places and the access key' {
            Invoke-Install -Silent | Should -Be 0
            Get-InstallLog | Should -Match 'Time 06:45, desktop False, lock screen True'
            (Get-Content "$app\settings.json" -Raw | ConvertFrom-Json).targets.lockScreen | Should -BeTrue
            Read-WpeKey "$app\key.dat" | Should -Be $key
        }

        It 'shows them in the wizard, and does not ask for the key again' {
            $settings = {
                param($form)
                if (-not (Find-Control $form 'הקודם')) { return }   # the page is not ready yet
                (Find-TextBox $form).Text | Should -Be '06:45'
                $true
            }
            Invoke-WithWindow { Invoke-Install } 'החלפה', 'הבא', $settings, 'התקנה', 'סיום' | Should -Be 0
            Read-WpeKey "$app\key.dat" | Should -Be $key
        }

        It 'asks for the key when the installed one does not open the pictures' {
            Save-WpeKey "$app\key.dat" 'an old key'
            $typeKey = { param($form) if ((Find-Control $form 'התמונות מוצפנות') -and (Find-Control $form 'הקודם')) { (Find-TextBox $form).Text = $key; $true } }
            Invoke-WithWindow { Invoke-Install } 'החלפה', 'הבא', 'הבא', $typeKey, 'התקנה', 'סיום' | Should -Be 0
            Read-WpeKey "$app\key.dat" | Should -Be $key
        }

        It 'changes only the settings with -ChangeSettings' {
            Copy-Item $src -Destination $app -Recurse
            [IO.File]::WriteAllBytes("$app\Src\config.json", $files['Src/config.json'])
            Set-WebFile @{}   # nothing is downloaded
            $change = {
                param($form)
                if (-not (Find-Control $form 'ביטול')) { return }   # the page is not ready yet
                (Find-TextBox $form).Text | Should -Be '06:45'
                (Find-TextBox $form).Text = '07:15'
                $true
            }
            Invoke-WithWindow { Invoke-Install -ChangeSettings } $change, 'רקע שולחן העבודה', 'שמירה', { param($form) [bool](Find-Control $form 'ההגדרות נשמרו') }, 'סיום' | Should -Be 0
            $targets = (Get-Content "$app\settings.json" -Raw | ConvertFrom-Json).targets
            $targets.desktop | Should -BeTrue
            $targets.lockScreen | Should -BeTrue
            Read-WpeKey "$app\key.dat" | Should -Be $key
            Get-InstallLog | Should -Match 'Time 07:15'
            Should -Invoke Start-Process -Times 0 -Because 'nothing is uninstalled'
            Should -Invoke Register-ScheduledTask -Times 1 -Exactly
        }

        It 'keeps the settings when -ChangeSettings is cancelled' {
            Copy-Item $src -Destination $app -Recurse
            [IO.File]::WriteAllBytes("$app\Src\config.json", $files['Src/config.json'])
            $before = Get-Content "$app\settings.json" -Raw
            Invoke-WithWindow { Invoke-Install -ChangeSettings } 'ביטול' | Should -Be 1
            Get-Content "$app\settings.json" -Raw | Should -Be $before
            Should -Invoke Register-ScheduledTask -Times 0
        }

        It 'installs also when the choices cannot be read' {
            Set-Content "$app\settings.json" 'not json'
            Invoke-Install -Silent | Should -Be 0
            Get-InstallLog | Should -Match 'Not all of the installed choices could be read'
            Read-WpeKey "$app\key.dat" | Should -Be $key
        }
    }

    Context 'the wizard' {
        It 'installs with the choices made in it' {
            New-Item -ItemType Directory -Path "$env:TEMP\wallpaper_rotation_images" | Out-Null
            $bitmap = [Drawing.Bitmap]::new(300, 200)
            $bitmap.Save("$env:TEMP\wallpaper_rotation_images\wallpaper.png", [Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()

            $steps = 'הבא', 'הקודם', 'הבא', {
                param($form)
                if (-not (Find-Control $form 'הקודם')) { return }   # the page is not ready yet
                $box = Find-TextBox $form
                $box.Text | Should -Be '04:15'
                $box.Text = '99'
                Find-Control $form 'התקנה' | Should -BeNullOrEmpty -Because 'the time is not valid'
                $box.Text = '06:45'
                $true
            }, 'רקע שולחן העבודה', {
                param($form)
                Find-Control $form 'התקנה' | Should -BeNullOrEmpty -Because 'no place is chosen'
                $true
            }, 'מסך הנעילה', 'רקע שולחן העבודה', 'התקנה', {
                param($form)
                $form.Close()   # refused while it installs
                $form.Visible
            }, 'סיום'
            Invoke-WithWindow { Invoke-Install } $steps | Should -Be 0

            $targets = (Get-Content "$app\settings.json" -Raw | ConvertFrom-Json).targets
            $targets.desktop | Should -BeTrue
            $targets.lockScreen | Should -BeTrue
            Get-InstallLog | Should -Match 'Time 06:45'
        }

        It 'installs nothing when it is cancelled' {
            Invoke-WithWindow { Invoke-Install } 'ביטול' | Should -Be 1
            Test-Path $app | Should -BeFalse
            Get-InstallLog | Should -Match 'The installer was closed'
        }

        It 'asks before it replaces what is installed' {
            New-Item -ItemType Directory -Path $countdown | Out-Null
            $asked = { param($form) [bool](Find-Control $form 'רקע מתחלף לאחור') }

            Invoke-WithWindow { Invoke-Install } $asked, 'ביטול' | Should -Be 1
            Test-Path $countdown | Should -BeTrue
            Test-Path $app | Should -BeFalse

            Invoke-WithWindow { Invoke-Install } $asked, 'החלפה', 'הבא', 'התקנה', 'סיום' | Should -Be 0
            Test-Path $countdown | Should -BeFalse
            Test-Path "$app\Src" | Should -BeTrue
        }

        It 'shows why it cannot start' {
            Set-WebFile @{}
            Invoke-WithWindow { Invoke-Install } { param($form) [bool](Find-Control $form 'ההתקנה נכשלה') }, 'סגירה' | Should -Be 1
        }

        It 'shows why the installation failed' {
            $task.Result = 5
            $steps = 'הבא', 'התקנה', { param($form) [bool](Find-Control $form 'The first wallpaper update failed (code 5).') }, 'סגירה'
            Invoke-WithWindow { Invoke-Install } $steps | Should -Be 1
        }

        It 'requires a valid e-mail address, and keeps it for the first update' {
            Set-Repository (New-Files -FormOwner $user)
            $typeEmail = {
                param($form)
                if (-not (Find-Control $form 'הזינו כתובת מייל תקינה שלכם להשלמת ההתקנה') -or -not (Find-Control $form 'הקודם')) { return }   # the page is not ready yet
                $box = Find-TextBox $form
                foreach ($text in '', 'dana', 'dana@example', 'da na@example.com', 'דנה@example.com') {
                    $box.Text = $text
                    Find-Control $form 'התקנה' | Should -BeNullOrEmpty -Because "'$text' is not an address"
                }
                $box.Text = ' dana@example.com '
                $true
            }
            Invoke-WithWindow { Invoke-Install } 'הבא', 'הבא', $typeEmail, 'הקודם', 'הבא', $typeEmail, 'התקנה', 'סיום' | Should -Be 0
            Get-Content "$app\email.txt" | Should -Be 'dana@example.com'
            Get-InstallLog | Should -Not -Match 'dana'
        }

        It 'asks for no e-mail address when the form is of another owner, as in a fork' {
            Set-Repository (New-Files -FormOwner "not-$user")
            Invoke-WithWindow { Invoke-Install } 'הבא', 'התקנה', 'סיום' | Should -Be 0
            Test-Path "$app\email.txt" | Should -BeFalse
        }

        It 'asks for the key of encrypted pictures, and checks it' {
            $files = New-Files -Subfolders $true
            $files['backgrounds/summer/1.jpg.enc'] = Protect-WpeBytes ([byte[]](1, 2, 3)) $key
            Set-Repository $files

            $steps = 'הבא', 'הבא', 'הקודם', 'הבא',
                { param($form) if (Find-Control $form 'הקודם') { (Find-TextBox $form).Text = 'wrong'; $true } }, 'התקנה',
                { param($form) [bool](Find-Control $form 'הקוד שגוי, נסו שוב.') },
                { param($form) (Find-TextBox $form).Text = $key; $true }, 'התקנה', 'סיום'
            Invoke-WithWindow { Invoke-Install } $steps | Should -Be 0
            Read-WpeKey "$app\key.dat" | Should -Be $key
        }
    }
}
