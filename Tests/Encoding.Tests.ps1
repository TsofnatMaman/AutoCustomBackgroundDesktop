BeforeDiscovery {
    $files = Get-ChildItem "$PSScriptRoot/../Src", $PSScriptRoot -Recurse -Include *.ps1, *.psm1 |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
}

Describe 'PowerShell source files' {
    It '<Name> parses' -TestCases $files {
        $errors = $null
        [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }

    It '<Name> starts with a UTF-8 BOM if it has non-ASCII text' -TestCases $files {
        # Windows PowerShell 5.1 reads files without a BOM as ANSI, which garbles Hebrew.
        $bytes = [IO.File]::ReadAllBytes($Path)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $isAscii = -not ($bytes | Where-Object { $_ -gt 127 })
        ($hasBom -or $isAscii) | Should -BeTrue
    }
}
