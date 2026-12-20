# Downloads from the GitHub repository the app was installed from.

function Get-EscapedPath([string]$Path) {
    # A repository path as a URL path: each part is escaped (spaces, Hebrew...).
    return ($Path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
}

function Get-RawUrl($Config, [string]$File) {
    $github = $Config.github
    return "https://raw.githubusercontent.com/$($github.username)/$($github.repository)/$($github.branch)/$(Get-EscapedPath $File)"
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

function Get-RemoteFileNames($Config, [string]$Folder) {
    # The names of the files in a folder of the repository, as GitHub lists them now.
    $bytes = Get-RemoteBytes (Get-ListingUrl $Config $Folder) 4MB
    $entries = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
    return @($entries | Where-Object type -EQ 'file' | ForEach-Object name)
}

Export-ModuleMember -Function Get-RawUrl, Get-RemoteBytes, Get-RemoteFileNames
