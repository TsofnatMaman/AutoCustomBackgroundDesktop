# Downloads from the GitHub repository the app was installed from.

function Get-RawUrl($Config, [string]$File) {
    $github = $Config.github
    return "https://raw.githubusercontent.com/$($github.username)/$($github.repository)/$($github.branch)/$File"
}

function Get-RemoteBytes([string]$Url, [long]$MaxBytes) {
    $response = Invoke-WebRequest -Uri $Url -Headers @{ 'Cache-Control' = 'no-cache' } -UseBasicParsing -TimeoutSec 60
    $bytes = $response.RawContentStream.ToArray()
    if ($bytes.Length -gt $MaxBytes) { throw "$Url is larger than $MaxBytes bytes." }
    return , $bytes
}

Export-ModuleMember -Function Get-RawUrl, Get-RemoteBytes
