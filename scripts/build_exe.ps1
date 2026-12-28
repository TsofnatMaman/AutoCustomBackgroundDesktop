# Builds install.exe and uninstall.exe from Src/install.ps1 and Src/uninstall.ps1 with the
# ps2exe module. An EXE has no folder of scripts beside it, so the line that loads
# Src/SetupWindow.ps1 is replaced with the file's code. Used by build-exe.yml and by the
# end-to-end test.
param([string]$OutDir = 'release')

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$build = Join-Path ([IO.Path]::GetTempPath()) "wallpaper_countdown_build_$([guid]::NewGuid())"
New-Item -ItemType Directory -Force -Path $build, $OutDir | Out-Null
# An earlier build must not pass for this one.
Get-Item "$OutDir/install.exe", "$OutDir/uninstall.exe" -ErrorAction Ignore | Remove-Item -Force

$loader = '. "$PSScriptRoot\SetupWindow.ps1"'
$windowCode = Get-Content "$root/Src/SetupWindow.ps1" -Raw -Encoding UTF8
foreach ($name in 'install', 'uninstall') {
    $script = Get-Content "$root/Src/$name.ps1" -Raw -Encoding UTF8
    if (-not $script.Contains($loader)) { throw "Src/$name.ps1 does not load SetupWindow.ps1" }
    # UTF-8 with a BOM, which Windows PowerShell needs for the Hebrew text.
    [IO.File]::WriteAllText("$build/$name.ps1", $script.Replace($loader, $windowCode), [Text.UTF8Encoding]::new($true))
}

Invoke-ps2exe "$build/install.ps1" "$OutDir/install.exe" -noConsole -iconFile "$root/Src/icons/install.ico" -title 'Wallpaper Installer' -description 'Installs the countdown wallpaper'
Invoke-ps2exe "$build/uninstall.ps1" "$OutDir/uninstall.exe" -noConsole -iconFile "$root/Src/icons/uninstall.ico" -title 'Wallpaper Uninstaller' -description 'Removes the countdown wallpaper'
Remove-Item -LiteralPath $build -Recurse -Force

# ps2exe can fail without an error that stops this script.
foreach ($name in 'install', 'uninstall') {
    if (-not (Test-Path "$OutDir/$name.exe")) { throw "$name.exe was not built." }
}
