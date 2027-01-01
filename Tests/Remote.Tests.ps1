BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Remote.psm1" -Force
}

Describe 'Get-RawUrl' {
    It 'points at the configured repository and branch' {
        $config = '{ "github": { "username": "user", "repository": "repo", "branch": "feat/x" } }' | ConvertFrom-Json
        Get-RawUrl $config 'Src/config.json' | Should -Be 'https://raw.githubusercontent.com/user/repo/feat/x/Src/config.json'
    }

    It 'points at a commit when one is given' {
        $config = '{ "github": { "username": "user", "repository": "repo", "branch": "main" } }' | ConvertFrom-Json
        Get-RawUrl $config 'Src/daily_run.ps1' 'abc123' | Should -Be 'https://raw.githubusercontent.com/user/repo/abc123/Src/daily_run.ps1'
    }

    It 'escapes the parts of the path' {
        $config = '{ "github": { "username": "user", "repository": "repo", "branch": "main" } }' | ConvertFrom-Json
        Get-RawUrl $config 'backgrounds/a b.jpg' | Should -Be 'https://raw.githubusercontent.com/user/repo/main/backgrounds/a%20b.jpg'
    }
}

Describe 'Get-RemoteBytes' {
    BeforeEach {
        Mock Invoke-WebRequest { [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([byte[]](1, 2, 3)) } } -ModuleName Remote
    }

    It 'returns the downloaded bytes' {
        $bytes = Get-RemoteBytes 'https://example.com/file' 10
        $bytes.GetType() | Should -Be ([byte[]])
        $bytes | Should -Be @(1, 2, 3)
    }

    It 'asks to bypass caches' {
        Get-RemoteBytes 'https://example.com/file' 10
        Should -Invoke Invoke-WebRequest -ModuleName Remote -ParameterFilter { $Headers['Cache-Control'] -eq 'no-cache' }
    }

    It 'refuses files over the size limit' {
        { Get-RemoteBytes 'https://example.com/file' 2 } | Should -Throw '*larger than 2 bytes*'
    }
}

Describe 'Send-Registration' {
    BeforeEach {
        $config = @'
{
  "github": { "branch": "feat/x" },
  "registration": {
    "formUrl": "https://docs.google.com/forms/d/e/x/formResponse",
    "fields": { "email": "entry.1", "branch": "entry.2", "user": "entry.3" }
  }
}
'@ | ConvertFrom-Json
        $answer = @{ Url = $config.registration.formUrl }
        Mock Invoke-WebRequest { [pscustomobject]@{ BaseResponse = @{ ResponseUri = [uri]$answer.Url } } } -ModuleName Remote
    }

    It 'submits the answers, the branch and the user name, each in its field of the form' {
        Send-Registration $config @{ email = 'dana@example.com' }
        Should -Invoke Invoke-WebRequest -ModuleName Remote -Times 1 -Exactly -ParameterFilter {
            "$Uri" -eq 'https://docs.google.com/forms/d/e/x/formResponse' -and $Method -eq 'Post' -and
            $Body['entry.1'] -eq 'dana@example.com' -and $Body['entry.2'] -eq 'feat/x' -and $Body['entry.3'] -eq $env:USERNAME
        }
    }

    It 'fails when the form leads to another page' {
        $answer.Url = 'https://docs.google.com/forms/d/e/x/closedform'
        { Send-Registration $config @{ email = 'dana@example.com' } } | Should -Throw '*did not accept it*'
    }
}

Describe 'Get-RemoteFileNames' {
    BeforeEach {
        $listing = '[{"name":"1.jpg","type":"file"},{"name":"2.png","type":"file"},{"name":"old","type":"dir"}]'
        Mock Invoke-WebRequest { [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($listing)) } } -ModuleName Remote
        $config = '{ "github": { "username": "user", "repository": "repo", "branch": "feat/x" } }' | ConvertFrom-Json
    }

    It 'also lists the subfolders with -Recurse, as paths relative to the folder' {
        Mock Invoke-WebRequest {
            $json = if ($Uri -like '*/contents/backgrounds/old?ref=*') { '[{"name":"3.png","type":"file"}]' }
            elseif ($Uri -like '*/contents/backgrounds?ref=*') { '[{"name":"1.jpg","type":"file"},{"name":"old","type":"dir"}]' }
            else { throw "Unexpected $Uri" }
            [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($json)) }
        } -ModuleName Remote

        Get-RemoteFileNames $config 'backgrounds' -Recurse | Should -Be '1.jpg', 'old/3.png'
        Get-RemoteFileNames $config 'backgrounds' | Should -Be '1.jpg'
    }

    It 'stops at a folder with too many subfolders' {
        Mock Invoke-WebRequest {
            [pscustomobject]@{ RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('[{"name":"deeper","type":"dir"}]')) }
        } -ModuleName Remote

        { Get-RemoteFileNames $config 'backgrounds' -Recurse } | Should -Throw '*more than 40 folders*'
    }

    It 'lists the files of the folder on the configured branch, not its subfolders' {
        Get-RemoteFileNames $config 'backgrounds' | Should -Be '1.jpg', '2.png'
        Should -Invoke Invoke-WebRequest -ModuleName Remote -ParameterFilter {
            $Uri -eq 'https://api.github.com/repos/user/repo/contents/backgrounds?ref=feat%2Fx'
        }
    }
}
