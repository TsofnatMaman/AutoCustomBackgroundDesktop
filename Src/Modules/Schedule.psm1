# Choosing the day's picture folder from the "schedule" of config.json: rules that map dates,
# written as an expression (see When.psm1), to a folder.

Import-Module "$PSScriptRoot/Config.psm1"
Import-Module "$PSScriptRoot/When.psm1"

# The fields of a rule: what each must be, and the test of its value. All of them must be
# present, with null where one is not needed, so a misspelled name is an error instead of
# being ignored.
$RuleFields = [ordered]@{
    name              = 'text or null', { param($value) $null -eq $value -or $value -is [string] }
    enabled           = 'true, false or null', { param($value) $null -eq $value -or $value -is [bool] }
    calendar          = 'text', { param($value) $value -is [string] }
    when              = 'text', { param($value) $value -is [string] }
    dir               = 'a folder inside the repository', { param($value) $value -is [string] -and (Get-SafeImageDir $value) }
    includeSubfolders = 'true or false', { param($value) $value -is [bool] }
    rotation          = '"global", "fromStart" or null', { param($value) $null -eq $value -or $value -in 'global', 'fromStart' }
}

function ConvertTo-Rule($Rule) {
    # A rule of config.json as @{ Name; When; Dir; Subfolders; FromStart }. Throws what is
    # wrong with it.
    if ($Rule -isnot [pscustomobject]) { throw 'it is not an object' }
    $present = @($Rule.PSObject.Properties.Name)
    foreach ($field in $present) {
        if (@($RuleFields.Keys) -cnotcontains $field) { throw "the field ""$field"" is not known" }
    }
    foreach ($field in $RuleFields.Keys) {
        if ($present -cnotcontains $field) { throw "the field ""$field"" is missing (write null where it is not needed)" }
        $must, $test = $RuleFields[$field]
        if (-not (& $test $Rule.$field)) { throw """$field"" must be $must" }
    }
    try { $when = ConvertTo-When $Rule.when $Rule.calendar }
    catch { throw "in ""$($Rule.when)"", $_" }
    return [pscustomobject]@{
        Name       = $Rule.name
        When       = $when
        Dir        = Get-SafeImageDir $Rule.dir
        Subfolders = $Rule.includeSubfolders
        FromStart  = $Rule.rotation -eq 'fromStart'
    }
}

function Get-ScheduleFolder($Config, [datetime]$Date) {
    # The folder the schedule picks for the date: @{ Dir; Subfolders; Place; RuleName; Notes }.
    # Dir is $null when the schedule is absent or off, or no rule applies: use
    # github.imageDir then. Place is the date's place among the rule's dates for the
    # "fromStart" rotation, else $null. Notes are lines to log: rules that were skipped
    # because they are invalid.
    $notes = [Collections.Generic.List[string]]::new()
    $number = 0
    $matching = foreach ($entry in $Config.schedule.rules) {
        $number++
        if ($Config.schedule.enabled -eq $false -or $entry.enabled -eq $false) { continue }
        try { $rule = ConvertTo-Rule $entry }
        catch { $notes.Add("Schedule rule $number is skipped: $_"); continue }
        $match = Get-WhenMatch $rule.When $Date
        if ($match) { [pscustomobject]@{ Rule = $rule; Number = $number; Place = $match.Place; Count = $match.Count; EveryYear = -not $rule.When.HasYear } }
    }

    # The most specific rule wins: the fewest dates a year, then one for certain years only,
    # then the first one listed.
    $best = $matching | Sort-Object Count, EveryYear, Number | Select-Object -First 1
    $plan = [pscustomobject]@{ Dir = $null; Subfolders = $false; Place = $null; RuleName = $null; Notes = $notes.ToArray() }
    if ($best) {
        $plan.Dir = $best.Rule.Dir
        $plan.Subfolders = $best.Rule.Subfolders
        $plan.RuleName = if ($best.Rule.Name) { $best.Rule.Name } else { "rule $($best.Number)" }
        if ($best.Rule.FromStart) { $plan.Place = $best.Place }
    }
    return $plan
}

Export-ModuleMember -Function ConvertTo-Rule, Get-ScheduleFolder
