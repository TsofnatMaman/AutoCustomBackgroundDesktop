BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Config.psm1" -Force
    Import-Module "$PSScriptRoot/../Src/Modules/Schedule.psm1" -Force

    function New-Rule([string]$Calendar, [string]$From, [string]$To, [string]$Dir = 'backgrounds/event', $Year = $null,
        $Enabled = $null, $Rotation = $null, $Name = $null, $IncludeSubfolders = $false) {
        # All the fields, as a rule must have them. The way a config.json gives them.
        [pscustomobject]@{
            name = $Name; enabled = $Enabled; calendar = $Calendar; from = $From; to = $To
            year = $Year; dir = $Dir; includeSubfolders = $IncludeSubfolders; rotation = $Rotation
        } | ConvertTo-Json | ConvertFrom-Json
    }

    function New-WhenRule([string]$Calendar, [string]$When, [string]$Dir = 'backgrounds/event', $Year = $null, $Rotation = $null) {
        [pscustomobject]@{
            name = $null; enabled = $null; calendar = $Calendar; when = $When
            year = $Year; dir = $Dir; includeSubfolders = $false; rotation = $Rotation
        } | ConvertTo-Json | ConvertFrom-Json
    }

    function New-Config($Rules, $Enabled = $null) {
        [pscustomobject]@{ schedule = ([pscustomobject]@{ enabled = $Enabled; rules = @($Rules) } | ConvertTo-Json -Depth 5 | ConvertFrom-Json) }
    }
}

Describe 'ConvertTo-DayKey' {
    It 'reads <Text> (<Calendar>) as month <Rank>, day <Day>' -TestCases @(
        @{ Text = '10 Tishrei'; Calendar = 'hebrew'; Rank = 1; Day = 10 }
        @{ Text = '10 tishri'; Calendar = 'hebrew'; Rank = 1; Day = 10 }
        @{ Text = '7 Cheshvan'; Calendar = 'hebrew'; Rank = 2; Day = 7 }
        @{ Text = '1 Elul'; Calendar = 'hebrew'; Rank = 13; Day = 1 }
        @{ Text = '14 Adar I'; Calendar = 'hebrew'; Rank = 6; Day = 14 }
        @{ Text = '14 Adar'; Calendar = 'hebrew'; Rank = 7; Day = 14 }
        @{ Text = '14 Adar II'; Calendar = 'hebrew'; Rank = 7; Day = 14 }
        @{ Text = '10 תשרי'; Calendar = 'hebrew'; Rank = 1; Day = 10 }
        @{ Text = "14 אדר א'"; Calendar = 'hebrew'; Rank = 6; Day = 14 }
        @{ Text = '14 אדר ב׳'; Calendar = 'hebrew'; Rank = 7; Day = 14 }
        @{ Text = '4 Dec'; Calendar = 'gregorian'; Rank = 12; Day = 4 }
        @{ Text = '4 december'; Calendar = 'gregorian'; Rank = 12; Day = 4 }
        @{ Text = '29 Feb'; Calendar = 'gregorian'; Rank = 2; Day = 29 }
    ) {
        $key = ConvertTo-DayKey $Text $Calendar
        $key.Rank | Should -Be $Rank
        $key.Day | Should -Be $Day
    }

    It 'rejects <Text> (<Calendar>)' -TestCases @(
        @{ Text = 'Tishrei'; Calendar = 'hebrew' }
        @{ Text = '10 Octember'; Calendar = 'hebrew' }
        @{ Text = '31 Apr'; Calendar = 'gregorian' }
        @{ Text = '30 Elul'; Calendar = 'hebrew' }
        @{ Text = '0 Tishrei'; Calendar = 'hebrew' }
        @{ Text = '4 Dec'; Calendar = 'hebrew' }
        @{ Text = '10 Tishrei'; Calendar = 'gregorian' }
        @{ Text = '4 Dec'; Calendar = 'julian' }
    ) {
        ConvertTo-DayKey $Text $Calendar | Should -BeNullOrEmpty
    }
}

Describe 'ConvertTo-WhenKey' {
    It 'reads <Text> (<Calendar>)' -TestCases @(
        @{ Text = '1,30 * *'; Calendar = 'hebrew'; Days = @(1, 30); Ranks = 1..13; Weekdays = 0..6 }
        @{ Text = 'א,ל * *'; Calendar = 'hebrew'; Days = @(1, 30); Ranks = 1..13; Weekdays = 0..6 }
        @{ Text = '* * שבת'; Calendar = 'hebrew'; Days = 1..30; Ranks = 1..13; Weekdays = @(6) }
        @{ Text = '  *  *  Shabbat '; Calendar = 'gregorian'; Days = 1..31; Ranks = 1..12; Weekdays = @(6) }
        @{ Text = 'ט״ו שבט *'; Calendar = 'hebrew'; Days = @(15); Ranks = @(5); Weekdays = 0..6 }
        @{ Text = "כ-כה כסלו,טבת א'-ג'"; Calendar = 'hebrew'; Days = 20..25; Ranks = @(3, 4); Weekdays = 0..2 }
        @{ Text = "14 אדר_א' *"; Calendar = 'hebrew'; Days = @(14); Ranks = @(6); Weekdays = 0..6 }
        @{ Text = '14 Adar *'; Calendar = 'hebrew'; Days = @(14); Ranks = @(7); Weekdays = 0..6 }
        @{ Text = ('* * ' + [char]0x2018 + 'sun' + [char]0x2019 + [char]0x5BE + 'mon'); Calendar = 'hebrew'; Days = 1..30; Ranks = 1..13; Weekdays = @(0, 1) }
        @{ Text = '1-3,5 Elul-Tishrei fri-sun'; Calendar = 'hebrew'; Days = @(1, 2, 3, 5); Ranks = @(1, 13); Weekdays = @(0, 5, 6) }
        @{ Text = '13 * Friday'; Calendar = 'gregorian'; Days = @(13); Ranks = 1..12; Weekdays = @(5) }
        @{ Text = '31 Jan-Apr *'; Calendar = 'gregorian'; Days = @(31); Ranks = 1..4; Weekdays = 0..6 }
    ) {
        $key = ConvertTo-WhenKey $Text $Calendar
        $key.Days | Should -Be $Days
        $key.Ranks | Should -Be $Ranks
        $key.Weekdays | Should -Be $Weekdays
    }

    It 'rejects <Text> (<Calendar>)' -TestCases @(
        @{ Text = ''; Calendar = 'hebrew' }
        @{ Text = '* *'; Calendar = 'hebrew' }
        @{ Text = '* * * *'; Calendar = 'hebrew' }
        @{ Text = '0 * *'; Calendar = 'hebrew' }
        @{ Text = '31 * *'; Calendar = 'hebrew' }
        @{ Text = '5-3 * *'; Calendar = 'hebrew' }
        @{ Text = '1-2-3 * *'; Calendar = 'hebrew' }
        @{ Text = '1, * *'; Calendar = 'hebrew' }
        @{ Text = '1,x * *'; Calendar = 'hebrew' }
        @{ Text = '-1 * *'; Calendar = 'hebrew' }
        @{ Text = '30 Elul *'; Calendar = 'hebrew' }
        @{ Text = '31 Apr *'; Calendar = 'gregorian' }
        @{ Text = '1 Dec *'; Calendar = 'hebrew' }
        @{ Text = '1 1 *'; Calendar = 'gregorian' }
        @{ Text = '* * 7'; Calendar = 'hebrew' }
        @{ Text = '* * *'; Calendar = 'julian' }
    ) {
        ConvertTo-WhenKey $Text $Calendar | Should -BeNullOrEmpty
    }
}

Describe 'a "when" rule' {
    It 'finds every Rosh Chodesh, of one day or two' {
        $rule = New-WhenRule hebrew '1,30 * *'
        # 30 Tishrei and 1 Cheshvan 5787, then 1 Kislev.
        foreach ($date in '2026-10-11', '2026-10-12', '2026-11-11') { Get-RulePeriod $rule ([datetime]$date) | Should -Not -BeNullOrEmpty }
        foreach ($date in '2026-10-10', '2026-10-13') { Get-RulePeriod $rule ([datetime]$date) | Should -BeNullOrEmpty }
    }

    It 'finds every Shabbat, and only it' {
        $rule = New-WhenRule hebrew '* * שבת'
        $found = 0..13 | ForEach-Object { ([datetime]'2026-12-20').AddDays($_) } | Where-Object { Get-RulePeriod $rule $_ }
        $found | Should -Be ([datetime]'2026-12-26'), ([datetime]'2027-01-02')
    }

    It 'needs all three fields to match' {
        $rule = New-WhenRule gregorian '13 * Friday'
        Get-RulePeriod $rule ([datetime]'2026-11-13') | Should -Not -BeNullOrEmpty
        Get-RulePeriod $rule ([datetime]'2026-12-13') | Should -BeNullOrEmpty
        Get-RulePeriod $rule ([datetime]'2026-11-20') | Should -BeNullOrEmpty
    }

    It 'follows its "year"' {
        Get-RulePeriod (New-WhenRule hebrew '* * שבת' -Year 5787) ([datetime]'2026-12-26') | Should -Not -BeNullOrEmpty
        Get-RulePeriod (New-WhenRule hebrew '* * שבת' -Year 5786) ([datetime]'2026-12-26') | Should -BeNullOrEmpty
    }

    It 'loses to a more specific rule, whatever the order: <Winner> on <Date>' -TestCases @(
        @{ Date = '2026-12-26'; Winner = 'shabbat' }
        @{ Date = '2026-10-12'; Winner = 'rosh-chodesh' }
        @{ Date = '2026-10-10'; Winner = 'last-shabbat' }    # 29 Tishrei
        @{ Date = '2026-09-12'; Winner = 'rosh-hashana' }    # Shabbat, and 1 Tishrei
        @{ Date = '2026-08-22'; Winner = 'shabbat-elul' }    # inside Elul and a Shabbat
        @{ Date = '2026-08-23'; Winner = 'elul' }
        @{ Date = '2026-12-10'; Winner = 'chanukah' }        # also 30 Kislev
    ) {
        $rules = @(
            New-WhenRule hebrew '* * שבת' 'shabbat'
            New-WhenRule hebrew '1,30 * *' 'rosh-chodesh'
            New-WhenRule hebrew '23-29 * שבת' 'last-shabbat'
            New-WhenRule hebrew '* אלול שבת' 'shabbat-elul'
            New-Rule hebrew '1 Elul' '29 Elul' 'elul'
            New-Rule hebrew '1 Tishrei' '2 Tishrei' 'rosh-hashana'
            New-Rule hebrew '25 Kislev' '2 Tevet' 'chanukah'
        )
        (Get-ScheduleFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
        [array]::Reverse($rules)
        (Get-ScheduleFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
    }

    It 'prefers a rule for one year to the same rule for every year' {
        $always = New-WhenRule hebrew '* * שבת' 'always'
        $once = New-WhenRule hebrew '* * שבת' 'once' -Year 5787
        (Get-ScheduleFolder (New-Config $always, $once) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
        (Get-ScheduleFolder (New-Config $once, $always) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
    }

    It 'shows the next picture on each of its days with fromStart' {
        $names = 1..7 | ForEach-Object { "$_.jpg" }
        $rule = New-WhenRule hebrew '* * שבת' -Rotation 'fromStart'
        $shown = 0..8 | ForEach-Object {
            $day = ([datetime]'2026-09-12').AddDays(7 * $_)   # 1 Tishrei 5787, a Shabbat
            Select-DailyImage $names $day (Get-ScheduleFolder (New-Config $rule) $day).PeriodStart
        }
        $shown | Should -Be '1.jpg', '2.jpg', '3.jpg', '4.jpg', '5.jpg', '6.jpg', '7.jpg', '1.jpg', '2.jpg'
    }

    It 'has a problem when <Case>' -TestCases @(
        @{ Case = 'the expression is wrong'; Edit = { param($r) $r.when = 'every Shabbat' } }
        @{ Case = 'the expression is null'; Edit = { param($r) $r.when = $null } }
        @{ Case = 'it also has "from"'; Edit = { param($r) $r | Add-Member from '1 Elul' } }
        @{ Case = 'a field is missing'; Edit = { param($r) $r.PSObject.Properties.Remove('year') } }
    ) {
        $rule = New-WhenRule hebrew '* * שבת'
        Get-RuleProblem $rule | Should -BeNullOrEmpty
        & $Edit $rule
        Get-RuleProblem $rule | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-DateKey' {
    # Dates of the Hebrew calendar as published: Rosh Hashana 5787 was on 2026-09-12 and
    # Yom Kippur on 2026-09-21; Purim was on 2025-03-14 (5785, not a leap year) and on
    # 2027-03-23 (5787, a leap year, in Adar II) and on 2024-03-24 (5784, a leap year).
    It 'gives <Date> as <Year> month <Rank>, day <Day> in the Hebrew calendar' -TestCases @(
        @{ Date = '2026-09-12'; Year = 5787; Rank = 1; Day = 1 }
        @{ Date = '2026-09-21'; Year = 5787; Rank = 1; Day = 10 }
        @{ Date = '2025-03-14'; Year = 5785; Rank = 7; Day = 14 }
        @{ Date = '2027-03-23'; Year = 5787; Rank = 7; Day = 14 }
        @{ Date = '2024-03-24'; Year = 5784; Rank = 7; Day = 14 }
        @{ Date = '2024-02-24'; Year = 5784; Rank = 6; Day = 15 }
        @{ Date = '2026-09-11'; Year = 5786; Rank = 13; Day = 29 }
    ) {
        $key = Get-DateKey ([datetime]$Date) 'hebrew'
        $key.Year | Should -Be $Year
        $key.Rank | Should -Be $Rank
        $key.Day | Should -Be $Day
    }

    It 'gives the Gregorian month and day' {
        $key = Get-DateKey ([datetime]'2026-12-04') 'gregorian'
        $key.Rank | Should -Be 12
        $key.Day | Should -Be 4
        $key.Year | Should -Be 2026
    }
}

Describe 'Get-RulePeriod' {
    It 'finds the whole stretch around the date' {
        $period = Get-RulePeriod (New-Rule hebrew '1 Elul' '29 Elul') ([datetime]'2026-09-01')
        $period.Start | Should -Be ([datetime]'2026-08-14')
        $period.End | Should -Be ([datetime]'2026-09-11')
        $period.Length | Should -Be 29
    }

    It 'covers both ends' {
        $rule = New-Rule hebrew '1 Elul' '29 Elul'
        (Get-RulePeriod $rule ([datetime]'2026-08-14')).Length | Should -Be 29
        (Get-RulePeriod $rule ([datetime]'2026-09-11')).Length | Should -Be 29
        Get-RulePeriod $rule ([datetime]'2026-08-13') | Should -BeNullOrEmpty
        Get-RulePeriod $rule ([datetime]'2026-09-12') | Should -BeNullOrEmpty
    }

    It 'goes through the new year in the Gregorian calendar' {
        $rule = New-Rule gregorian '20 Dec' '5 Jan'
        foreach ($date in '2026-12-20', '2026-12-31', '2027-01-01', '2027-01-05') {
            $period = Get-RulePeriod $rule ([datetime]$date)
            $period.Start | Should -Be ([datetime]'2026-12-20')
            $period.End | Should -Be ([datetime]'2027-01-05')
            $period.Length | Should -Be 17
        }
        Get-RulePeriod $rule ([datetime]'2027-01-06') | Should -BeNullOrEmpty
    }

    It 'goes through the new year in the Hebrew calendar' {
        $rule = New-Rule hebrew '1 Elul' '1 Tishrei'
        (Get-RulePeriod $rule ([datetime]'2026-08-20')).Length | Should -Be 30
        (Get-RulePeriod $rule ([datetime]'2026-09-12')).Start | Should -Be ([datetime]'2026-08-14')
    }

    It 'covers one day' {
        $period = Get-RulePeriod (New-Rule hebrew '10 Tishrei' '10 Tishrei') ([datetime]'2026-09-21')
        $period.Length | Should -Be 1
        $period.Start | Should -Be $period.End
    }

    It 'keeps a year of the Hebrew calendar to the year the period starts in' {
        Get-RulePeriod (New-Rule hebrew '1 Elul' '1 Tishrei' -Year 5786) ([datetime]'2026-09-12') | Should -Not -BeNullOrEmpty
        Get-RulePeriod (New-Rule hebrew '1 Elul' '1 Tishrei' -Year 5787) ([datetime]'2026-09-12') | Should -BeNullOrEmpty
    }

    It 'keeps a Gregorian year to the year the period starts in' {
        Get-RulePeriod (New-Rule gregorian '20 Dec' '5 Jan' -Year 2026) ([datetime]'2027-01-03') | Should -Not -BeNullOrEmpty
        Get-RulePeriod (New-Rule gregorian '20 Dec' '5 Jan' -Year 2027) ([datetime]'2027-01-03') | Should -BeNullOrEmpty
    }

    It 'follows Adar of the year: Adar II in a leap year, the only Adar otherwise' {
        $purim = New-Rule hebrew '14 Adar' '15 Adar'
        (Get-RulePeriod $purim ([datetime]'2025-03-14')).Length | Should -Be 2   # 5785
        (Get-RulePeriod $purim ([datetime]'2027-03-23')).Length | Should -Be 2   # 5787, Adar II
        Get-RulePeriod $purim ([datetime]'2027-02-22') | Should -BeNullOrEmpty    # 14 Adar I
        (Get-RulePeriod (New-Rule hebrew '14 Adar I' '15 Adar I') ([datetime]'2027-02-22')).Length | Should -Be 2
        Get-RulePeriod (New-Rule hebrew '14 Adar I' '15 Adar I') ([datetime]'2025-02-14') | Should -BeNullOrEmpty
    }

    It 'matches a Gregorian leap day only in leap years' {
        $rule = New-Rule gregorian '29 Feb' '29 Feb'
        Get-RulePeriod $rule ([datetime]'2028-02-29') | Should -Not -BeNullOrEmpty
        Get-RulePeriod $rule ([datetime]'2027-03-01') | Should -BeNullOrEmpty
    }

    It 'does not run forever for a rule that covers the whole year' {
        $period = Get-RulePeriod (New-Rule gregorian '1 Jan' '31 Dec') ([datetime]'2026-06-15')
        $period.Length | Should -BeLessThan 900
    }
}

Describe 'Get-RuleProblem' {
    It 'accepts a complete rule' {
        Get-RuleProblem (New-Rule hebrew '1 Elul' '29 Elul') | Should -BeNullOrEmpty
        Get-RuleProblem (New-Rule gregorian '1 Jan' '1 Jan' -Year 2027 -Enabled $false -Rotation 'fromStart' -Name 'x' -IncludeSubfolders $true) | Should -BeNullOrEmpty
    }

    It 'rejects a rule where <Case>' -TestCases @(
        @{ Case = 'a field is missing'; Edit = { param($r) $r.PSObject.Properties.Remove('rotation') } }
        @{ Case = 'there is an unknown field'; Edit = { param($r) $r | Add-Member rotaton 'x' } }
        @{ Case = 'the calendar is unknown'; Edit = { param($r) $r.calendar = 'julian' } }
        @{ Case = 'from is not a date'; Edit = { param($r) $r.from = 'soon' } }
        @{ Case = 'to is null'; Edit = { param($r) $r.to = $null } }
        @{ Case = 'from is a Gregorian date in a Hebrew rule'; Edit = { param($r) $r.from = '4 Dec' } }
        @{ Case = 'the rotation is in Hebrew'; Edit = { param($r) $r.rotation = 'לפי סדר הימים' } }
        @{ Case = 'enabled is text'; Edit = { param($r) $r.enabled = 'yes' } }
        @{ Case = 'the year is text'; Edit = { param($r) $r.year = 'next' } }
        @{ Case = 'dir is null'; Edit = { param($r) $r.dir = $null } }
        @{ Case = 'dir leaves the repository'; Edit = { param($r) $r.dir = '../x' } }
        @{ Case = 'includeSubfolders is text'; Edit = { param($r) $r.includeSubfolders = 'yes' } }
        @{ Case = 'includeSubfolders is null'; Edit = { param($r) $r.includeSubfolders = $null } }
    ) {
        $rule = New-Rule hebrew '1 Elul' '29 Elul'
        & $Edit $rule
        Get-RuleProblem $rule | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-ScheduleProblems' {
    It 'finds nothing in no schedule, or a complete one' {
        Get-ScheduleProblems $null | Should -BeNullOrEmpty
        Get-ScheduleProblems (New-Config (New-Rule hebrew '1 Elul' '29 Elul')).schedule | Should -BeNullOrEmpty
        Get-ScheduleProblems (New-Config @()).schedule | Should -BeNullOrEmpty
    }

    It 'names the rule that is wrong' {
        $config = New-Config (New-Rule hebrew '1 Elul' '29 Elul'), (New-Rule hebrew 'x' '29 Elul' -Name 'Broken')
        @(Get-ScheduleProblems $config.schedule) | Should -HaveCount 1
        (Get-ScheduleProblems $config.schedule) | Should -Match '^rule 2 \(Broken\): '
    }

    It 'finds a schedule without its fields, or with another one' {
        Get-ScheduleProblems ([pscustomobject]@{ rules = @() }) | Should -Match '"enabled"'
        Get-ScheduleProblems ([pscustomobject]@{ enabled = $null }) | Should -Match '"rules"'
        Get-ScheduleProblems ([pscustomobject]@{ enabled = $null; rules = @(); extra = 1 }) | Should -Match '"extra"'
        Get-ScheduleProblems ([pscustomobject]@{ enabled = 'yes'; rules = @() }) | Should -Match 'enabled'
    }
}

Describe 'Get-ScheduleFolder' {
    BeforeAll {
        $script:elul = New-Rule hebrew '1 Elul' '29 Elul' 'backgrounds/elul' -Name 'Elul'
        $script:yomKippur = New-Rule hebrew '10 Tishrei' '10 Tishrei' 'backgrounds/yom-kipur' -Name 'Yom Kippur'
    }

    It 'gives no folder without a schedule' {
        (Get-ScheduleFolder ([pscustomobject]@{}) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
    }

    It 'gives the folder of the rule that covers the date' {
        $plan = Get-ScheduleFolder (New-Config $elul, $yomKippur) ([datetime]'2026-09-01')
        $plan.Dir | Should -Be 'backgrounds/elul'
        $plan.RuleName | Should -Be 'Elul'
        $plan.Rotation | Should -Be 'global'
        $plan.PeriodStart | Should -BeNullOrEmpty
    }

    It 'gives no folder when no rule covers the date' {
        (Get-ScheduleFolder (New-Config $elul, $yomKippur) ([datetime]'2026-10-15')).Dir | Should -BeNullOrEmpty
    }

    It 'prefers the narrowest period, whatever the order' {
        $wide = New-Rule hebrew '1 Tishrei' '30 Tishrei' 'backgrounds/month' -Name 'Month'
        (Get-ScheduleFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-ScheduleFolder (New-Config $yomKippur, $wide) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-ScheduleFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-22')).Dir | Should -Be 'backgrounds/month'
    }

    It 'compares periods of different calendars by their length in days' {
        $hebrew = New-Rule hebrew '1 Elul' '29 Elul' 'backgrounds/elul'
        $gregorian = New-Rule gregorian '1 Sep' '2 Sep' 'backgrounds/sept'
        (Get-ScheduleFolder (New-Config $hebrew, $gregorian) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/sept'
    }

    It 'takes the first rule when the periods are equally long' {
        $first = New-Rule gregorian '1 Sep' '2 Sep' 'backgrounds/first'
        $second = New-Rule gregorian '1 Sep' '2 Sep' 'backgrounds/second'
        (Get-ScheduleFolder (New-Config $first, $second) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/first'
    }

    It 'counts the rotation from the start of the period for fromStart' {
        $rule = New-Rule hebrew '1 Elul' '29 Elul' 'backgrounds/elul' -Rotation 'fromStart'
        $plan = Get-ScheduleFolder (New-Config $rule) ([datetime]'2026-09-01')
        $plan.Rotation | Should -Be 'fromStart'
        $plan.PeriodStart | Should -Be ([datetime]'2026-08-14')
    }

    It 'passes on the includeSubfolders of the rule' {
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '1 Elul' '29 Elul' -IncludeSubfolders $true)) ([datetime]'2026-09-01')).Subfolders | Should -BeTrue
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '1 Elul' '29 Elul')) ([datetime]'2026-09-01')).Subfolders | Should -BeFalse
    }

    It 'skips a disabled rule, so the next one applies' {
        $off = New-Rule gregorian '1 Sep' '2 Sep' 'backgrounds/sept' -Enabled $false
        (Get-ScheduleFolder (New-Config $elul, $off) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
        (Get-ScheduleFolder (New-Config $off) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
    }

    It 'treats enabled null as on' {
        (Get-ScheduleFolder (New-Config $elul) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
    }

    It 'gives no folder when the whole schedule is off' {
        (Get-ScheduleFolder (New-Config $elul -Enabled $false) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
        (Get-ScheduleFolder (New-Config $elul -Enabled $true) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
    }

    It 'skips a faulty rule and says so, the others still apply' {
        $broken = New-Rule hebrew 'x' 'y' 'backgrounds/broken'
        $plan = Get-ScheduleFolder (New-Config $broken, $elul) ([datetime]'2026-09-01')
        $plan.Dir | Should -Be 'backgrounds/elul'
        $plan.Notes | Should -HaveCount 1
        $plan.Notes | Should -Match 'rule 1 is skipped'
    }

    It 'ignores a schedule that is not a list of rules, and says so' {
        $plan = Get-ScheduleFolder ([pscustomobject]@{ schedule = [pscustomobject]@{ enabled = $true; rules = 'x' } }) ([datetime]'2026-09-01')
        $plan.Dir | Should -BeNullOrEmpty
        $plan.Notes | Should -HaveCount 1
    }

    It 'uses a folder of the rule only through Get-SafeImageDir' {
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '1 Elul' '29 Elul' 'backgrounds\elul\')) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
    }
}

Describe 'the repository config.json' {
    It 'has a valid schedule' {
        $config = Get-Content "$PSScriptRoot/../Src/config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        Get-ScheduleProblems $config.schedule | Should -BeNullOrEmpty
    }

    It 'has a valid example schedule in docs/schedule.example.json' {
        $example = Get-Content "$PSScriptRoot/../docs/schedule.example.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        Get-ScheduleProblems $example.schedule | Should -BeNullOrEmpty
        @($example.schedule.rules).Count | Should -BeGreaterThan 5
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
        $rule = New-Rule hebrew '25 Kislev' '2 Tevet' 'backgrounds/chanukah' -Rotation 'fromStart'
        $shown = 0..7 | ForEach-Object {
            $plan = Get-ScheduleFolder (New-Config $rule) $start.AddDays($_)
            Select-DailyImage $names $start.AddDays($_) $plan.PeriodStart
        }
        $shown | Should -Be (1..8 | ForEach-Object { "$_.png" })
    }
}
