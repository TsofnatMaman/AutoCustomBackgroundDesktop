# Reading and checking config.json, and choosing the day's image.

# A picture: a plain file name (letters, digits, "-", "." and spaces, so nothing that could
# leave the folder or change the download URL) ending in jpg, jpeg, png or bmp, and
# optionally ".enc" for an encrypted one.
$ImageName = '^(?=[\w\-. ]+$)[\w\-].*?\.(?:jpg|jpeg|png|bmp)(?:\.enc)?$'

function Get-SafeImageDir([string]$ImageDir) {
    # Returns github.imageDir as a clean relative folder ("backgrounds"), or $null when it
    # could point outside the app folder or change the download URL.
    $path = ($ImageDir -replace '\\', '/').Trim('/')
    if (-not $path) { return $null }

    foreach ($segment in $path -split '/') {
        # Windows drops trailing dots and spaces, so they are not allowed either.
        if ($segment -notmatch '^[\w\-. ]+$' -or $segment -ne $segment.Trim() -or $segment.EndsWith('.')) {
            return $null
        }
    }
    return $path
}

function Test-ImageName([string]$Name) {
    # A picture's path in the image folder: "name.jpg", or "folder/name.jpg" when the
    # subfolders are included. Every part must be a plain name.
    $parts = $Name -split '/'
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        $folder = $parts[$i]
        if ($folder -notmatch '^[\w\-. ]+$' -or $folder -ne $folder.Trim() -or $folder.EndsWith('.')) { return $false }
    }
    return $parts[-1] -match $ImageName
}

function Get-SortKey([string]$Name) {
    # Natural order: numbers compare as numbers ("2" before "10"), the rest ignores case.
    # A plain file comes before the ".enc" one of the same name.
    $text = $Name -replace '\.enc$', ''
    $padded = [regex]::Replace($text.ToLowerInvariant(), '\d+', { param($digits) $digits.Value.PadLeft(40, '0') })
    return $padded + [char]1 + ($Name.Length - $text.Length) + [char]1 + $Name
}

function Select-DailyImage([string[]]$Names, [datetime]$Date, $PeriodStart = $null) {
    # Returns the file of the day: the pictures in natural order of their names, one per
    # day, going round again after the last one. It depends only on the date and the files
    # that exist, so every computer shows the same image, and adding or deleting files
    # needs no bookkeeping. Normally the day counts from 2000-01-01; with a PeriodStart
    # (a schedule rule's first day) it counts from that day, so the period starts with the
    # first picture.
    $images = [string[]]@($Names | Where-Object { Test-ImageName $_ })
    if (-not $images) { return $null }
    $keys = [string[]]@($images | ForEach-Object { Get-SortKey $_ })
    [Array]::Sort($keys, $images, [StringComparer]::Ordinal)
    $first = if ($PeriodStart -is [datetime]) { $PeriodStart.Date } else { [datetime]'2000-01-01' }
    $day = [math]::Max(0, [int][math]::Floor(($Date.Date - $first).TotalDays))
    return $images[$day % $images.Count]
}

function Test-Config($Config, $Installed) {
    # True when a downloaded config is complete and names the same repository, branch and
    # task as the installed config, so a remote change cannot redirect the app: each event
    # has its own branch, and an installation keeps following the one it came from. The
    # schedule, if any, must at least be a list of rules; a faulty rule is skipped later.
    return [bool](
        $Config.github.username -eq $Installed.github.username -and
        $Config.github.repository -eq $Installed.github.repository -and
        $Config.github.branch -ceq $Installed.github.branch -and
        $Config.system.taskName -eq $Installed.system.taskName -and
        $Config.github.branch -match '^[\w./-]+$' -and $Config.github.branch -notmatch '\.\.' -and
        (Get-SafeImageDir $Config.github.imageDir) -and
        ($null -eq $Config.github.includeSubfolders -or $Config.github.includeSubfolders -is [bool]) -and
        ($null -eq $Config.schedule -or ($Config.schedule -is [pscustomobject] -and $Config.schedule.rules -is [array])) -and
        ($Config.wallpaper.time -as [datetime])
    )
}

Export-ModuleMember -Function Get-SafeImageDir, Test-ImageName, Select-DailyImage, Test-Config
