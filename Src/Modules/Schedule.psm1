# Choosing the day's picture folder from the "schedule" of config.json: rules that map a
# set of Hebrew or Gregorian dates to a folder: a range ("from" and "to"), or an expression
# in the manner of cron ("when": day, month, weekday). The most specific rule that holds
# today wins, the one with the fewest days a year; with none, the caller uses
# github.imageDir.
#
# The Hebrew calendar is the one built into .NET (System.Globalization.HebrewCalendar,
# years 5343 to 6000): no library and no network. The day changes at midnight, not at
# sunset.

# Get-SafeImageDir checks a rule's folder.
Import-Module "$PSScriptRoot/Config.psm1"

$script:HebrewCalendar = [Globalization.HebrewCalendar]::new()

# The fields of a rule and of the schedule. All of them must be present, with null where
# they are not needed, so a misspelled name is an error instead of being ignored. The dates
# are either "when" or both "from" and "to".
$script:RuleFields = 'name', 'enabled', 'calendar', 'year', 'dir', 'includeSubfolders', 'rotation'
$script:RangeFields = 'from', 'to'
$script:ScheduleFields = 'enabled', 'rules'
$script:MaxRuleDays = 400   # a longer period is cut here, so a rule that never stops cannot loop

# A Hebrew month's rank is its place in the year, with Adar I (6) and Adar (7, Adar II in a
# leap year) apart: .NET numbers the months after Adar differently in leap years.
$script:HebrewMonths = @{
    'tishrei' = 1; 'tishri' = 1; 'תשרי' = 1
    'cheshvan' = 2; 'heshvan' = 2; 'חשוון' = 2; 'חשון' = 2; 'מרחשוון' = 2; 'מרחשון' = 2
    'kislev' = 3; 'כסלו' = 3
    'tevet' = 4; 'טבת' = 4
    'shevat' = 5; 'שבט' = 5
    'adar i' = 6; 'adar 1' = 6; "אדר א'" = 6; 'אדר א' = 6
    'adar' = 7; 'adar ii' = 7; 'adar 2' = 7; 'אדר' = 7; "אדר ב'" = 7; 'אדר ב' = 7
    'nisan' = 8; 'ניסן' = 8
    'iyar' = 9; 'אייר' = 9
    'sivan' = 10; 'סיוון' = 10; 'סיון' = 10
    'tammuz' = 11; 'tamuz' = 11; 'תמוז' = 11
    'av' = 12; 'אב' = 12; 'מנחם אב' = 12
    'elul' = 13; 'אלול' = 13
}
$script:HebrewMonthDays = 30, 30, 30, 29, 30, 30, 29, 30, 29, 30, 29, 30, 29   # the most days of each rank
$script:GregorianMonths = @{}
$script:GregorianMonthDays = 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
$names = 'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october', 'november', 'december'
for ($i = 0; $i -lt 12; $i++) {
    $script:GregorianMonths[$names[$i]] = $i + 1
    $script:GregorianMonths[$names[$i].Substring(0, 3)] = $i + 1
}

# The names of the weekdays, Sunday first, and of the days of the month in Hebrew letters.
$script:Weekdays = @{}
$weekdayNames = @(
    @('sunday', 'sun', 'ראשון', 'א'), @('monday', 'mon', 'שני', 'ב'), @('tuesday', 'tue', 'שלישי', 'ג'),
    @('wednesday', 'wed', 'רביעי', 'ד'), @('thursday', 'thu', 'חמישי', 'ה'), @('friday', 'fri', 'שישי', 'ששי', 'ו'),
    @('saturday', 'sat', 'shabbat', 'שבת', 'ש')
)
for ($i = 0; $i -lt 7; $i++) { foreach ($name in $weekdayNames[$i]) { $script:Weekdays[$name] = $i } }
$script:HebrewNumbers = @{}
$letters = 'א ב ג ד ה ו ז ח ט י יא יב יג יד טו טז יז יח יט כ כא כב כג כד כה כו כז כח כט ל לא' -split ' '
for ($i = 0; $i -lt $letters.Count; $i++) { $script:HebrewNumbers[$letters[$i]] = $i + 1 }

function ConvertTo-FieldValues([string]$Field, [hashtable]$Names, [int]$First, [int]$Last, [bool]$Cyclic, [bool]$Numbers) {
    # One field of a "when" expression as the list of numbers it stands for, or nothing when
    # it is wrong: "*", a value, a range "a-b", or several of them with commas. A cyclic
    # field may have a range that goes round its end (Friday to Sunday, Elul to Tishrei).
    if ($Field -eq '*') { return $First..$Last }
    $values = [Collections.Generic.List[int]]::new()
    foreach ($part in $Field -split ',') {
        $ends = [Collections.Generic.List[int]]::new()
        foreach ($end in $part -split '-') {
            $name = $end -replace '_', ' '
            if ($Numbers -and $name -match '^[0-9]{1,2}$') { $ends.Add([int]$name) }
            elseif ($Names.ContainsKey($name)) { $ends.Add($Names[$name]) }
            else { return }
        }
        if ($ends.Count -gt 2) { return }
        $from = $ends[0]
        $to = $ends[$ends.Count - 1]
        if ($from -lt $First -or $from -gt $Last -or $to -lt $First -or $to -gt $Last) { return }
        if ($from -le $to) { $values.AddRange([int[]]($from..$to)) }
        elseif ($Cyclic) { $values.AddRange([int[]](@($from..$Last) + @($First..$to))) }
        else { return }
    }
    return @($values | Sort-Object -Unique)
}

function ConvertTo-WhenKey([string]$Text, [string]$Calendar) {
    # "day month weekday", such as "1,30 * *" or "* אלול שבת", as @{ Days; Ranks; Weekdays },
    # or $null when it is not an expression of that calendar or no date can ever match it.
    # A name of two words has "_" for the space: "אדר_א", "Adar_I".
    # Without quotes and geresh marks (\u05F3, \u05F4), and with a plain hyphen for a maqaf or a dash.
    $clean = ($Text -replace '["''\u05F3\u05F4\u2018\u2019\u00B4\u201C\u201D]', '') -replace '[\u05BE\u2013]', '-'
    $fields = @($clean.Trim() -split '\s+')
    if ($fields.Count -ne 3) { return $null }
    if ($Calendar -ieq 'hebrew') { $months = $script:HebrewMonths; $most = $script:HebrewMonthDays }
    elseif ($Calendar -ieq 'gregorian') { $months = $script:GregorianMonths; $most = $script:GregorianMonthDays }
    else { return $null }

    $days = @(ConvertTo-FieldValues $fields[0] $script:HebrewNumbers 1 ($most | Measure-Object -Maximum).Maximum $false $true)
    $ranks = @(ConvertTo-FieldValues $fields[1] $months 1 $most.Count $true $false)
    $weekdays = @(ConvertTo-FieldValues $fields[2] $script:Weekdays 0 6 $true $false)
    if (-not $days.Count -or -not $ranks.Count -or -not $weekdays.Count) { return $null }
    if (-not @($ranks | Where-Object { $most[$_ - 1] -ge $days[0] }).Count) { return $null }
    return [pscustomobject]@{ Days = $days; Ranks = $ranks; Weekdays = $weekdays }
}

function ConvertTo-DayKey([string]$Text, [string]$Calendar) {
    # "10 Tishrei" or "4 Dec" as @{ Rank; Day }, or $null when it is not a date of that
    # calendar (unknown month, or a day the month never has).
    $clean = (($Text -replace "[׳’‘´]", "'").Trim() -replace '\s+', ' ')
    if ($clean -notmatch '^(\d{1,2}) (.+)$') { return $null }
    $day = [int]$Matches[1]
    $month = $Matches[2]
    if ($Calendar -ieq 'hebrew') { $rank = $script:HebrewMonths[$month]; $most = if ($rank) { $script:HebrewMonthDays[$rank - 1] } }
    elseif ($Calendar -ieq 'gregorian') { $rank = $script:GregorianMonths[$month]; $most = if ($rank) { $script:GregorianMonthDays[$rank - 1] } }
    else { return $null }
    if (-not $rank -or $day -lt 1 -or $day -gt $most) { return $null }
    return [pscustomobject]@{ Rank = [int]$rank; Day = $day }
}

function Get-DateKey([datetime]$Date, [string]$Calendar) {
    # A date as @{ Rank; Day; Year } in the calendar.
    if ($Calendar -ieq 'hebrew') {
        $cal = $script:HebrewCalendar
        $year = $cal.GetYear($Date)
        $month = $cal.GetMonth($Date)
        $rank = if ($month -le 5) { $month } elseif ($cal.IsLeapYear($year)) { $month } else { $month + 1 }
        return [pscustomobject]@{ Rank = $rank; Day = $cal.GetDayOfMonth($Date); Year = $year }
    }
    return [pscustomobject]@{ Rank = $Date.Month; Day = $Date.Day; Year = $Date.Year }
}

function Get-RuleProblem($Rule) {
    # Why a rule cannot be used, or $null when it is fine. Every field must be there.
    if ($Rule -isnot [pscustomobject]) { return 'it is not an object' }
    $present = @($Rule.PSObject.Properties.Name)
    $usesWhen = $present -ccontains 'when'
    if ($usesWhen -and ($present -ccontains 'from' -or $present -ccontains 'to')) { return 'it has "when" and also "from" or "to": use one way only' }
    $fields = $script:RuleFields + $(if ($usesWhen) { 'when' } else { $script:RangeFields })
    foreach ($field in $fields) {
        if ($present -cnotcontains $field) { return "the field ""$field"" is missing (write null where it is not needed)" }
    }
    foreach ($field in $present) {
        if ($fields -cnotcontains $field) { return "the field ""$field"" is not known" }
    }
    if ($null -ne $Rule.name -and $Rule.name -isnot [string]) { return '"name" must be text or null' }
    if ($null -ne $Rule.enabled -and $Rule.enabled -isnot [bool]) { return '"enabled" must be true, false or null' }
    if ($Rule.calendar -isnot [string] -or $Rule.calendar -inotin 'hebrew', 'gregorian') { return '"calendar" must be "hebrew" or "gregorian"' }
    if ($usesWhen) {
        if ($Rule.when -isnot [string] -or -not (ConvertTo-WhenKey $Rule.when $Rule.calendar)) {
            return '"when" is not a ' + $Rule.calendar + ' expression "day month weekday" like "1,30 * *" or "* * Shabbat": ' + $Rule.when
        }
    }
    else { foreach ($field in $script:RangeFields) {
        if ($Rule.$field -isnot [string] -or -not (ConvertTo-DayKey $Rule.$field $Rule.calendar)) {
            return """$field"" is not a $($Rule.calendar) date like ""10 Tishrei"" or ""4 Dec"": $($Rule.$field)"
        }
    } }
    if ($null -ne $Rule.year -and ($Rule.year -isnot [int] -and $Rule.year -isnot [long] -or $Rule.year -lt 1)) { return '"year" must be a number or null' }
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

function Test-DayInRule($Rule, [datetime]$Date, $From, $To) {
    try { $key = Get-DateKey $Date $Rule.calendar }
    catch { return $false }   # a date the Hebrew calendar does not cover
    $day = $key.Rank * 100 + $key.Day
    $first = $From.Rank * 100 + $From.Day
    $last = $To.Rank * 100 + $To.Day
    # A range that starts later in the year than it ends goes through the new year.
    if ($first -le $last) { return $day -ge $first -and $day -le $last }
    return $day -ge $first -or $day -le $last
}

function Test-DayInWhen($When, $Key, [datetime]$Date) {
    # All three fields must match (cron itself takes either the day or the weekday).
    return $When.Days -contains $Key.Day -and $When.Ranks -contains $Key.Rank -and $When.Weekdays -contains [int]$Date.DayOfWeek
}

function Get-WhenPeriod($Rule, [datetime]$Date) {
    # Get-RulePeriod of a "when" rule. Its days need not follow each other, so Length is how
    # many there are in the calendar's year, and Start is the date less the number of them
    # already past this year: counting from it, each of the rule's days takes the next picture.
    try { $today = Get-DateKey $Date $Rule.calendar }
    catch { return $null }   # a date the Hebrew calendar does not cover
    $when = ConvertTo-WhenKey $Rule.when $Rule.calendar
    if (-not (Test-DayInWhen $when $today $Date)) { return $null }
    if ($null -ne $Rule.year -and $today.Year -ne $Rule.year) { return $null }

    $calendar = if ($Rule.calendar -ieq 'hebrew') { $script:HebrewCalendar } else { [Globalization.GregorianCalendar]::new() }
    $day = $calendar.ToDateTime($today.Year, 1, 1, 0, 0, 0, 0)
    $past = 0
    $length = 0
    for ($left = $calendar.GetDaysInYear($today.Year); $left -gt 0; $left--) {
        if (Test-DayInWhen $when (Get-DateKey $day $Rule.calendar) $day) {
            $length++
            if ($day -lt $Date) { $past++ }
        }
        $day = $day.AddDays(1)
    }
    return [pscustomobject]@{ Start = $Date.AddDays(-$past); End = $Date; Length = $length }
}

function Get-RulePeriod($Rule, [datetime]$Date) {
    # The stretch of days around the date that the rule covers, as @{ Start; End; Length },
    # or $null when the rule does not cover the date (or not in its "year"). For a "when"
    # rule see Get-WhenPeriod.
    if ($Rule.PSObject.Properties['when']) { return Get-WhenPeriod $Rule $Date.Date }
    $from = ConvertTo-DayKey $Rule.from $Rule.calendar
    $to = ConvertTo-DayKey $Rule.to $Rule.calendar
    $Date = $Date.Date
    if (-not (Test-DayInRule $Rule $Date $from $to)) { return $null }

    $start = $Date
    $steps = 0
    while ($steps++ -lt $script:MaxRuleDays -and (Test-DayInRule $Rule $start.AddDays(-1) $from $to)) { $start = $start.AddDays(-1) }
    $end = $Date
    $steps = 0
    while ($steps++ -lt $script:MaxRuleDays -and (Test-DayInRule $Rule $end.AddDays(1) $from $to)) { $end = $end.AddDays(1) }

    # The year of a period that goes through the new year is the one it starts in.
    if ($null -ne $Rule.year -and (Get-DateKey $start $Rule.calendar).Year -ne $Rule.year) { return $null }
    return [pscustomobject]@{ Start = $start; End = $end; Length = ($end - $start).Days + 1 }
}

function Get-ScheduleFolder($Config, [datetime]$Date) {
    # The folder the schedule picks for the date: @{ Dir; Subfolders; Rotation; PeriodStart;
    # RuleName; Notes }. Dir is $null when the schedule is absent or off, or no rule
    # applies: use github.imageDir then. Subfolders is $null when the rule leaves it to the
    # config. PeriodStart is set for the "fromStart" rotation. Notes are lines to log:
    # rules that were skipped because they are invalid.
    $result = [pscustomobject]@{ Dir = $null; Subfolders = $null; Rotation = 'global'; PeriodStart = $null; RuleName = $null; Notes = @() }
    $schedule = $Config.schedule
    if ($null -eq $schedule -or $schedule.enabled -eq $false) { return $result }
    if ($schedule -isnot [pscustomobject] -or $schedule.rules -isnot [array]) {
        $result.Notes = @('The schedule is ignored: it is not an object with a list of "rules".')
        return $result
    }

    $notes = [Collections.Generic.List[string]]::new()
    $best = $null
    $number = 0
    foreach ($rule in $schedule.rules) {
        $number++
        if ($rule -is [pscustomobject] -and $rule.enabled -eq $false) { continue }
        $problem = Get-RuleProblem $rule
        if ($problem) { $notes.Add("Schedule rule $number is skipped: $problem"); continue }
        $period = Get-RulePeriod $rule $Date
        if (-not $period) { continue }
        # The most specific rule wins: the fewest days a year, then one for a single "year",
        # then the first one listed.
        if ($null -eq $best -or $period.Length -lt $best.Period.Length -or
            ($period.Length -eq $best.Period.Length -and $null -ne $rule.year -and $null -eq $best.Rule.year)) {
            $best = [pscustomobject]@{ Rule = $rule; Period = $period; Number = $number }
        }
    }
    $result.Notes = @($notes)
    if ($best) {
        $rule = $best.Rule
        $result.Dir = Get-SafeImageDir $rule.dir
        $result.Subfolders = $rule.includeSubfolders
        $result.RuleName = if ($rule.name) { $rule.name } else { "rule $($best.Number)" }
        if ($rule.rotation -ieq 'fromStart') {
            $result.Rotation = 'fromStart'
            $result.PeriodStart = $best.Period.Start
        }
    }
    return $result
}

Export-ModuleMember -Function ConvertTo-DayKey, ConvertTo-WhenKey, Get-DateKey, Get-RuleProblem, Get-ScheduleProblems, Get-RulePeriod, Get-ScheduleFolder
