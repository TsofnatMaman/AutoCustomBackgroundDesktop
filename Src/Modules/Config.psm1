# Reading and checking config.json, and choosing the day's image.

$ImageName = '^(?<number>\d{1,9})\.(?:jpg|jpeg|png|bmp)(?<encrypted>\.enc)?$'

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

function Get-ImageNumber([string]$Name) {
    # The number a file is named by ("7.jpg" and "7.png.enc" are 7), or $null when the
    # name is not "<number>.<jpg|jpeg|png|bmp>", optionally followed by ".enc".
    if ($Name -match $ImageName) { return [int]$Matches.number }
    return $null
}

function Select-DailyImage([string[]]$Names, [datetime]$Date) {
    # Returns the file of the day: the numbered files in order, one per day, going round
    # again after the last one. It depends only on the date and the files that exist, so
    # every computer shows the same image, and adding or deleting files needs no bookkeeping.
    # When two files share a number, the plain one comes before the ".enc" one.
    $images = @($Names | Where-Object { $null -ne (Get-ImageNumber $_) } |
        Sort-Object { Get-ImageNumber $_ }, { $_.EndsWith('.enc', [StringComparison]::OrdinalIgnoreCase) }, { $_ })
    if (-not $images) { return $null }
    $day = [int][math]::Floor(($Date.Date - [datetime]'2000-01-01').TotalDays)
    return $images[$day % $images.Count]
}

function Test-Config($Config, $Installed) {
    # True when a downloaded config is complete and names the same repository, branch and
    # task as the installed config, so a remote change cannot redirect the app: each event
    # has its own branch, and an installation keeps following the one it came from.
    return [bool](
        $Config.github.username -eq $Installed.github.username -and
        $Config.github.repository -eq $Installed.github.repository -and
        $Config.github.branch -ceq $Installed.github.branch -and
        $Config.system.taskName -eq $Installed.system.taskName -and
        $Config.github.branch -match '^[\w./-]+$' -and $Config.github.branch -notmatch '\.\.' -and
        (Get-SafeImageDir $Config.github.imageDir) -and
        ($Config.wallpaper.time -as [datetime])
    )
}

Export-ModuleMember -Function Get-SafeImageDir, Get-ImageNumber, Select-DailyImage, Test-Config
