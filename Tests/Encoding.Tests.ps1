Describe "PowerShell source encoding" {
    It "files with non-ASCII text start with a UTF-8 BOM" {
        # Windows PowerShell 5.1 reads BOM-less files as ANSI, which garbles Hebrew
        # text and can turn bytes into quote characters that break parsing.
        $root = Join-Path $PSScriptRoot ".."
        $bad = @()
        foreach ($file in Get-ChildItem -Path (Join-Path $root "Src"), (Join-Path $root "Tests") -Recurse -File -Include *.ps1, *.psm1) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            $nonAscii = $false
            foreach ($b in $bytes) { if ($b -gt 127) { $nonAscii = $true; break } }
            if ($nonAscii -and -not $hasBom) { $bad += $file.Name }
        }
        ($bad -join ", ") | Should -BeNullOrEmpty
    }
}
