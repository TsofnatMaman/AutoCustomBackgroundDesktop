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

    function New-Config($Rules, $Enabled = $null) {
        [pscustomobject]@{ schedule = ([pscustomobject]@{ enabled = $Enabled; rules = @($Rules) } | ConvertTo-Json -Depth 5 | ConvertFrom-Json) }
    }

    function Get-Match([string]$Calendar, [string]$When, [string]$Date) {
        Get-WhenMatch (ConvertTo-When $When $Calendar) $Calendar ([datetime]$Date)
    }
}

Describe 'ConvertTo-When' {
    It 'reads the date <Text> (<Calendar>)' -TestCases @(
        @{ Text = '*'; Calendar = 'hebrew' }
        @{ Text = '* * * *'; Calendar = 'gregorian' }
        @{ Text = '1,30'; Calendar = 'hebrew'; Days = 1, 30 }
        @{ Text = 'א,ל'; Calendar = 'hebrew'; Days = 1, 30 }
        @{ Text = '10 Tishrei'; Calendar = 'hebrew'; Days = 10; Months = 1 }
        @{ Text = 'ט״ו שבט'; Calendar = 'hebrew'; Days = 15; Months = 5 }
        @{ Text = "14 אדר_א'"; Calendar = 'hebrew'; Days = 14; Months = 6 }
        @{ Text = '14 Adar_I'; Calendar = 'hebrew'; Days = 14; Months = 6 }
        @{ Text = '14 Adar'; Calendar = 'hebrew'; Days = 14; Months = 7 }
        @{ Text = 'א-י,טו,טז,יז,כט'; Calendar = 'hebrew'; Days = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 16, 17, 29 }
        @{ Text = '* * תש״צ,ת״ת'; Calendar = 'hebrew'; Years = 5790, 5800 }
        @{ Text = '31 Jan-Apr'; Calendar = 'gregorian'; Days = 31; Months = 1..4 }
        @{ Text = '29 feb'; Calendar = 'gregorian'; Days = 29; Months = 2 }
        @{ Text = '10 Tishrei 5787'; Calendar = 'hebrew'; Days = 10; Months = 1; Years = 5787 }
        @{ Text = 'י תשרי תשפ״ז'; Calendar = 'hebrew'; Days = 10; Months = 1; Years = 5787 }
        @{ Text = '* * 5787-5789,5795'; Calendar = 'hebrew'; Years = 5787, 5788, 5789, 5795 }
        @{ Text = '* * * שבת'; Calendar = 'hebrew'; Weekdays = 6 }
        @{ Text = '* * * א'; Calendar = 'hebrew'; Weekdays = 0 }
        @{ Text = '  *  *  2027 Shabbat '; Calendar = 'gregorian'; Years = 2027; Weekdays = 6 }
        @{ Text = '1-3,5 Elul-Tishrei * fri-sun'; Calendar = 'hebrew'; Days = 1, 2, 3, 5; Months = 1, 13; Weekdays = 0, 5, 6 }
        @{ Text = ('* * * ' + [char]0x2018 + 'sun' + [char]0x2019 + [char]0x5BE + 'mon'); Calendar = 'hebrew'; Weekdays = 0, 1 }
        @{ Text = '1-3,10-12,30 ניסן-סיוון,אלול 5787-5789,5795 א-ג,ה-ו,ש'; Calendar = 'hebrew'; Days = 1, 2, 3, 10, 11, 12, 30; Months = 8, 9, 10, 13; Weekdays = 0, 1, 2, 4, 5, 6; Years = 5787, 5788, 5789, 5795 }
    ) {
        $expected = $_
        foreach ($form in $Text, "$Text +5", "$Text - $Text") {
            $when = (ConvertTo-When $form $Calendar).Terms[0]
            foreach ($field in 'Days', 'Months', 'Years', 'Weekdays') {
                $when.Start.$field | Should -Be $expected[$field] -Because "$field of $form"
                if ($when.End) { $when.End.$field | Should -Be $expected[$field] -Because "$field of the end of $form" }
            }
            $when.Length | Should -Be $(if ($form -like '*+5') { 5 } else { 1 })
            [bool]$when.End | Should -Be ($form -like '* - *')
        }
    }

    It 'reads the terms joined with "@"' {
        $terms = (ConvertTo-When '* * * שבת@1,30 @ 20 Av 5787 - 10 Tishrei @ 1 Elul +8' 'hebrew').Terms
        $terms | Should -HaveCount 4
        $terms[0].Start.Weekdays | Should -Be 6
        $terms[1].Start.Days | Should -Be 1, 30
        $terms[2].Start.Years | Should -Be 5787
        $terms[2].End.Months | Should -Be 1
        $terms[3].Length | Should -Be 8
    }

    It 'rejects <Text> (<Calendar>)' -TestCases @(
        @{ Text = ''; Calendar = 'hebrew' }
        @{ Text = '@'; Calendar = 'hebrew' }
        @{ Text = '1 @'; Calendar = 'hebrew' }
        @{ Text = '@ 1'; Calendar = 'hebrew' }
        @{ Text = '1 @@ * Elul'; Calendar = 'hebrew' }
        @{ Text = '1 @ * Elul @ soon'; Calendar = 'hebrew' }
        @{ Text = 'every Shabbat'; Calendar = 'hebrew' }
        @{ Text = '0'; Calendar = 'hebrew' }
        @{ Text = '31'; Calendar = 'hebrew' }
        @{ Text = '5-3'; Calendar = 'hebrew' }
        @{ Text = '1-2-3'; Calendar = 'hebrew' }
        @{ Text = '1,'; Calendar = 'hebrew' }
        @{ Text = '1,x'; Calendar = 'hebrew' }
        @{ Text = '-1'; Calendar = 'hebrew' }
        @{ Text = '30 Elul'; Calendar = 'hebrew' }
        @{ Text = '31 Apr'; Calendar = 'gregorian' }
        @{ Text = '1 Dec'; Calendar = 'hebrew' }
        @{ Text = '1 Tishrei'; Calendar = 'gregorian' }
        @{ Text = 'טו Dec'; Calendar = 'gregorian' }
        @{ Text = '1 1'; Calendar = 'gregorian' }
        @{ Text = '* * שבת'; Calendar = 'hebrew' }
        @{ Text = '* * ש'; Calendar = 'hebrew' }
        @{ Text = '* * א'; Calendar = 'hebrew' }
        @{ Text = '* * ראשון'; Calendar = 'hebrew' }
        @{ Text = '* * שני'; Calendar = 'hebrew' }
        @{ Text = '* * שלישי'; Calendar = 'hebrew' }
        @{ Text = '* * רביעי'; Calendar = 'hebrew' }
        @{ Text = '* * חמישי'; Calendar = 'hebrew' }
        @{ Text = '* * שישי'; Calendar = 'hebrew' }
        @{ Text = '* * ששי'; Calendar = 'hebrew' }
        @{ Text = 'אי'; Calendar = 'hebrew' }
        @{ Text = '* * 2027'; Calendar = 'hebrew' }
        @{ Text = '* * 5789-5787'; Calendar = 'hebrew' }
        @{ Text = '* * * 7'; Calendar = 'hebrew' }
        @{ Text = '* * * * *'; Calendar = 'hebrew' }
        @{ Text = '20 Av -'; Calendar = 'hebrew' }
        @{ Text = '- 20 Av'; Calendar = 'hebrew' }
        @{ Text = '20 Av - 30 Elul'; Calendar = 'hebrew' }
        @{ Text = '20 Av - 1 Elul - 2 Elul'; Calendar = 'hebrew' }
        @{ Text = '20 Av - 1 Elul +3'; Calendar = 'hebrew' }
        @{ Text = '10 Tishrei 5788 - 20 Av 5787'; Calendar = 'hebrew' }
        @{ Text = '+8'; Calendar = 'hebrew' }
        @{ Text = '25 Kislev +0'; Calendar = 'hebrew' }
        @{ Text = '25 Kislev +367'; Calendar = 'hebrew' }
        @{ Text = '25 Kislev +8 5787'; Calendar = 'hebrew' }
    ) {
        ConvertTo-When $Text $Calendar | Should -BeNullOrEmpty
    }
}

Describe 'Get-WhenMatch' {
    # Dates of the Hebrew calendar as published: Rosh Hashana 5787 was on 2026-09-12; Purim
    # was on 2025-03-14 (5785, not a leap year), and on 2024-03-24 (5784) and 2027-03-23
    # (5787) in Adar II of leap years. Kislev has 30 days in 5787, and 29 in 5784 and 5790.
    It 'gives <Date> as number <Place> of <Count> in <When> (<Calendar>)' -TestCases @(
        # One DATE
        @{ Calendar = 'hebrew'; When = '1 Tishrei'; Date = '2026-09-12'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '10 Tishrei 5787'; Date = '2026-09-21'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '14 Adar'; Date = '2025-03-14'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '14-15 Adar'; Date = '2027-03-24'; Place = 1; Count = 2 }
        @{ Calendar = 'hebrew'; When = '14 Adar'; Date = '2024-03-24'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '14 Adar_I'; Date = '2027-02-21'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '* Elul'; Date = '2026-08-14'; Place = 0; Count = 29 }
        @{ Calendar = 'hebrew'; When = '* Elul'; Date = '2026-09-11T23:59:00'; Place = 28; Count = 29 }
        @{ Calendar = 'hebrew'; When = '1-10 Av-Elul'; Date = '2026-08-14'; Place = 10; Count = 20 }
        @{ Calendar = 'hebrew'; When = '1-10 ניסן-סיוון 5787-5789'; Date = '2027-04-08'; Place = 0; Count = 30 }
        @{ Calendar = 'gregorian'; When = '29 Feb'; Date = '2028-02-29'; Place = 0; Count = 1 }
        @{ Calendar = 'gregorian'; When = '13 * * Friday'; Date = '2026-03-13'; Place = 1; Count = 3 }
        @{ Calendar = 'gregorian'; When = '*'; Date = '2026-12-31'; Place = 364; Count = 365 }
        # DATE - DATE
        @{ Calendar = 'hebrew'; When = '1 Av - 10 Elul'; Date = '2026-08-14'; Place = 30; Count = 40 }
        @{ Calendar = 'hebrew'; When = '1 Elul - 1 Tishrei'; Date = '2026-08-14'; Place = 0; Count = 30 }
        @{ Calendar = 'hebrew'; When = '1 Elul - 1 Tishrei'; Date = '2026-09-12'; Place = 29; Count = 30 }
        @{ Calendar = 'hebrew'; When = '1 Elul 5786 - 1 Tishrei 5787'; Date = '2026-09-12'; Place = 29; Count = 30 }
        @{ Calendar = 'hebrew'; When = '1 Elul 5786 - 1 Tishrei'; Date = '2026-09-12'; Place = 29; Count = 30 }
        @{ Calendar = 'hebrew'; When = '1 Elul - 1 Tishrei 5787'; Date = '2026-09-12'; Place = 29; Count = 30 }
        @{ Calendar = 'hebrew'; When = '15 Cheshvan - 30 Cheshvan'; Date = '2025-11-20'; Place = 14; Count = 15 }   # 29 days in 5786
        @{ Calendar = 'gregorian'; When = '20 Dec - 5 Jan'; Date = '2026-12-20'; Place = 0; Count = 17 }
        @{ Calendar = 'gregorian'; When = '20 Dec 2026 - 5 Jan 2027'; Date = '2027-01-05'; Place = 16; Count = 17 }
        @{ Calendar = 'gregorian'; When = '1 Jan 2026 - 31 Dec 2028'; Date = '2028-12-31'; Place = 1095; Count = 1096 }
        @{ Calendar = 'gregorian'; When = '1 Jan - 31 Dec'; Date = '2026-12-31'; Place = 364; Count = 365 }
        @{ Calendar = 'gregorian'; When = '1 - 10'; Date = '2026-02-10'; Place = 19; Count = 120 }                  # of every month
        @{ Calendar = 'gregorian'; When = '1 Jun-Aug - 10'; Date = '2026-07-01'; Place = 10; Count = 30 }
        @{ Calendar = 'gregorian'; When = '* Dec 2026 Fri - * * * Sun'; Date = '2026-12-06'; Place = 2; Count = 12 }
        # DATE +N
        @{ Calendar = 'hebrew'; When = '25 Kislev +8'; Date = '2026-12-05'; Place = 0; Count = 8 }
        @{ Calendar = 'hebrew'; When = '25 Kislev +8'; Date = '2026-12-12'; Place = 7; Count = 8 }
        @{ Calendar = 'hebrew'; When = '25 Kislev 5784 +8'; Date = '2023-12-15'; Place = 7; Count = 8 }
        @{ Calendar = 'hebrew'; When = '29 Elul +3'; Date = '2026-09-13'; Place = 2; Count = 3 }
        @{ Calendar = 'gregorian'; When = '1 * 2026 +3'; Date = '2026-02-03'; Place = 5; Count = 36 }
        @{ Calendar = 'gregorian'; When = '1,2 Jan +3'; Date = '2026-01-04'; Place = 3; Count = 4 }                 # overlapping
        # Several terms
        @{ Calendar = 'hebrew'; When = '1 @ 1 Elul 5787 - 30 Nisan 5788'; Date = '2027-09-03'; Place = 0; Count = 8 }
        @{ Calendar = 'hebrew'; When = '1 @ 1 Elul 5787 - 30 Nisan 5788'; Date = '2027-10-02'; Place = 1; Count = 8 }
        @{ Calendar = 'hebrew'; When = '1 Elul 5787 - 30 Nisan 5788 @ 1'; Date = '2027-10-02'; Place = 1; Count = 8 }
        @{ Calendar = 'hebrew'; When = '* * * שבת @ 20 אב - 10 תשרי'; Date = '2027-08-28'; Place = 0; Count = 7 }
        @{ Calendar = 'hebrew'; When = '* * * שבת @ 20 אב - 10 תשרי'; Date = '2027-10-09'; Place = 6; Count = 7 }
        @{ Calendar = 'hebrew'; When = '* * * שישי @ 25 כסלו +8'; Date = '2026-12-11'; Place = 0; Count = 1 }
        @{ Calendar = 'hebrew'; When = '* * * שישי +2 @ 1 Elul - 10 Tishrei @ * Tishrei'; Date = '2027-10-09'; Place = 2; Count = 3 }
        @{ Calendar = 'gregorian'; When = '1 Jan 2026 - 31 Dec 2028 @ 1 @ * * * Mon'; Date = '2027-02-01'; Place = 1; Count = 5 }
    ) {
        $match = Get-Match $Calendar $When $Date
        $match.Place | Should -Be $Place
        $match.Count | Should -Be $Count
    }

    It 'does not find <Date> in <When> (<Calendar>)' -TestCases @(
        @{ Calendar = 'hebrew'; When = '* Elul'; Date = '2026-08-13' }
        @{ Calendar = 'hebrew'; When = '* Elul'; Date = '2026-09-12' }
        @{ Calendar = 'hebrew'; When = '14 Adar'; Date = '2027-02-21' }      # 14 Adar I
        @{ Calendar = 'hebrew'; When = '14 Adar_I'; Date = '2025-03-14' }    # not a leap year
        @{ Calendar = 'hebrew'; When = '14 Adar_I +2'; Date = '2025-03-14' }
        @{ Calendar = 'hebrew'; When = '1 Shevat - 10 Adar_I'; Date = '2026-02-01' }   # no Adar I in 5786
        @{ Calendar = 'hebrew'; When = '15 Cheshvan - 30 Cheshvan'; Date = '2025-11-21' }
        @{ Calendar = 'hebrew'; When = '25 Kislev +8'; Date = '2026-12-13' }
        @{ Calendar = 'hebrew'; When = '25 Kislev +8'; Date = '2023-12-16' }
        @{ Calendar = 'hebrew'; When = '25 Kislev 5788 +8'; Date = '2026-12-05' }
        @{ Calendar = 'hebrew'; When = '1 Elul 5787 - 1 Tishrei 5788'; Date = '2026-09-12' }
        @{ Calendar = 'hebrew'; When = '1 Elul - 1 Tishrei 5788'; Date = '2026-09-12' }
        @{ Calendar = 'hebrew'; When = '* * 5786 Shabbat'; Date = '2026-12-26' }
        @{ Calendar = 'hebrew'; When = '1 @ 1 Elul 5787 - 30 Nisan 5788'; Date = '2026-08-14' }
        @{ Calendar = 'hebrew'; When = '1 @ 1 Elul 5787 - 30 Nisan 5788'; Date = '2027-09-04' }
        @{ Calendar = 'hebrew'; When = '* * * שבת @ 20 אב - 10 תשרי'; Date = '2027-10-16' }
        @{ Calendar = 'hebrew'; When = '10 Tishrei @ * Elul'; Date = '2026-09-21' }
        @{ Calendar = 'hebrew'; When = '*'; Date = '1500-01-01' }            # before the calendar's years
        @{ Calendar = 'gregorian'; When = '20 Dec - 5 Jan'; Date = '2027-01-06' }
        @{ Calendar = 'gregorian'; When = '20 Dec 2027 - 5 Jan 2028'; Date = '2027-01-03' }
        @{ Calendar = 'gregorian'; When = '1 Jan 2026 - 31 Dec 2028'; Date = '2029-01-01' }
        @{ Calendar = 'gregorian'; When = '29 Feb'; Date = '2027-03-01' }
        @{ Calendar = 'gregorian'; When = '13 * * Friday'; Date = '2026-12-13' }
        @{ Calendar = 'gregorian'; When = '13 * * Friday'; Date = '2026-11-20' }
    ) {
        Get-Match $Calendar $When $Date | Should -BeNullOrEmpty
    }

    It 'finds every Shabbat, and only it' {
        $found = 0..13 | ForEach-Object { ([datetime]'2026-12-20').AddDays($_) } | Where-Object { Get-Match hebrew '* * * שבת' $_ }
        $found | Should -Be ([datetime]'2026-12-26'), ([datetime]'2027-01-02')
    }

    It 'finds every Rosh Chodesh, of one day or two' {
        # 30 Tishrei and 1 Cheshvan 5787, then 30 Cheshvan and 1 Kislev.
        $found = 0..35 | ForEach-Object { ([datetime]'2026-10-08').AddDays($_) } | Where-Object { Get-Match hebrew '1,30' $_ }
        $found | Should -Be ([datetime]'2026-10-11'), ([datetime]'2026-10-12'), ([datetime]'2026-11-10'), ([datetime]'2026-11-11')
    }
}

Describe 'Get-RuleProblem' {
    It 'accepts a complete rule' {
        Get-RuleProblem (New-Rule hebrew '* Elul') | Should -BeNullOrEmpty
        Get-RuleProblem (New-Rule gregorian '1 Jan 2027' -Enabled $false -Rotation 'fromStart' -Name 'x' -IncludeSubfolders $true) | Should -BeNullOrEmpty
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
        Get-RuleProblem $rule | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-ScheduleProblems' {
    It 'finds nothing in no schedule, or a complete one' {
        Get-ScheduleProblems $null | Should -BeNullOrEmpty
        Get-ScheduleProblems (New-Config (New-Rule hebrew '* Elul')).schedule | Should -BeNullOrEmpty
        Get-ScheduleProblems (New-Config @()).schedule | Should -BeNullOrEmpty
    }

    It 'names the rule that is wrong' {
        $config = New-Config (New-Rule hebrew '* Elul'), (New-Rule hebrew 'x' -Name 'Broken')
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
        $script:elul = New-Rule hebrew '* Elul' 'backgrounds/elul' -Name 'Elul'
        $script:yomKippur = New-Rule hebrew '10 Tishrei' 'backgrounds/yom-kipur' -Name 'Yom Kippur'
    }

    It 'gives no folder without a schedule' {
        (Get-ScheduleFolder ([pscustomobject]@{}) ([datetime]'2026-09-01')).Dir | Should -BeNullOrEmpty
    }

    It 'gives the folder of the rule that covers the date' {
        $plan = Get-ScheduleFolder (New-Config $elul, $yomKippur) ([datetime]'2026-09-01')
        $plan.Dir | Should -Be 'backgrounds/elul'
        $plan.RuleName | Should -Be 'Elul'
        $plan.Place | Should -BeNullOrEmpty
    }

    It 'gives no folder when no rule covers the date' {
        (Get-ScheduleFolder (New-Config $elul, $yomKippur) ([datetime]'2026-10-15')).Dir | Should -BeNullOrEmpty
    }

    It 'prefers the rule with the fewest dates, whatever the order' {
        $wide = New-Rule hebrew '* Tishrei' 'backgrounds/month' -Name 'Month'
        (Get-ScheduleFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-ScheduleFolder (New-Config $yomKippur, $wide) ([datetime]'2026-09-21')).Dir | Should -Be 'backgrounds/yom-kipur'
        (Get-ScheduleFolder (New-Config $wide, $yomKippur) ([datetime]'2026-09-22')).Dir | Should -Be 'backgrounds/month'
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
        (Get-ScheduleFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
        [array]::Reverse($rules)
        (Get-ScheduleFolder (New-Config $rules) ([datetime]$Date)).Dir | Should -Be $Winner
    }

    It 'prefers a rule for one year to the same rule for every year' {
        $always = New-Rule hebrew '* * * שבת' 'always'
        $once = New-Rule hebrew '* * 5787 שבת' 'once'
        (Get-ScheduleFolder (New-Config $always, $once) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
        (Get-ScheduleFolder (New-Config $once, $always) ([datetime]'2026-12-26')).Dir | Should -Be 'once'
    }

    It 'prefers <Once> to the same period for every year' -TestCases @(
        @{ Once = '20 Av 5787 - 10 Tishrei 5788' }
        @{ Once = '20 Av 5787 - 10 Tishrei' }
        @{ Once = '20 Av - 10 Tishrei 5788' }
    ) {
        $config = New-Config (New-Rule hebrew '20 Av - 10 Tishrei' 'always'), (New-Rule hebrew $Once 'once')
        foreach ($date in '2027-08-23', '2027-10-11') { (Get-ScheduleFolder $config ([datetime]$date)).Dir | Should -Be 'once' }   # both ends
        foreach ($date in '2026-08-10', '2026-09-21', '2028-08-20') { (Get-ScheduleFolder $config ([datetime]$date)).Dir | Should -Be 'always' }
    }

    It 'shows the next picture on each date of the rule with fromStart' {
        $names = 1..7 | ForEach-Object { "$_.jpg" }
        $rule = New-Rule hebrew '* * * שבת' -Rotation 'fromStart'
        $shown = 0..8 | ForEach-Object {
            $day = ([datetime]'2026-09-12').AddDays(7 * $_)   # 1 Tishrei 5787, a Shabbat
            Select-DailyImage $names $day (Get-ScheduleFolder (New-Config $rule) $day).Place
        }
        $shown | Should -Be '1.jpg', '2.jpg', '3.jpg', '4.jpg', '5.jpg', '6.jpg', '7.jpg', '1.jpg', '2.jpg'
    }

    It 'compares rules of different calendars by their number of dates' {
        $hebrew = New-Rule hebrew '* Elul' 'backgrounds/elul'
        $gregorian = New-Rule gregorian '1-2 Sep' 'backgrounds/sept'
        (Get-ScheduleFolder (New-Config $hebrew, $gregorian) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/sept'
    }

    It 'takes the first rule when they have as many dates' {
        $first = New-Rule gregorian '1-2 Sep' 'backgrounds/first'
        $second = New-Rule gregorian '1-2 Sep' 'backgrounds/second'
        (Get-ScheduleFolder (New-Config $first, $second) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/first'
    }

    It 'gives the place of the date among those of the rule for fromStart' {
        $rule = New-Rule hebrew '* Elul' 'backgrounds/elul' -Rotation 'fromStart'
        $plan = Get-ScheduleFolder (New-Config $rule) ([datetime]'2026-09-01')
        $plan.Place | Should -Be 18
    }

    It 'passes on the includeSubfolders of the rule' {
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '* Elul' -IncludeSubfolders $true)) ([datetime]'2026-09-01')).Subfolders | Should -BeTrue
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '* Elul')) ([datetime]'2026-09-01')).Subfolders | Should -BeFalse
    }

    It 'skips a disabled rule, so the next one applies' {
        $off = New-Rule gregorian '1-2 Sep' 'backgrounds/sept' -Enabled $false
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
        $broken = New-Rule hebrew 'x' 'backgrounds/broken'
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
        (Get-ScheduleFolder (New-Config (New-Rule hebrew '* Elul' 'backgrounds\elul\')) ([datetime]'2026-09-01')).Dir | Should -Be 'backgrounds/elul'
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
        $rule = New-Rule hebrew '25 Kislev +8' 'backgrounds/chanukah' -Rotation 'fromStart'
        $shown = 0..7 | ForEach-Object {
            $plan = Get-ScheduleFolder (New-Config $rule) $start.AddDays($_)
            Select-DailyImage $names $start.AddDays($_) $plan.Place
        }
        $shown | Should -Be (1..8 | ForEach-Object { "$_.png" })
    }
}
