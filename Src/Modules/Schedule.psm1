# Choosing the day's picture folder from the "schedule" of config.json: rules that map a
# range of Hebrew or Gregorian dates to a folder. The narrowest range that holds today
# wins; with none, the caller uses github.imageDir.
#
# The Hebrew calendar is the one built into .NET (System.Globalization.HebrewCalendar,
# years 5343 to 6000): no library and no network. The day changes at midnight, not at
# sunset.

# Get-SafeImageDir checks a rule's folder.
Import-Module "$PSScriptRoot/Config.psm1"

$script:HebrewCalendar = [Globalization.HebrewCalendar]::new()

# The fields of a rule and of the schedule. All of them must be present, with null where
# they are not needed, so a misspelled name is an error instead of being ignored.
$script:RuleFields = 'name', 'enabled', 'calendar', 'from', 'to', 'year', 'dir', 'includeSubfolders', 'rotation'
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
    foreach ($field in $script:RuleFields) {
        if ($present -cnotcontains $field) { return "the field ""$field"" is missing (write null where it is not needed)" }
    }
    foreach ($field in $present) {
        if ($script:RuleFields -cnotcontains $field) { return "the field ""$field"" is not known" }
    }
    if ($null -ne $Rule.name -and $Rule.name -isnot [string]) { return '"name" must be text or null' }
    if ($null -ne $Rule.enabled -and $Rule.enabled -isnot [bool]) { return '"enabled" must be true, false or null' }
    if ($Rule.calendar -isnot [string] -or $Rule.calendar -inotin 'hebrew', 'gregorian') { return '"calendar" must be "hebrew" or "gregorian"' }
    foreach ($field in 'from', 'to') {
        if ($Rule.$field -isnot [string] -or -not (ConvertTo-DayKey $Rule.$field $Rule.calendar)) {
            return """$field"" is not a $($Rule.calendar) date like ""10 Tishrei"" or ""4 Dec"": $($Rule.$field)"
        }
    }
    if ($null -ne $Rule.year -and ($Rule.year -isnot [int] -and $Rule.year -isnot [long] -or $Rule.year -lt 1)) { return '"year" must be a number or null' }
    if ($Rule.dir -isnot [string] -or -not (Get-SafeImageDir $Rule.dir)) { return """dir"" is not a folder inside the repository: $($Rule.dir)" }
    if ($null -ne $Rule.includeSubfolders -and $Rule.includeSubfolders -isnot [bool]) { return '"includeSubfolders" must be true, false or null' }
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

function Get-RulePeriod($Rule, [datetime]$Date) {
    # The stretch of days around the date that the rule covers, as @{ Start; End; Length },
    # or $null when the rule does not cover the date (or not in its "year").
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
        # The narrowest period wins; the first one listed when they are equal.
        if ($null -eq $best -or $period.Length -lt $best.Period.Length) {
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

Export-ModuleMember -Function ConvertTo-DayKey, Get-DateKey, Get-RuleProblem, Get-ScheduleProblems, Get-RulePeriod, Get-ScheduleFolder
