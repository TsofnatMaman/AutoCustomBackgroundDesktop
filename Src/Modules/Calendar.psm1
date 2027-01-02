# The calendars that a "when" expression can be read in (see When.psm1). A new calendar is one
# more entry in $Calendars.
#
# They come with .NET, so there is no library and no network. The Hebrew one covers the years
# 5343 to 6000. A day changes at midnight, not at sunset.

function New-NameTable([string[]]$Names, [int]$First) {
    # Numbers by name, counting from First. Each text holds the names of one number.
    $table = @{}
    for ($i = 0; $i -lt $Names.Count; $i++) {
        foreach ($name in $Names[$i] -split ' ') { $table[$name] = $First + $i }
    }
    return $table
}

$Weekdays = New-NameTable -First 0 -Names @(   # as in [DayOfWeek]
    'sunday sun ראשון א', 'monday mon שני ב', 'tuesday tue שלישי ג', 'wednesday wed רביעי ד'
    'thursday thu חמישי ה', 'friday fri שישי ששי ו', 'saturday sat shabbat שבת ש'
)

function New-Calendar($Net, [string[]]$MonthNames, [int[]]$MonthDays, [int[]]$Years, [scriptblock]$GetMonth, [scriptblock]$ReadNumber) {
    # Net: the .NET calendar. MonthDays: the most days each month can have. Years: the first
    # and the last. GetMonth: the place in MonthNames of a month that .NET numbers in its own
    # way. ReadNumber: reads a number that is not written in digits.
    [pscustomobject]@{
        Net        = $Net
        MonthDays  = $MonthDays
        GetMonth   = $GetMonth
        ReadNumber = $ReadNumber
        YearDays   = @{}   # see Get-YearDays
        # The parts of a date, in the order they are written. A range in a cyclic one can go
        # round its end. Each is also a property of the days of Get-YearDays.
        Fields     = [ordered]@{
            Day     = @{ First = 1; Last = ($MonthDays | Measure-Object -Maximum).Maximum }
            Month   = @{ First = 1; Last = $MonthNames.Count; Names = New-NameTable $MonthNames 1; Cyclic = $true }
            Year    = @{ First = $Years[0]; Last = $Years[1] }
            Weekday = @{ First = 0; Last = 6; Names = $Weekdays; Cyclic = $true }
        }
    }
}

function ConvertFrom-HebrewNumber([string]$Text, [string]$Field) {
    # "טו" as 15, and a year without its thousands, "תשפז" as 5787. $null when it is not a
    # number from the hundreds to the units (so a word such as "שבת" is not one).
    if ($Text -notmatch '^ת{0,2}[קרש]?(?:טו|טז|[יכלמנסעפצ]?[א-ט]?)$') { return $null }
    $number = if ($Field -eq 'Year') { 5000 } else { 0 }
    foreach ($letter in $Text.ToCharArray()) {
        $scale = 1
        foreach ($letters in 'אבגדהוזחט', 'יכלמנסעפצ', 'קרשת') {
            $number += $scale * ($letters.IndexOf($letter) + 1)
            $scale *= 10
        }
    }
    return $number
}

function ConvertTo-HebrewNumber([int]$Number, [string]$Field) {
    # The reverse of ConvertFrom-HebrewNumber: a day (1-30) or a year, without its thousands
    # (as "תשפז" for 5787), written as Hebrew letters, with a geresh after a single letter and
    # gershayim before the last letter of two or more ("ל׳", "תשפ״ז"). 15 and 16 are written
    # as 9+6 and 9+7 ("טו", "טז"), not 10+5 and 10+6, so as not to spell out the Name.
    $n = if ($Field -eq 'Year') { $Number - 5000 } else { $Number }
    if ($n -le 0) { throw "$Number is not a Hebrew number" }

    $letters = ''
    foreach ($hundred in @(400, 'ת'), @(300, 'ש'), @(200, 'ר'), @(100, 'ק')) {
        while ($n -ge $hundred[0]) { $letters += $hundred[1]; $n -= $hundred[0] }
    }
    if ($n -eq 15) { $letters += 'טו'; $n = 0 }
    elseif ($n -eq 16) { $letters += 'טז'; $n = 0 }
    else {
        foreach ($ten in @(90, 'צ'), @(80, 'פ'), @(70, 'ע'), @(60, 'ס'), @(50, 'נ'), @(40, 'מ'), @(30, 'ל'), @(20, 'כ'), @(10, 'י')) {
            if ($n -ge $ten[0]) { $letters += $ten[1]; $n -= $ten[0] }
        }
        if ($n -ge 1) { $letters += 'אבגדהוזחט'[$n - 1] }
    }

    if ($letters.Length -le 1) { return $letters + [char]0x05F3 }                  # geresh
    return $letters.Insert($letters.Length - 1, [string][char]0x05F4)              # gershayim
}

# The 13 months of $Calendars.hebrew's Month field, for display: the Hebrew name alone, not
# the English and alternate spellings that its Fields.Month.Names also reads. Month 7 ("אדר
# ב׳") is shown as plain "אדר" outside a leap year, when there is only one Adar.
$HebrewMonthNames = 'תשרי', 'חשוון', 'כסלו', 'טבת', 'שבט', 'אדר א׳', 'אדר ב׳', 'ניסן', 'אייר', 'סיוון', 'תמוז', 'אב', 'אלול'

function Get-HebrewDateText([datetime]$Date) {
    # Today's Hebrew date, as shown along the bottom of the wallpaper: e.g. "כ״ב בכסלו תשפ״ז".
    $calendar = $Calendars.hebrew
    $net = $calendar.Net
    $year = $net.GetYear($Date)
    $month = & $calendar.GetMonth $net $year ($net.GetMonth($Date))
    $monthName = if ($month -eq 7 -and -not $net.IsLeapYear($year)) { 'אדר' } else { $HebrewMonthNames[$month - 1] }
    return '{0} ב{1} {2}' -f (ConvertTo-HebrewNumber $net.GetDayOfMonth($Date) 'Day'), $monthName, (ConvertTo-HebrewNumber $year 'Year')
}

$Calendars = [ordered]@{
    # Adar I has a place of its own, and Adar is Adar II in a leap year. .NET leaves no place
    # for Adar I in other years. The years start at 5400, so "שני" (360) is not one.
    hebrew    = New-Calendar -Net ([Globalization.HebrewCalendar]::new()) -Years 5400, 6000 -MonthNames @(
        'tishrei tishri תשרי', 'cheshvan heshvan חשוון חשון מרחשוון מרחשון', 'kislev כסלו', 'tevet טבת', 'shevat שבט'
        'adar_i אדר_א', 'adar adar_ii אדר אדר_ב', 'nisan ניסן', 'iyar אייר', 'sivan סיוון סיון', 'tammuz tamuz תמוז', 'av אב', 'elul אלול'
    ) -MonthDays 30, 30, 30, 29, 30, 30, 29, 30, 29, 30, 29, 30, 29 -GetMonth {
        param($Net, $Year, $Month)
        if ($Month -ge 6 -and -not $Net.IsLeapYear($Year)) { $Month + 1 } else { $Month }
    } -ReadNumber ${function:ConvertFrom-HebrewNumber}

    gregorian = New-Calendar -Net ([Globalization.GregorianCalendar]::new()) -Years 1583, 9999 -MonthNames @(
        'january jan', 'february feb', 'march mar', 'april apr', 'may', 'june jun'
        'july jul', 'august aug', 'september sep', 'october oct', 'november nov', 'december dec'
    ) -MonthDays 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31
}

function Get-Calendar([string]$Name) {
    if (-not $Calendars.Contains($Name)) { throw "the calendar must be one of: $($Calendars.Keys -join ', ')" }
    return $Calendars[$Name]
}

function Get-CalendarYear($Calendar, [datetime]$Date) {
    # The year of a date, or $null when the calendar does not cover it.
    try { return $Calendar.Net.GetYear($Date) }
    catch [ArgumentOutOfRangeException] { return $null }
}

function Get-YearDays($Calendar, [int]$Year) {
    # The days of a year, in order, as @{ Date; Day; Month; Year; Weekday; IsLast } (IsLast: of
    # its month). None for a year that the calendar does not cover.
    if (-not $Calendar.YearDays.ContainsKey($Year)) {
        $net = $Calendar.Net
        $Calendar.YearDays[$Year] = @(
            try {
                foreach ($netMonth in 1..$net.GetMonthsInYear($Year)) {
                    $month = if ($Calendar.GetMonth) { & $Calendar.GetMonth $net $Year $netMonth } else { $netMonth }
                    $first = $net.ToDateTime($Year, $netMonth, 1, 0, 0, 0, 0)
                    $last = $net.GetDaysInMonth($Year, $netMonth)
                    foreach ($day in 1..$last) {
                        $date = $first.AddDays($day - 1)
                        [pscustomobject]@{ Date = $date; Day = $day; Month = $month; Year = $Year; Weekday = [int]$date.DayOfWeek; IsLast = $day -eq $last }
                    }
                }
            }
            catch [ArgumentOutOfRangeException] { }
        )
    }
    return $Calendar.YearDays[$Year]
}

Export-ModuleMember -Function Get-Calendar, Get-CalendarYear, Get-YearDays, Get-HebrewDateText
