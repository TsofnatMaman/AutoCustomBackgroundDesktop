# Choosing the day's picture folder from the "schedule" of config.json: rules that map
# Hebrew or Gregorian dates to a folder. A rule's dates are its "when", an expression in
# the manner of cron, made of terms:
#
#   DATE            "10 Tishrei", "1,30", "* אלול * שבת", "1-3,10-12 Nisan-Sivan,Elul 5787-5789"
#   DATE - DATE     "20 Av 5787 - 10 Tishrei 5788"   (a period, both ends included)
#   DATE +N         "25 Kislev +8"                   (N days from the date)
#
# Terms are joined with "@", and a date must be in all of them: "* * * שבת @ 20 Av - 10
# Tishrei" is every Shabbat of that period.
#
# DATE is "DD MM YYYY WD": day of the month, month, year, weekday. Parts can be left out from
# its end. Each is "*" (all, as when it is left out), a value, a range X-Y, or a list of
# values and ranges with commas. Months and weekdays are names.
#
# The most specific rule that holds today wins, the one with the fewest days a year; with
# none, the caller uses github.imageDir.
#
# The Hebrew calendar is the one built into .NET (System.Globalization.HebrewCalendar,
# years 5343 to 6000): no library and no network. The day changes at midnight, not at
# sunset.

# Get-SafeImageDir checks a rule's folder.
Import-Module "$PSScriptRoot/Config.psm1"

# The fields of a rule and of the schedule. All of them must be present, with null where
# they are not needed, so a misspelled name is an error instead of being ignored.
$script:RuleFields = 'name', 'enabled', 'calendar', 'when', 'dir', 'includeSubfolders', 'rotation'
$script:ScheduleFields = 'enabled', 'rules'

$script:Calendars = @{
    hebrew    = [Globalization.HebrewCalendar]::new()
    gregorian = [Globalization.GregorianCalendar]::new()
}

# The names of the months. A Hebrew month's number is its place in the year, with Adar I (6)
# and Adar (7, Adar II in a leap year) apart: .NET numbers the months after Adar differently
# in leap years.
$script:Months = @{
    hebrew    = @{
        'tishrei' = 1; 'tishri' = 1; 'תשרי' = 1
        'cheshvan' = 2; 'heshvan' = 2; 'חשוון' = 2; 'חשון' = 2; 'מרחשוון' = 2; 'מרחשון' = 2
        'kislev' = 3; 'כסלו' = 3
        'tevet' = 4; 'טבת' = 4
        'shevat' = 5; 'שבט' = 5
        'adar_i' = 6; 'adar_1' = 6; 'אדר_א' = 6
        'adar' = 7; 'adar_ii' = 7; 'adar_2' = 7; 'אדר' = 7; 'אדר_ב' = 7
        'nisan' = 8; 'ניסן' = 8
        'iyar' = 9; 'אייר' = 9
        'sivan' = 10; 'סיוון' = 10; 'סיון' = 10
        'tammuz' = 11; 'tamuz' = 11; 'תמוז' = 11
        'av' = 12; 'אב' = 12; 'מנחם_אב' = 12
        'elul' = 13; 'אלול' = 13
    }
    gregorian = @{
        'january' = 1; 'jan' = 1; 'february' = 2; 'feb' = 2; 'march' = 3; 'mar' = 3; 'april' = 4; 'apr' = 4
        'may' = 5; 'june' = 6; 'jun' = 6; 'july' = 7; 'jul' = 7; 'august' = 8; 'aug' = 8
        'september' = 9; 'sep' = 9; 'october' = 10; 'oct' = 10; 'november' = 11; 'nov' = 11; 'december' = 12; 'dec' = 12
    }
}
$script:MonthDays = @{   # the most days each month can have
    hebrew    = 30, 30, 30, 29, 30, 30, 29, 30, 29, 30, 29, 30, 29
    gregorian = 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
}
$script:Weekdays = @{   # as in [DayOfWeek]
    'sunday' = 0; 'sun' = 0; 'ראשון' = 0; 'א' = 0
    'monday' = 1; 'mon' = 1; 'שני' = 1; 'ב' = 1
    'tuesday' = 2; 'tue' = 2; 'שלישי' = 2; 'ג' = 2
    'wednesday' = 3; 'wed' = 3; 'רביעי' = 3; 'ד' = 3
    'thursday' = 4; 'thu' = 4; 'חמישי' = 4; 'ה' = 4
    'friday' = 5; 'fri' = 5; 'שישי' = 5; 'ששי' = 5; 'ו' = 5
    'saturday' = 6; 'sat' = 6; 'shabbat' = 6; 'שבת' = 6; 'ש' = 6
}
$script:LetterValues = @{
    'א' = 1; 'ב' = 2; 'ג' = 3; 'ד' = 4; 'ה' = 5; 'ו' = 6; 'ז' = 7; 'ח' = 8; 'ט' = 9
    'י' = 10; 'כ' = 20; 'ל' = 30; 'מ' = 40; 'נ' = 50; 'ס' = 60; 'ע' = 70; 'פ' = 80; 'צ' = 90
    'ק' = 100; 'ר' = 200; 'ש' = 300; 'ת' = 400
}

function ConvertFrom-HebrewNumber([string]$Text) {
    # "טו" as 15, "תשפז" as 787, or $null when it is not a number in Hebrew letters, from the
    # hundreds to the units (so a word such as "שבת" is not one).
    if ($Text -notmatch '^ת{0,2}[קרש]?(?:טו|טז|[יכלמנסעפצ]?[א-ט]?)$') { return $null }
    return ($Text.ToCharArray() | ForEach-Object { $script:LetterValues["$_"] } | Measure-Object -Sum).Sum
}

function ConvertTo-FieldValue([string]$Text, [string]$Field, [string]$Calendar) {
    # One value of a field ("day", "month", "weekday" or "year") as its number, or $null.
    if ($Field -eq 'month') { return $script:Months[$Calendar][$Text] }
    if ($Field -eq 'weekday') { return $script:Weekdays[$Text] }

    if ($Text -match '^[0-9]{1,4}$') { $number = [int]$Text }
    elseif ($Calendar -ieq 'hebrew') {
        $number = ConvertFrom-HebrewNumber $Text
        # A year is written in letters without its thousands.
        if ($number -and $Field -eq 'year') { $number += 5000 }
    }
    else { return $null }
    $first, $last = if ($Field -eq 'day') { 1, ($script:MonthDays[$Calendar] | Measure-Object -Maximum).Maximum }
    elseif ($Calendar -ieq 'hebrew') { 5400, 6000 }   # from 5400, so "שני" (360) is not a year
    else { 1583, 9999 }
    if ($number -ge $first -and $number -le $last) { return $number }
    return $null
}

function ConvertTo-FieldValues([string]$Text, [string]$Field, [string]$Calendar) {
    # A whole field as the numbers it stands for: a value, a range "a-b", or several of them
    # with commas. $null when it is wrong. A range of months or weekdays may go round the
    # end (Elul-Tishrei, Friday-Sunday).
    $values = [Collections.Generic.List[int]]::new()
    foreach ($part in $Text -split ',') {
        $ends = @($part -split '-' | ForEach-Object { ConvertTo-FieldValue $_ $Field $Calendar })
        if ($ends.Count -gt 2 -or $ends -contains $null) { return $null }
        $from = $ends[0]
        $to = $ends[-1]
        if ($from -le $to) { $range = $from..$to }
        elseif ($Field -eq 'month') { $range = @($from..$script:MonthDays[$Calendar].Count) + @(1..$to) }
        elseif ($Field -eq 'weekday') { $range = @($from..6) + @(0..$to) }
        else { return $null }
        $values.AddRange([int[]]$range)
    }
    return @($values | Sort-Object -Unique)
}

function ConvertTo-DatePattern([string[]]$Parts, [string]$Calendar) {
    # A DATE as the numbers each part stands for, $null for "*" or a part left out. $null when
    # it is wrong, or its months never have such a day.
    if ($Parts.Count -lt 1 -or $Parts.Count -gt 4) { return $null }
    $pattern = [pscustomobject]@{ Days = $null; Months = $null; Years = $null; Weekdays = $null }
    $names = 'Days', 'Months', 'Years', 'Weekdays'
    $fields = 'day', 'month', 'year', 'weekday'
    for ($i = 0; $i -lt $Parts.Count; $i++) {
        if ($Parts[$i] -eq '*') { continue }
        $values = ConvertTo-FieldValues $Parts[$i] $fields[$i] $Calendar
        if ($null -eq $values) { return $null }
        $pattern.($names[$i]) = @($values)
    }
    if ($pattern.Days -and $pattern.Months) {
        $most = ($pattern.Months | ForEach-Object { $script:MonthDays[$Calendar][$_ - 1] } | Measure-Object -Maximum).Maximum
        if ($pattern.Days[0] -gt $most) { return $null }
    }
    return $pattern
}

function ConvertTo-Term([string]$Text, [string]$Calendar) {
    # A term as @{ Start; End; Length }, or $null when it is wrong. Every date of Start begins
    # a stretch of days: up to the next date of End, or, when End is $null, Length days (1 for
    # a DATE alone).
    $parts = @($Text.Trim() -split '\s+')
    $end = $null
    $length = 1
    $dash = [array]::IndexOf($parts, '-')
    if ($dash -ge 0) {
        $end = ConvertTo-DatePattern @($parts | Select-Object -Skip ($dash + 1)) $Calendar
        if (-not $end) { return $null }
        $parts = @($parts | Select-Object -First $dash)
    }
    elseif ($parts[-1] -match '^\+([0-9]{1,3})$') {
        $length = [int]$Matches[1]
        if ($length -lt 1 -or $length -gt 366) { return $null }
        $parts = @($parts | Select-Object -SkipLast 1)
    }
    $start = ConvertTo-DatePattern $parts $Calendar
    if (-not $start) { return $null }
    if ($end -and $end.Years -and $start.Years -and $end.Years[-1] -lt $start.Years[0]) { return $null }
    return [pscustomobject]@{ Start = $start; End = $end; Length = $length }
}

function ConvertTo-When([string]$Text, [string]$Calendar) {
    # A "when" expression as @{ Terms }, or $null when one of its terms is wrong.

    # Quotes and geresh marks do not count, and a maqaf or an en dash is a hyphen.
    $clean = $Text -replace '["''\u00B4\u05F3\u05F4\u2018\u2019\u201C\u201D]' -replace '[\u05BE\u2013]', '-'
    $terms = @($clean -split '@' | ForEach-Object { ConvertTo-Term $_ $Calendar })
    if ($terms -contains $null) { return $null }
    return [pscustomobject]@{ Terms = $terms }
}

$script:YearDays = @{}
function Get-YearDays([string]$Calendar, [int]$Year) {
    # The days of a year of the calendar, in order, as @{ Date; Day; Month; Weekday; IsLast }
    # (IsLast: of its month). None for a year the calendar does not cover.
    $id = "$Calendar $Year"
    if (-not $script:YearDays.ContainsKey($id)) {
        $cal = $script:Calendars[$Calendar]
        $script:YearDays[$id] = @(
            try {
                $skipsAdarI = $Calendar -ieq 'hebrew' -and -not $cal.IsLeapYear($Year)
                for ($m = 1; $m -le $cal.GetMonthsInYear($Year); $m++) {
                    $month = if ($skipsAdarI -and $m -ge 6) { $m + 1 } else { $m }
                    $first = $cal.ToDateTime($Year, $m, 1, 0, 0, 0, 0)
                    $count = $cal.GetDaysInMonth($Year, $m)
                    for ($d = 1; $d -le $count; $d++) {
                        $date = $first.AddDays($d - 1)
                        [pscustomobject]@{ Date = $date; Day = $d; Month = $month; Weekday = [int]$date.DayOfWeek; IsLast = $d -eq $count }
                    }
                }
            }
            catch [ArgumentOutOfRangeException] { }
        )
    }
    return $script:YearDays[$id]
}

function Get-PatternDates($Pattern, [string]$Calendar, [int]$Year, [switch]$AsEnd) {
    # The dates of a DATE in a year, in order: all its parts must match (cron itself takes
    # either the day or the weekday). As the end of a period, a day that a short month does
    # not have (30 Cheshvan, 29 Feb) is the last one of that month.
    if ($Pattern.Years -and $Pattern.Years -notcontains $Year) { return }
    foreach ($day in Get-YearDays $Calendar $Year) {
        if ((-not $Pattern.Days -or $Pattern.Days -contains $day.Day -or ($AsEnd -and $day.IsLast -and $Pattern.Days[-1] -gt $day.Day)) -and
            (-not $Pattern.Months -or $Pattern.Months -contains $day.Month) -and
            ($null -eq $Pattern.Weekdays -or $Pattern.Weekdays -contains $day.Weekday)) { $day.Date }
    }
}

function Get-TermDates($Term, [string]$Calendar, [int]$Year) {
    # The dates of the stretches that start in the year, in order and each of them once. They
    # may go on into the next years.
    $starts = @(Get-PatternDates $Term.Start $Calendar $Year)
    if (-not $starts) { return }

    $ends = [Collections.Generic.List[datetime]]::new()
    if ($Term.End) {
        $endYears = if ($Term.End.Years) { $Term.End.Years | Where-Object { $_ -ge $Year } } else { $Year..($Year + 2) }
        foreach ($endYear in $endYears) {
            foreach ($date in Get-PatternDates $Term.End $Calendar $endYear -AsEnd) { $ends.Add($date) }
            if ($ends.Count -and $ends[$ends.Count - 1] -ge $starts[-1]) { break }
        }
    }
    # Only a period with a year at both ends can be longer than a year.
    $mostDays = if ($Term.End -and $Term.End.Years -and $Term.Start.Years) { [int]::MaxValue } else { 385 }

    $next = $starts[0]
    $at = 0
    foreach ($start in $starts) {
        if ($Term.End) {
            while ($at -lt $ends.Count -and $ends[$at] -lt $start) { $at++ }
            if ($at -eq $ends.Count) { return }
            $end = $ends[$at]
            if (($end - $start).Days -ge $mostDays) { continue }
        }
        else { $end = $start.AddDays($Term.Length - 1) }
        if ($next -lt $start) { $next = $start }
        for (; $next -le $end; $next = $next.AddDays(1)) { $next }
    }
}

function Get-StartYears($Term, [int]$From, [int]$To) {
    # The years, latest first, in which a stretch that has days in the years From to To can
    # start. Without a year of its own it is at most a year long, so it can start one before.
    if ($Term.Start.Years) { return $Term.Start.Years | Where-Object { $_ -le $To } | Sort-Object -Descending }
    return $To..($From - 1)
}

function Get-WhenMatch($When, [string]$Calendar, [datetime]$Date) {
    # The date's place, from 0, among the dates of the expression in its year, and how many
    # they are, as @{ Place; Count }. $null when it is not one of them. A stretch that goes on
    # into another year belongs to the year it starts in.
    $cal = $script:Calendars[$Calendar]
    try { $year = $cal.GetYear($Date) }
    catch [ArgumentOutOfRangeException] { return $null }

    $found = @(foreach ($term in $When.Terms) {
        $match = $null
        foreach ($startYear in Get-StartYears $term $year $year) {
            $dates = [datetime[]]@(Get-TermDates $term $Calendar $startYear)
            if ($dates -contains $Date.Date) { $match = [pscustomobject]@{ Term = $term; Year = $startYear; Dates = $dates; Last = $dates[-1] }; break }
        }
        if (-not $match) { return $null }
        $match
    })

    # The term that starts in the earliest year and goes on the longest sets the year of the
    # expression; the other terms choose from its dates.
    $widest = $found | Sort-Object Year, @{ Expression = 'Last'; Descending = $true } | Select-Object -First 1
    $dates = $widest.Dates
    $firstYear = $cal.GetYear($dates[0])
    $lastYear = $cal.GetYear($dates[-1])
    foreach ($match in $found) {
        if ($match -eq $widest) { continue }
        $allowed = [Collections.Generic.HashSet[datetime]]::new()
        foreach ($startYear in Get-StartYears $match.Term $firstYear $lastYear) {
            foreach ($day in Get-TermDates $match.Term $Calendar $startYear) { [void]$allowed.Add($day) }
        }
        $dates = [datetime[]]@($dates | Where-Object { $allowed.Contains($_) })
    }
    return [pscustomobject]@{ Place = [array]::IndexOf($dates, $Date.Date); Count = $dates.Count }
}

function Get-RuleProblem($Rule) {
    # Why a rule cannot be used, or $null when it is fine. Every field must be there.
    if ($Rule -isnot [pscustomobject]) { return 'it is not an object' }
    $present = @($Rule.PSObject.Properties.Name)
    foreach ($field in $script:RuleFields) {
        if ($present -cnotcontains $field) { return "the field ""$field"" is missing (write null where it is not needed)" }
    }
    foreach ($field in $present) {
        if ($script:RuleFields -cnotcontains $field) { return "the field ""$field"" is not known" }
    }
    if ($null -ne $Rule.name -and $Rule.name -isnot [string]) { return '"name" must be text or null' }
    if ($null -ne $Rule.enabled -and $Rule.enabled -isnot [bool]) { return '"enabled" must be true, false or null' }
    if ($Rule.calendar -isnot [string] -or $Rule.calendar -inotin 'hebrew', 'gregorian') { return '"calendar" must be "hebrew" or "gregorian"' }
    if ($Rule.when -isnot [string] -or -not (ConvertTo-When $Rule.when $Rule.calendar)) {
        return """when"" is not a $($Rule.calendar) expression like ""10 Tishrei"", ""* * * Shabbat"", ""20 Av - 10 Tishrei"", ""25 Kislev +8"" or several of them with ""@"": $($Rule.when)"
    }
    if ($Rule.dir -isnot [string] -or -not (Get-SafeImageDir $Rule.dir)) { return """dir"" is not a folder inside the repository: $($Rule.dir)" }
    if ($Rule.includeSubfolders -isnot [bool]) { return '"includeSubfolders" must be true or false' }
    if ($null -ne $Rule.rotation -and ($Rule.rotation -isnot [string] -or $Rule.rotation -inotin 'global', 'fromStart')) { return '"rotation" must be "global", "fromStart" or null' }
    return $null
}

function Get-ScheduleProblems($Schedule) {
    # Everything wrong in a config's "schedule", one line each; none when it is fine or
    # absent. Used by the tests of the repository's own config.json.
    if ($null -eq $Schedule) { return @() }
    if ($Schedule -isnot [pscustomobject]) { return @('schedule is not an object') }
    $problems = [Collections.Generic.List[string]]::new()
    $present = @($Schedule.PSObject.Properties.Name)
    foreach ($field in $script:ScheduleFields) {
        if ($present -cnotcontains $field) { $problems.Add("schedule has no ""$field""") }
    }
    foreach ($field in $present) {
        if ($script:ScheduleFields -cnotcontains $field) { $problems.Add("schedule has an unknown field ""$field""") }
    }
    if ($null -ne $Schedule.enabled -and $Schedule.enabled -isnot [bool]) { $problems.Add('schedule "enabled" must be true, false or null') }
    if ($present -ccontains 'rules') {
        if ($Schedule.rules -isnot [array]) { $problems.Add('schedule "rules" must be a list') }
        else {
            $number = 0
            foreach ($rule in $Schedule.rules) {
                $number++
                $problem = Get-RuleProblem $rule
                if ($problem) { $problems.Add("rule $number$(if ($rule.name -is [string] -and $rule.name) { " ($($rule.name))" }): $problem") }
            }
        }
    }
    return @($problems)
}

function Get-ScheduleFolder($Config, [datetime]$Date) {
    # The folder the schedule picks for the date: @{ Dir; Subfolders; Place; RuleName; Notes }.
    # Dir is $null when the schedule is absent or off, or no rule applies: use
    # github.imageDir then. Place is the date's place among the rule's dates for the
    # "fromStart" rotation, else $null. Notes are lines to log: rules that were skipped
    # because they are invalid.
    $result = [pscustomobject]@{ Dir = $null; Subfolders = $false; Place = $null; RuleName = $null; Notes = @() }
    $schedule = $Config.schedule
    if ($null -eq $schedule -or $schedule.enabled -eq $false) { return $result }
    if ($schedule -isnot [pscustomobject] -or $schedule.rules -isnot [array]) {
        $result.Notes = @('The schedule is ignored: it is not an object with a list of "rules".')
        return $result
    }

    $notes = [Collections.Generic.List[string]]::new()
    $number = 0
    $matching = foreach ($rule in $schedule.rules) {
        $number++
        if ($rule -is [pscustomobject] -and $rule.enabled -eq $false) { continue }
        $problem = Get-RuleProblem $rule
        if ($problem) { $notes.Add("Schedule rule $number is skipped: $problem"); continue }
        $when = ConvertTo-When $rule.when $rule.calendar
        $match = Get-WhenMatch $when $rule.calendar $Date
        if ($match) {
            [pscustomobject]@{ Rule = $rule; Number = $number; Place = $match.Place; Count = $match.Count; EveryYear = -not ($when.Terms | Where-Object { $_.Start.Years -or $_.End.Years }) }
        }
    }
    $result.Notes = @($notes)

    # The most specific rule: the fewest dates a year, then one for certain years only, then
    # the first one listed.
    $best = $matching | Sort-Object Count, EveryYear, Number | Select-Object -First 1
    if ($best) {
        $rule = $best.Rule
        $result.Dir = Get-SafeImageDir $rule.dir
        $result.Subfolders = $rule.includeSubfolders
        $result.RuleName = if ($rule.name) { $rule.name } else { "rule $($best.Number)" }
        if ($rule.rotation -ieq 'fromStart') { $result.Place = $best.Place }
    }
    return $result
}

Export-ModuleMember -Function ConvertTo-When, Get-WhenMatch, Get-RuleProblem, Get-ScheduleProblems, Get-ScheduleFolder
