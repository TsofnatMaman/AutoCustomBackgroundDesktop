BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Config.psm1" -Force
    Import-Module "$PSScriptRoot/../Src/Modules/Schedule.psm1" -Force

    function New-Rule([string]$Calendar, [string]$When, [string]$Dir = 'backgrounds/event',
        $Enabled = $null, $Rotation = $null, $Name = $null, $IncludeSubfolders = $false) {
        # All the fields, as a rule must have them. The way a config.json gives them.
        [pscustomobject]@{
            name = $Name; enabled = $Enabled; calendar = $Calendar; when = $When
            dir = $Dir; includeSubfolders = $IncludeSubfolders; rotation = $Rotation
        } | ConvertTo-Json | ConvertFrom-Json
    }

    function New-Config($Rules) {
        [pscustomobject]@{ schedule = ([pscustomobject]@{ rules = @($Rules) } | ConvertTo-Json -Depth 5 | ConvertFrom-Json) }
    }

    function Get-FirstFolder($Config, [datetime]$Date) {
        (Get-ScheduleFolders $Config $Date).Folders | Select-Object -First 1
    }
}

Describe 'ConvertTo-Rule' {
    It 'accepts a complete rule' {
        $rule = ConvertTo-Rule (New-Rule gregorian '1 Jan 2027' 'backgrounds\x\' -Enabled $false -Rotation 'fromStart' -Name 'x' -IncludeSubfolders $true)
        $rule.Name | Should -Be 'x'
        $rule.Dir | Should -Be 'backgrounds/x'
        $rule.Subfolders | Should -BeTrue
        $rule.FromStart | Should -BeTrue
    }

    It 'rejects a rule where <Case>' -TestCases @(
        @{ Case = 'a field is missing'; Edit = { param($r) $r.PSObject.Properties.Remove('rotation') } }
        @{ Case = 'there is an unknown field'; Edit = { param($r) $r | Add-Member rotaton 'x' } }
        @{ Case = 'the calendar is unknown'; Edit = { param($r) $r.calendar = 'julian' } }
        @{ Case = 'when is not an expression'; Edit = { param($r) $r.when = 'soon' } }
        @{ Case = 'when is null'; Edit = { param($r) $r.when = $null } }
        @{ Case = 'when is a Gregorian date in a Hebrew rule'; Edit = { param($r) $r.when = '4 Dec' } }
        @{ Case = 'the rotation is in Hebrew'; Edit = { param($r) $r.rotation = 'לפי סדר הימים' } }
        @{ Case = 'enabled is text'; Edit = { param($r) $r.enabled = 'yes' } }
        @{ Case = 'dir is null'; Edit = { param($r) $r.dir = $null } }
        @{ Case = 'dir leaves the repository'; Edit = { param($r) $r.dir = '../x' } }
        @{ Case = 'includeSubfolders is text'; Edit = { param($r) $r.includeSubfolders = 'yes' } }
        @{ Case = 'includeSubfolders is null'; Edit = { param($r) $r.includeSubfolders = $null } }
    ) {
        $rule = New-Rule hebrew '* Elul'
        & $Edit $rule
        { ConvertTo-Rule $rule } | Should -Throw
    }

    It 'says what is wrong' {
        { ConvertTo-Rule (New-Rule hebrew '10 Tishri5') } | Should -Throw '*"10 Tishri5"*"Tishri5" is not a month*'
        { ConvertTo-Rule (New-Rule hebrew '* Elul' '../x') } | Should -Throw '*"dir" must be a folder inside the repository*'
    }
}

Describe 'Test-Schedule' {
    It 'accepts a schedule with a rule that can be used, even next to a faulty one' {
        Test-Schedule (New-Config (New-Rule hebrew 'x'), (New-Rule hebrew '* * * *')) | Should -BeTrue
    }

    It 'rejects a config where <Case>' -TestCases @(
        @{ Case = 'there is no schedule'; Config = { [pscustomobject]@{} } }
        @{ Case = 'the schedule is not an object'; Config = { [pscustomobject]@{ schedule = 'daily' } } }
        @{ Case = 'there are no rules'; Config = { New-Config @() } }
        @{ Case = 'every rule is faulty'; Config = { New-Config (New-Rule hebrew 'x') } }
        @{ Case = 'every rule is off'; Config = { New-Config (New-Rule hebrew '* * * *' -Enabled $false) } }
    ) {
        Test-Schedule (& $Config) | Should -BeFalse
    }
}

Describe 'Get-ScheduleFolders' {
    BeforeAll {
        $script:elul = New-Rule hebrew '* Elul' 'backgrounds/elul' -Name 'Elul'
        $script:yomKippur = New-Rule hebrew '10 Tishrei' 'backgrounds/yom-kipur' -Name 'Yom Kippur'
    }

    It 'gives no folder without a schedule' {
        (Get-FirstFolder ([pscustomobject]@{}) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
    }

    It 'gives the folder of the rule that covers the date' {
        $plan = Get-FirstFolder (New-Config $elul, $yomKippur) ([datetime]'2026-09-01')
        $plan.Dir | Should -Be 'backgrounds/elul'
        $plan.Source | Should -Be 'schedule rule "Elul"'
        $plan.Place | Should -BeNullOrEmpty
    }

    It 'gives no folder when no rule covers the date' {
        (Get-FirstFolder (New-Config $elul, $yomKippur) ([datetime]'2026-10-15')).Dir | Should -BeNullOrEmpty
    }

    It 'gives the folders of all the rules that cover the date, the most specific first' {
        $rules = @(
            New-Rule hebrew '* * * שבת' 'shabbat'
            New-Rule hebrew '* אלול' 'elul'
            New-Rule hebrew '10 תשרי' 'yom-kipur'
            New-Rule hebrew '1,30' 'rosh-chodesh' -Rotation 'fromStart'
        )
        $folders = (Get-ScheduleFolders (New-Config $rules) ([datetime]'2025-08-24')).Folders   # 30 Av 5785, a Sunday
        $folders.Dir | Should -Be 'rosh-chodesh'
        $folders = (Get-ScheduleFolders (New-Config $rules) ([datetime]'2025-08-25')).Folders   # 1 Elul
        $folders.Dir | Should -Be 'rosh-chodesh', 'elul'
        $folders[0].Place | Should -Not -BeNullOrEmpty
        $folders[1].Place | Should -BeNullOrEmpty
        $folders[1].Source | Should -Be 'schedule rule 2'
    }

    It 'prefers the rule with the fewest dates, whatever the order' {
        $wide = New-Rule hebrew '* Tishrei' 'backgrounds/month' -Name 'Month'
        (Get-FirstFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-FirstFolder (New-Config $yomKippur, $wide) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-FirstFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-22')).Dir | Should -Be 'backgrounds/month'
    }

    It 'prefers the most specific rule, whatever the order: <Winner> on <Date>' -TestCases @(
        @{ Date = '2026-12-26'; Winner = 'shabbat' }
        @{ Date = '2026-10-12'; Winner = 'rosh-chodesh' }
        @{ Date = '2026-10-10'; Winner = 'last-shabbat' }    # 29 Tishrei
        @{ Date = '2026-09-12'; Winner = 'rosh-hashana' }    # Shabbat, and 1 Tishrei
        @{ Date = '2026-08-22'; Winner = 'shabbat-elul' }    # inside Elul and a Shabbat
        @{ Date = '2026-08-23'; Winner = 'elul' }
        @{ Date = '2026-12-10'; Winner = 'chanukah' }        # also 30 Kislev
    ) {
        $rules = @(
            New-Rule hebrew '* * * שבת' 'shabbat'
            New-Rule hebrew '1,30' 'rosh-chodesh'
            New-Rule hebrew '23-29 * * שבת' 'last-shabbat'
            New-Rule hebrew '* אלול * שבת' 'shabbat-elul'
            New-Rule hebrew '* אלול' 'elul'
            New-Rule hebrew '1-2 תשרי' 'rosh-hashana'
            New-Rule hebrew '25 כסלו +8' 'chanukah'
        )
        (Get-FirstFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
        [array]::Reverse($rules)
        (Get-FirstFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
    }

    It 'prefers a rule for one year to the same rule for every year' {
        $always = New-Rule hebrew '* * * שבת' 'always'
        $once = New-Rule hebrew '* * 5787 שבת' 'once'
        (Get-FirstFolder (New-Config $always, $once) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
        (Get-FirstFolder (New-Config $once, $always) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
    }

    It 'prefers <Once> to the same period for every year' -TestCases @(
        @{ Once = '20 Av 5787 - 10 Tishrei 5788' }
        @{ Once = '20 Av 5787 - 10 Tishrei' }
        @{ Once = '20 Av - 10 Tishrei 5788' }
    ) {
        $config = New-Config (New-Rule hebrew '20 Av - 10 Tishrei' 'always'), (New-Rule hebrew $Once 'once')
        foreach ($date in '2027-08-23', '2027-10-11') { (Get-FirstFolder $config ([datetime]$date)).Dir | Should -Be 'once' }   # both ends
        foreach ($date in '2026-08-10', '2026-09-21', '2028-08-20') { (Get-FirstFolder $config ([datetime]$date)).Dir | Should -Be 'always' }
    }

    It 'shows the next picture on each date of the rule with fromStart' {
        $names = 1..7 | ForEach-Object { "$_.jpg" }
        $rule = New-Rule hebrew '* * * שבת' -Rotation 'fromStart'
        $shown = 0..8 | ForEach-Object {
            $day = ([datetime]'2026-09-12').AddDays(7 * $_)   # 1 Tishrei 5787, a Shabbat
            Select-DailyImage $names $day (Get-FirstFolder (New-Config $rule) $day).Place
        }
        $shown | Should -Be '1.jpg', '2.jpg', '3.jpg', '4.jpg', '5.jpg', '6.jpg', '7.jpg', '1.jpg', '2.jpg'
    }

    It 'compares rules of different calendars by their number of dates' {
        $hebrew = New-Rule hebrew '* Elul' 'backgrounds/elul'
        $gregorian = New-Rule gregorian '1-2 Sep' 'backgrounds/sept'
        (Get-FirstFolder (New-Config $hebrew, $gregorian) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/sept'
    }

    It 'takes the first rule when they have as many dates' {
        $first = New-Rule gregorian '1-2 Sep' 'backgrounds/first'
        $second = New-Rule gregorian '1-2 Sep' 'backgrounds/second'
        (Get-FirstFolder (New-Config $first, $second) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/first'
    }

    It 'gives the place of the date among those of the rule for fromStart' {
        $rule = New-Rule hebrew '* Elul' 'backgrounds/elul' -Rotation 'fromStart'
        $plan = Get-FirstFolder (New-Config $rule) ([datetime]'2026-09-01')
        $plan.Place | Should -Be 18
    }

    It 'passes on the includeSubfolders of the rule' {
        (Get-FirstFolder (New-Config (New-Rule hebrew '* Elul' -IncludeSubfolders $true)) ([datetime]'2026-09-01')).Subfolders | Should -BeTrue
        (Get-FirstFolder (New-Config (New-Rule hebrew '* Elul')) ([datetime]'2026-09-01')).Subfolders | Should -BeFalse
    }

    It 'skips a disabled rule, so the next one applies' {
        $off = New-Rule gregorian '1-2 Sep' 'backgrounds/sept' -Enabled $false
        (Get-FirstFolder (New-Config $elul, $off) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
        (Get-FirstFolder (New-Config $off) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
    }

    It 'treats enabled null as on' {
        (Get-FirstFolder (New-Config $elul) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
    }

    It 'skips a faulty rule and says so, the others still apply' {
        $broken = New-Rule hebrew 'x' 'backgrounds/broken'
        $plan = Get-ScheduleFolders (New-Config $broken, $elul) ([datetime]'2026-09-01')
        $plan.Folders.Dir | Should -Be 'backgrounds/elul'
        $plan.Notes | Should -HaveCount 1
        $plan.Notes | Should -Match 'rule 1 is skipped'
    }

    It 'ignores a schedule that is not a list of rules, and says so' {
        $plan = Get-ScheduleFolders ([pscustomobject]@{ schedule = [pscustomobject]@{ rules = 'x' } }) ([datetime]'2026-09-01')
        $plan.Folders | Should -BeNullOrEmpty
        $plan.Notes | Should -HaveCount 1
    }

    It 'uses a folder of the rule only through Get-SafeImageDir' {
        (Get-FirstFolder (New-Config (New-Rule hebrew '* Elul' 'backgrounds\elul\')) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
    }
}

Describe 'the repository config.json' {
    It 'has a valid schedule' {
        $config = Get-Content "$PSScriptRoot/../Src/config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($rule in $config.schedule.rules) { { ConvertTo-Rule $rule } | Should -Not -Throw -Because $rule.name }
    }

    It 'ends with the general pictures on every day' {
        $config = Get-Content "$PSScriptRoot/../Src/config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($date in '2026-09-12', '2026-10-15', '2027-03-23', '2027-09-03') {
            $folder = (Get-ScheduleFolders $config ([datetime]$date)).Folders[-1]
            $folder.Dir | Should -Be 'backgrounds/default'
            $folder.Place | Should -BeNullOrEmpty
        }
        Get-ChildItem "$PSScriptRoot/../backgrounds/default" -File | Should -Not -BeNullOrEmpty
    }

    It 'shows Tisha B''Av on <Date>: <Shown>' -TestCases @(
        @{ Date = '2027-08-12'; Shown = $true }    # Thursday, 9 Av
        @{ Date = '2027-08-13'; Shown = $false }
        @{ Date = '2029-07-21'; Shown = $false }   # Shabbat, 9 Av
        @{ Date = '2029-07-22'; Shown = $true }    # Sunday, 10 Av
        @{ Date = '2029-07-23'; Shown = $false }
    ) {
        $config = Get-Content "$PSScriptRoot/../Src/config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        (Get-FirstFolder $config ([datetime]$Date)).Dir -eq 'backgrounds/tisha-beav' | Should -Be $Shown
    }
}

Describe 'the sample event folders' {
    BeforeAll {
        $script:repo = Resolve-Path "$PSScriptRoot/.."
        function Get-Pictures($Folder) {
            @(Get-ChildItem (Join-Path $repo $Folder) -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(jpe?g|png|bmp)$' })
        }
    }

    It 'has <Count> pictures in <Folder>' -TestCases @(
        @{ Folder = 'backgrounds/elul'; Count = 3 }
        @{ Folder = 'backgrounds/rosh-hashana'; Count = 2 }
        @{ Folder = 'backgrounds/zom-gedalia'; Count = 1 }
        @{ Folder = 'backgrounds/yom-kipur'; Count = 1 }
        @{ Folder = 'backgrounds/chanukah'; Count = 8 }
        @{ Folder = 'backgrounds/tu-bishvat'; Count = 1 }
        @{ Folder = 'backgrounds/purim'; Count = 2 }
        @{ Folder = 'backgrounds/aseret-yemei-teshuva'; Count = 0 }
        @{ Folder = 'backgrounds/sukkot'; Count = 0 }
    ) {
        (Get-Pictures $Folder).Count | Should -Be $Count
    }

    It 'gives Chanukah one picture a night from the start of the period' {
        $names = (Get-Pictures 'backgrounds/chanukah').Name
        $start = [datetime]'2026-12-05'   # 25 Kislev 5787
        $rule = New-Rule hebrew '25 Kislev +8' 'backgrounds/chanukah' -Rotation 'fromStart'
        $shown = 0..7 | ForEach-Object {
            $plan = Get-FirstFolder (New-Config $rule) $start.AddDays($_)
            Select-DailyImage $names $start.AddDays($_) $plan.Place
        }
        $shown | Should -Be (1..8 | ForEach-Object { "$_.png" })
    }
}
