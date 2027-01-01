# Downloads from the GitHub repository the app was installed from, and sends its registration form.

function Get-EscapedPath([string]$Path) {
    # A repository path as a URL path: each part is escaped (spaces, Hebrew...).
    return ($Path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
}

function Get-RawUrl($Config, [string]$File, [string]$Revision = $Config.github.branch) {
    # A file as it is now in the branch, or in the commit given as the revision.
    $github = $Config.github
    return "https://raw.githubusercontent.com/$($github.username)/$($github.repository)/$Revision/$(Get-EscapedPath $File)"
}

function Get-ListingUrl($Config, [string]$Folder) {
    $github = $Config.github
    return "https://api.github.com/repos/$($github.username)/$($github.repository)/contents/$(Get-EscapedPath $Folder)?ref=$([uri]::EscapeDataString($github.branch))"
}

function Get-RemoteBytes([string]$Url, [long]$MaxBytes) {
    $response = Invoke-WebRequest -Uri $Url -Headers @{ 'Cache-Control' = 'no-cache' } -UseBasicParsing -TimeoutSec 60
    $bytes = $response.RawContentStream.ToArray()
    if ($bytes.Length -gt $MaxBytes) { throw "$Url is larger than $MaxBytes bytes." }
    return , $bytes
}

function Get-RemoteFileNames($Config, [string]$Folder, [switch]$Recurse) {
    # The files of a folder of the repository, as GitHub lists them now, as paths relative
    # to the folder ("1.jpg"). With -Recurse the subfolders are listed too ("summer/2.jpg").
    $found = [Collections.Generic.List[string]]::new()
    $pending = [Collections.Generic.Queue[string]]::new()
    $pending.Enqueue('')
    $listed = 0
    while ($pending.Count) {
        $sub = $pending.Dequeue()
        # Each folder is one request, and GitHub limits them: stop at a sane number.
        if (++$listed -gt 40) { throw "$Folder has more than 40 folders." }
        $path = if ($sub) { "$Folder/$sub" } else { $Folder }
        $bytes = Get-RemoteBytes (Get-ListingUrl $Config $path) 4MB
        foreach ($entry in ([Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json)) {
            $relative = if ($sub) { "$sub/$($entry.name)" } else { $entry.name }
            if ($entry.type -eq 'file') { $found.Add($relative) }
            elseif ($entry.type -eq 'dir' -and $Recurse) { $pending.Enqueue($relative) }
        }
    }
    return @($found)
}

function Send-Registration($Config, [hashtable]$Answers) {
    # Fills in and submits the Google form with the answers, the branch and the Windows user
    # name: each goes to the field of its name.
    $form = $Config.registration
    $all = $Answers + @{ branch = $Config.github.branch; user = [Environment]::UserName }
    $body = @{}
    foreach ($name in $all.Keys) { $body[$form.fields.$name] = $all[$name] }
    $response = Invoke-WebRequest -Uri $form.formUrl -Method Post -Body $body -UseBasicParsing -TimeoutSec 30
    # A form that is closed, or that needs signing in, answers with another page.
    $page = $response.BaseResponse.ResponseUri
    if ($page.AbsolutePath -notlike '*/formResponse') { throw "the form did not accept it, and led to $($page.Host)$($page.AbsolutePath)" }
}

Export-ModuleMember -Function Get-RawUrl, Get-RemoteBytes, Get-RemoteFileNames, Send-Registration
