BeforeDiscovery {
    # They change the wallpaper and the lock screen for real, so not on your own computer.
    $onRunner = [bool]$env:GITHUB_ACTIONS
}

BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Wallpaper.psm1" -Force
    Add-Type -AssemblyName System.Drawing
    $picture = Join-Path $TestDrive 'picture.png'
    $bitmap = [Drawing.Bitmap]::new(300, 200)
    try { $bitmap.Save($picture, [Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
}

Describe 'Set-DesktopWallpaper' {
    It 'shows the picture, and removes it' -Skip:(-not $onRunner) {
        Set-DesktopWallpaper $picture
        (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper | Should -Be $picture
        Set-DesktopWallpaper ''
        (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper | Should -BeNullOrEmpty
    }

    It 'fails when Windows rejects it' {
        Mock Send-DesktopWallpaper { $false } -ModuleName Wallpaper
        { Set-DesktopWallpaper $picture } | Should -Throw '*rejected the desktop wallpaper*'
    }
}

Describe 'Set-LockScreenImage' {
    It 'shows the picture' -Skip:(-not $onRunner) {
        { Set-LockScreenImage $picture } | Should -Not -Throw
    }

    It 'fails before calling Windows when the image is missing' {
        { Set-LockScreenImage (Join-Path $TestDrive 'missing.png') } | Should -Throw '*missing.png*'
    }

    It 'fails in a 32-bit process of a 64-bit Windows' {
        Mock Test-Is32BitOn64Bit { $true } -ModuleName Wallpaper
        { Set-LockScreenImage $picture } | Should -Throw '*64-bit PowerShell*'
    }

    It 'does not wait for Windows for ever' {
        InModuleScope Wallpaper {
            Add-Type -AssemblyName System.Runtime.WindowsRuntime
            $never = [Threading.Tasks.TaskCompletionSource[bool]]::new().Task
            $run = [Runtime.InteropServices.WindowsRuntime.AsyncInfo].GetMethods() | Where-Object { $_.Name -eq 'Run' -and -not $_.IsGenericMethod }
            $operation = $run.Invoke($null, @([Func[Threading.CancellationToken, Threading.Tasks.Task]] { $never }))
            { Wait-WinRT $operation -Seconds 1 } | Should -Throw '*did not answer within 1 seconds*'
        }
    }
}
