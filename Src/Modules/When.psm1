# Expressions for sets of dates, in the manner of cron. An expression is made of terms:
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
# The functions that read text throw what is wrong with it.

Import-Module "$PSScriptRoot/Calendar.psm1"

$MostDays = 385   # the longest year of any calendar

function ConvertTo-FieldValue([string]$Text, [string]$Name, $Calendar) {
    # One value of a part of a date, as a number.
    $field = $Calendar.Fields[$Name]
    $value = if ($field.Names) { $field.Names[$Text] }
    elseif ($Text -match '^[0-9]{1,4}$') { [int]$Text }
    elseif ($Calendar.ReadNumber) { & $Calendar.ReadNumber $Text $Name }
    if ($null -eq $value -or $value -lt $field.First -or $value -gt $field.Last) { throw """$Text"" is not a $($Name.ToLowerInvariant())" }
    return $value
}

function ConvertTo-FieldValues([string]$Text, [string]$Name, $Calendar) {
    # A part of a date (a value, a range or a list) as the numbers it stands for, in order.
    $field = $Calendar.Fields[$Name]
    $values = foreach ($part in $Text -split ',') {
        $ends = @($part -split '-' | ForEach-Object { ConvertTo-FieldValue $_ $Name $Calendar })
        $from, $to = $ends[0], $ends[-1]
        if ($ends.Count -gt 2 -or ($from -gt $to -and -not $field.Cyclic)) { throw """$part"" is not a range" }
        if ($from -le $to) { $from..$to } else { $from..$field.Last; $field.First..$to }
    }
    return @($values | Sort-Object -Unique)
}

function ConvertTo-DatePattern([string]$Text, $Calendar) {
    # A DATE as the numbers of each of its parts, by name, without the ones that are "*".
    $parts = @($Text.Trim() -split '\s+')
    $names = @($Calendar.Fields.Keys)
    if ($parts.Count -gt $names.Count) { throw """$Text"" has more than $($names.Count) parts" }

    $pattern = @{}
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($parts[$i] -ne '*') { $pattern[$names[$i]] = @(ConvertTo-FieldValues $parts[$i] $names[$i] $Calendar) }
    }
    if ($pattern.Day -and $pattern.Month -and -not ($pattern.Month | Where-Object { $Calendar.MonthDays[$_ - 1] -ge $pattern.Day[0] })) {
        throw """$Text"" is a day that the month never has"
    }
    return $pattern
}

function ConvertTo-Term([string]$Text, $Calendar) {
    # A term as @{ Start; End; Length; Blocks }. Every date of Start begins a stretch of days:
    # up to the next date of End, or, without one, Length days (1 for a DATE alone).
    $end = $null
    $length = 1
    $startText, $endText = $Text -split '\s-(?=\s|$)'
    if (@($endText).Count -gt 1) { throw """$Text"" has more than one ""-""" }
    if ($null -ne $endText) { $end = ConvertTo-DatePattern $endText $Calendar }
    elseif ($Text -match '^(.*\s)\+([0-9]{1,3})\s*$') {
        $startText, $length = $Matches[1], [int]$Matches[2]
        if ($length -lt 1 -or $length -gt $MostDays) { throw "+$length is not from +1 to +$MostDays" }
    }
    $start = ConvertTo-DatePattern $startText $Calendar
    if ($end.Year -and $start.Year -and $end.Year[-1] -lt $start.Year[0]) { throw """$Text"" ends before it starts" }
    return [pscustomobject]@{ Start = $start; End = $end; Length = $length; Blocks = @{} }   # Blocks: see Find-Block
}

function ConvertTo-When([string]$Text, [string]$CalendarName) {
    # An expression as @{ Calendar; Terms; HasYear }. HasYear: it is for certain years only.
    $calendar = Get-Calendar $CalendarName
    # Quotes and geresh marks do not count, and a maqaf or an en dash is a hyphen.
    $clean = $Text -replace '["''\u00B4\u05F3\u05F4\u2018\u2019\u201C\u201D]' -replace '[\u05BE\u2013]', '-'
    $terms = @($clean -split '@' | ForEach-Object { ConvertTo-Term $_ $calendar })
    $hasYear = [bool]($terms | Where-Object { $_.Start.Year -or $_.End.Year })
    return [pscustomobject]@{ Calendar = $calendar; Terms = $terms; HasYear = $hasYear }
}

function Get-PatternDates($Pattern, $Calendar, [int]$Year, [switch]$AsEnd) {
    # The dates of a DATE in a year, in order: all its parts must match (cron itself takes
    # either the day or the weekday). As the end of a period, a day that a short month does
    # not have (30 Cheshvan, 29 Feb) is the last one of that month.
    if ($Pattern.Year -and $Pattern.Year -notcontains $Year) { return }
    :days foreach ($day in Get-YearDays $Calendar $Year) {
        foreach ($name in $Pattern.Keys) {
            if ($Pattern[$name] -contains $day.$name) { continue }
            if ($AsEnd -and $name -eq 'Day' -and $day.IsLast -and $Pattern.Day[-1] -gt $day.Day) { continue }
            continue days
        }
        $day.Date
    }
}

function Get-TermDates($Term, $Calendar, [int]$Year) {
    # The dates of the stretches that start in the year, in order and each of them once. They
    # may go on into the next years.
    $starts = @(Get-PatternDates $Term.Start $Calendar $Year)
    if (-not $starts) { return }

    $ends = @()
    if ($Term.End) {
        $endYears = if ($Term.End.Year) { $Term.End.Year | Where-Object { $_ -ge $Year } } else { $Year, ($Year + 1) }
        foreach ($endYear in $endYears) {
            $ends += @(Get-PatternDates $Term.End $Calendar $endYear -AsEnd)
            if ($ends -and $ends[-1] -ge $starts[-1]) { break }
        }
    }
    # Only a period with a year at both ends can be longer than a year.
    $limit = if ($Term.Start.Year -and $Term.End.Year) { [int]::MaxValue } else { $MostDays }

    $next = $starts[0]
    $at = 0
    foreach ($start in $starts) {
        if ($Term.End) {
            while ($at -lt $ends.Count -and $ends[$at] -lt $start) { $at++ }
            if ($at -eq $ends.Count) { return }
            $end = $ends[$at]
            if (($end - $start).Days -ge $limit) { continue }
        }
        else { $end = $start.AddDays($Term.Length - 1) }
        if ($next -lt $start) { $next = $start }
        for (; $next -le $end; $next = $next.AddDays(1)) { $next }
    }
}

function Find-Block($Term, $Calendar, [datetime]$Date) {
    # The dates of the term that belong together with this one, as @{ Term; Year; Dates }: those
    # of the stretches that start in the same year. $null when the date is not in the term.
    $year = Get-CalendarYear $Calendar $Date
    if ($null -eq $year) { return $null }
    # Without a year of its own a stretch is at most a year long.
    $startYears = if ($Term.Start.Year) { $Term.Start.Year | Where-Object { $_ -le $year } | Sort-Object -Descending } else { $year, ($year - 1) }
    foreach ($startYear in $startYears) {
        if (-not $Term.Blocks.ContainsKey($startYear)) {
            $Term.Blocks[$startYear] = [pscustomobject]@{ Term = $Term; Year = $startYear; Dates = [datetime[]]@(Get-TermDates $Term $Calendar $startYear) }
        }
        $block = $Term.Blocks[$startYear]
        if ([array]::IndexOf($block.Dates, $Date) -ge 0) { return $block }
    }
    return $null
}

function Get-WhenMatch($When, [datetime]$Date) {
    # The date's place, from 0, among the dates of the expression in its year, and how many
    # they are, as @{ Place; Count }. $null when it is not one of them. A stretch that goes on
    # into another year belongs to the year it starts in.
    $Date = $Date.Date
    $blocks = @($When.Terms | ForEach-Object { Find-Block $_ $When.Calendar $Date } | Where-Object { $_ })
    if ($blocks.Count -lt $When.Terms.Count) { return $null }

    # The block that starts in the earliest year and goes on the longest sets the year of the
    # expression; the other terms choose from its dates.
    $widest = $blocks | Sort-Object Year, @{ Expression = { $_.Dates[-1] }; Descending = $true } | Select-Object -First 1
    $dates = $widest.Dates
    foreach ($term in $When.Terms) {
        if ($term -ne $widest.Term) { $dates = @($dates | Where-Object { Find-Block $term $When.Calendar $_ }) }
    }
    return [pscustomobject]@{ Place = [array]::IndexOf($dates, $Date); Count = $dates.Count }
}

Export-ModuleMember -Function ConvertTo-When, Get-WhenMatch
