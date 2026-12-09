BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Remote.psm1" -Force
}

Describe 'Get-RawUrl' {
    It 'points at the configured repository and branch' {
        $config = '{ "github": { "username": "user", "repository": "repo", "branch": "feat/x" } }' | ConvertFrom-Json
        Get-RawUrl $config 'Src/config.json' | Should -Be 'https://raw.githubusercontent.com/user/repo/feat/x/Src/config.json'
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
