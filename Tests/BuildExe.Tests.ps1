BeforeAll {
    $script = "$PSScriptRoot/../scripts/build_exe.ps1"
    # The module that makes the EXE files; Tests/EndToEnd.ps1 runs what it makes.
    function Invoke-ps2exe($InputFile, $OutputFile, [switch]$noConsole, $iconFile, $title, $description) { }
}

Describe 'build_exe.ps1' {
    It 'builds both programs with the code of the window in them' {
        $built = @{}
        Mock Invoke-ps2exe { $built[(Split-Path $OutputFile -Leaf)] = [IO.File]::ReadAllText($InputFile) }

        & $script -OutDir (Join-Path $TestDrive 'exe')

        Join-Path $TestDrive 'exe' | Should -Exist
        $built.Keys | Sort-Object | Should -Be 'install.exe', 'uninstall.exe'
        foreach ($code in $built.Values) {
            $code | Should -Match 'function New-SetupWindow'
            $code | Should -Not -Match '\. "\$PSScriptRoot\\SetupWindow\.ps1"'
        }
    }

    It 'fails when a program does not load the window' {
        Mock Get-Content { 'Write-Output 1' } -ParameterFilter { "$Path" -like '*install.ps1' }
        { & $script -OutDir (Join-Path $TestDrive 'exe') } | Should -Throw '*does not load SetupWindow.ps1*'
    }
}
