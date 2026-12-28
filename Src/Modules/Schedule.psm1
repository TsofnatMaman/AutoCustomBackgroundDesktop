# Choosing the day's picture folder from the "schedule" of config.json: rules that map
# Hebrew or Gregorian dates to a folder. A rule's dates are its "when", an expression in
# the manner of cron:
#
#   DD MM WD [YYYY]        "1,30 * *", "* אלול שבת", "1-3,10-12 Nisan-Sivan,Elul * 5787-5789"
#   DD MM - DD MM [YYYY]   "20 Av - 10 Tishrei"   (a period, both ends included)
#   DD MM +N [YYYY]        "25 Kislev +8"         (N days from the date)
#
# In the first form, and in the year, a part is "*", a value, a range X-Y, or a list of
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
    # "טו" as 15, "תשפז" as 787, or $null when it is not a number in Hebrew letters.
    $sum = 0
    foreach ($letter in $Text.ToCharArray()) {
        $value = $script:LetterValues["$letter"]
        if (-not $value) { return $null }
        $sum += $value
    }
    return $sum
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
    $first, $last = if ($Field -eq 'year') { 1000, 9999 } else { 1, ($script:MonthDays[$Calendar] | Measure-Object -Maximum).Maximum }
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

function ConvertTo-DayKey([string]$Day, [string]$Month, [string]$Calendar) {
    # A day of the year as one number that sorts by date (month * 100 + day), or $null when
    # the month never has that day.
    $dayNumber = ConvertTo-FieldValue $Day 'day' $Calendar
    $monthNumber = ConvertTo-FieldValue $Month 'month' $Calendar
    if (-not $dayNumber -or -not $monthNumber -or $dayNumber -gt $script:MonthDays[$Calendar][$monthNumber - 1]) { return $null }
    return $monthNumber * 100 + $dayNumber
}

function ConvertTo-When([string]$Text, [string]$Calendar) {
    # A "when" expression as an object, or $null when it is wrong or no date can match it.
    # Days, Months, Weekdays and Years are lists of numbers, $null for "*". A period has From
    # and either To or Count instead of the first three.
    $when = [pscustomobject]@{ Days = $null; Months = $null; Weekdays = $null; Years = $null; From = $null; To = $null; Count = $null }

    # Quotes and geresh marks do not count, and a maqaf or an en dash is a hyphen.
    $clean = $Text -replace '["''\u00B4\u05F3\u05F4\u2018\u2019\u201C\u201D]' -replace '[\u05BE\u2013]', '-'
    $parts = @($clean.Trim() -split '\s+')
    if ($parts.Count -lt 3) { return $null }

    if ($parts[2] -eq '-') {
        if ($parts.Count -lt 5) { return $null }
        $when.From = ConvertTo-DayKey $parts[0] $parts[1] $Calendar
        $when.To = ConvertTo-DayKey $parts[3] $parts[4] $Calendar
        if (-not $when.From -or -not $when.To) { return $null }
        $yearAt = 5
    }
    elseif ($parts[2] -match '^\+([0-9]{1,3})$') {
        $when.Count = [int]$Matches[1]
        $when.From = ConvertTo-DayKey $parts[0] $parts[1] $Calendar
        if (-not $when.From -or $when.Count -lt 1 -or $when.Count -gt 366) { return $null }
        $yearAt = 3
    }
    else {
        $fields = [ordered]@{ Days = 'day'; Months = 'month'; Weekdays = 'weekday' }
        $at = 0
        foreach ($name in $fields.Keys) {
            $part = $parts[$at++]
            if ($part -eq '*') { continue }
            $when.$name = ConvertTo-FieldValues $part $fields[$name] $Calendar
            if ($null -eq $when.$name) { return $null }
        }
        if ($when.Days -and $when.Months) {
            $most = ($when.Months | ForEach-Object { $script:MonthDays[$Calendar][$_ - 1] } | Measure-Object -Maximum).Maximum
            if (@($when.Days)[0] -gt $most) { return $null }
        }
        $yearAt = 3
    }

    if ($parts.Count -gt $yearAt + 1) { return $null }
    if ($parts.Count -gt $yearAt -and $parts[$yearAt] -ne '*') {
        $when.Years = ConvertTo-FieldValues $parts[$yearAt] 'year' $Calendar
        if ($null -eq $when.Years) { return $null }
    }
    return $when
}

$script:YearDays = @{}
function Get-YearDays([string]$Calendar, [int]$Year) {
    # The days of a year of the calendar, in order, as @{ Date; Day; Month; Weekday; Key }
    # (Key as in ConvertTo-DayKey). None for a year the calendar does not cover.
    $id = "$Calendar $Year"
    if (-not $script:YearDays.ContainsKey($id)) {
        $cal = $script:Calendars[$Calendar]
        $script:YearDays[$id] = @(
            try {
                $skipsAdarI = $Calendar -ieq 'hebrew' -and -not $cal.IsLeapYear($Year)
                for ($m = 1; $m -le $cal.GetMonthsInYear($Year); $m++) {
                    $month = if ($skipsAdarI -and $m -ge 6) { $m + 1 } else { $m }
                    $first = $cal.ToDateTime($Year, $m, 1, 0, 0, 0, 0)
                    for ($d = 1; $d -le $cal.GetDaysInMonth($Year, $m); $d++) {
                        $date = $first.AddDays($d - 1)
                        [pscustomobject]@{ Date = $date; Day = $d; Month = $month; Weekday = [int]$date.DayOfWeek; Key = $month * 100 + $d }
                    }
                }
            }
            catch [ArgumentOutOfRangeException] { }
        )
    }
    return $script:YearDays[$id]
}

function Get-WhenDates($When, [string]$Calendar, [int]$Year) {
    # The dates of the expression in a year, in order. A period belongs to the year it starts
    # in, and may go on into the next one.
    if ($When.Years -and $When.Years -notcontains $Year) { return }
    $days = Get-YearDays $Calendar $Year

    if ($When.Count) {
        $start = $days | Where-Object { $_.Key -eq $When.From }
        if ($start) { 0..($When.Count - 1) | ForEach-Object { $start.Date.AddDays($_) } }
    }
    elseif ($When.From) {
        if ($When.From -le $When.To) { $days = $days | Where-Object { $_.Key -ge $When.From -and $_.Key -le $When.To } }
        else {
            $days = @($days | Where-Object { $_.Key -ge $When.From }) +
                @(Get-YearDays $Calendar ($Year + 1) | Where-Object { $_.Key -le $When.To })
        }
        $days | ForEach-Object { $_.Date }
    }
    else {
        # All the fields must match (cron itself takes either the day or the weekday).
        foreach ($day in $days) {
            if ((-not $When.Days -or $When.Days -contains $day.Day) -and
                (-not $When.Months -or $When.Months -contains $day.Month) -and
                ($null -eq $When.Weekdays -or $When.Weekdays -contains $day.Weekday)) { $day.Date }
        }
    }
}

function Get-WhenMatch($When, [string]$Calendar, [datetime]$Date) {
    # The date's place, from 0, among the dates of the expression in its year, and how many
    # they are, as @{ Place; Count }. $null when it is not one of them.
    try { $year = $script:Calendars[$Calendar].GetYear($Date) }
    catch [ArgumentOutOfRangeException] { return $null }
    # A period that holds the date can have started last year.
    foreach ($startYear in $year, ($year - 1)) {
        $dates = [datetime[]]@(Get-WhenDates $When $Calendar $startYear)
        $place = [array]::IndexOf($dates, $Date.Date)
        if ($place -ge 0) { return [pscustomobject]@{ Place = $place; Count = $dates.Count } }
    }
    return $null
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
        return """when"" is not a $($Rule.calendar) expression like ""* * Shabbat"", ""20 Av - 10 Tishrei"" or ""25 Kislev +8"": $($Rule.when)"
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
            [pscustomobject]@{ Rule = $rule; Number = $number; Place = $match.Place; Count = $match.Count; EveryYear = $null -eq $when.Years }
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
