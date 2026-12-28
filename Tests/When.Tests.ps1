BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/When.psm1" -Force

    function Get-Match([string]$Calendar, [string]$When, [string]$Date) {
        Get-WhenMatch (ConvertTo-When $When $Calendar) ([datetime]$Date)
    }
}

Describe 'ConvertTo-When' {
    It 'reads the date <Text> (<Calendar>)' -TestCases @(
        @{ Text = '*'; Calendar = 'hebrew' }
        @{ Text = '* * * *'; Calendar = 'gregorian' }
        @{ Text = '1,30'; Calendar = 'hebrew'; Day = 1, 30 }
        @{ Text = 'א,ל'; Calendar = 'hebrew'; Day = 1, 30 }
        @{ Text = '10 Tishrei'; Calendar = 'hebrew'; Day = 10; Month = 1 }
        @{ Text = 'ט״ו שבט'; Calendar = 'hebrew'; Day = 15; Month = 5 }
        @{ Text = "14 אדר_א'"; Calendar = 'hebrew'; Day = 14; Month = 6 }
        @{ Text = '14 Adar_I'; Calendar = 'hebrew'; Day = 14; Month = 6 }
        @{ Text = '14 Adar'; Calendar = 'hebrew'; Day = 14; Month = 7 }
        @{ Text = 'א-י,טו,טז,יז,כט'; Calendar = 'hebrew'; Day = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 16, 17, 29 }
        @{ Text = '* * תש״צ,ת״ת'; Calendar = 'hebrew'; Year = 5790, 5800 }
        @{ Text = '31 Jan-Apr'; Calendar = 'gregorian'; Day = 31; Month = 1..4 }
        @{ Text = '29 feb'; Calendar = 'gregorian'; Day = 29; Month = 2 }
        @{ Text = '10 Tishrei 5787'; Calendar = 'hebrew'; Day = 10; Month = 1; Year = 5787 }
        @{ Text = 'י תשרי תשפ״ז'; Calendar = 'hebrew'; Day = 10; Month = 1; Year = 5787 }
        @{ Text = '* * 5787-5789,5795'; Calendar = 'hebrew'; Year = 5787, 5788, 5789, 5795 }
        @{ Text = '* * * שבת'; Calendar = 'hebrew'; Weekday = 6 }
        @{ Text = '* * * א'; Calendar = 'hebrew'; Weekday = 0 }
        @{ Text = '  *  *  2027 Shabbat '; Calendar = 'gregorian'; Year = 2027; Weekday = 6 }
        @{ Text = '1-3,5 Elul-Tishrei * fri-sun'; Calendar = 'hebrew'; Day = 1, 2, 3, 5; Month = 1, 13; Weekday = 0, 5, 6 }
        @{ Text = ('* * * ' + [char]0x2018 + 'sun' + [char]0x2019 + [char]0x5BE + 'mon'); Calendar = 'hebrew'; Weekday = 0, 1 }
        @{ Text = '1-3,10-12,30 ניסן-סיוון,אלול 5787-5789,5795 א-ג,ה-ו,ש'; Calendar = 'hebrew'; Day = 1, 2, 3, 10, 11, 12, 30; Month = 8, 9, 10, 13; Weekday = 0, 1, 2, 4, 5, 6; Year = 5787, 5788, 5789, 5795 }
    ) {
        $expected = $_
        foreach ($form in $Text, "$Text +5", "$Text - $Text") {
            $when = (ConvertTo-When $form $Calendar).Terms[0]
            foreach ($field in 'Day', 'Month', 'Year', 'Weekday') {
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
        $terms[0].Start.Weekday | Should -Be 6
        $terms[1].Start.Day | Should -Be 1, 30
        $terms[2].Start.Year | Should -Be 5787
        $terms[2].End.Month | Should -Be 1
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
        @{ Text = '25 Kislev +386'; Calendar = 'hebrew' }
        @{ Text = '1'; Calendar = 'julian' }
        @{ Text = '25 Kislev +8 5787'; Calendar = 'hebrew' }
    ) {
        { ConvertTo-When $Text $Calendar } | Should -Throw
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
