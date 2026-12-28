# Runs the Pester tests, and fails unless they run every command of the program. On your own
# computer the tests that would change the wallpaper are skipped, and so not all of it runs.
$ErrorActionPreference = 'Stop'
Import-Module Pester -MinimumVersion 5.7.1
$root = Split-Path $PSScriptRoot

$configuration = New-PesterConfiguration
$configuration.Run.Path = $PSScriptRoot
$configuration.Run.PassThru = $true
$configuration.Output.Verbosity = 'Detailed'
$configuration.CodeCoverage.Enabled = $true
$configuration.CodeCoverage.UseBreakpoints = $false   # much faster
$configuration.CodeCoverage.Path = @(Get-ChildItem "$root/Src", "$root/scripts" -Recurse -Include *.ps1, *.psm1 | ForEach-Object FullName)
$configuration.CodeCoverage.OutputPath = Join-Path ([IO.Path]::GetTempPath()) 'wallpaper_rotation_coverage.xml'

$result = Invoke-Pester -Configuration $configuration
$missed = @($result.CodeCoverage.CommandsMissed)
foreach ($command in $missed) { Write-Host "Not run by any test: $($command.File.Substring($root.Length + 1)):$($command.Line)  $($command.Command)" }
Write-Host "$($result.PassedCount) passed, $($result.FailedCount) failed; $($result.CodeCoverage.CommandsExecutedCount) commands run, $($missed.Count) not."
if ($result.Result -ne 'Passed' -or -not $result.CodeCoverage.CommandsExecutedCount -or $missed) { exit 1 }
