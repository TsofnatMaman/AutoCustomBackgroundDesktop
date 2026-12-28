Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class WallpaperNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(int action, int param, string value, int flags);
}
'@

function Send-DesktopWallpaper([string]$Path) {
    # Returns whether Windows took it.
    $SPI_SETDESKWALLPAPER = 0x14
    $SAVE_AND_NOTIFY = 0x3
    return [WallpaperNative]::SystemParametersInfo($SPI_SETDESKWALLPAPER, 0, $Path, $SAVE_AND_NOTIFY)
}

function Set-DesktopWallpaper([string]$Path) {
    # An empty path removes the wallpaper.
    if (-not (Send-DesktopWallpaper $Path)) {
        throw "Windows rejected the desktop wallpaper (error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))."
    }
}

function Test-Is32BitOn64Bit { [Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess }

function Set-LockScreenImage([string]$Path) {
    # Uses the per-user Windows Runtime API; no policies or system files are changed.
    if (Test-Is32BitOn64Bit) {
        throw 'The lock screen can only be changed from 64-bit PowerShell.'
    }
    $fullPath = (Resolve-Path -LiteralPath $Path).ProviderPath
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $storageFile = [Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
    $lockScreen = [Windows.System.UserProfile.LockScreen,Windows.System.UserProfile,ContentType=WindowsRuntime]

    $file = Wait-WinRT ($storageFile::GetFileFromPathAsync($fullPath)) $storageFile
    Wait-WinRT ($lockScreen::SetImageFileAsync($file))
}

function Wait-WinRT($Operation, [type]$ResultType, [int]$Seconds = 30) {
    # Windows PowerShell cannot await WinRT operations, so convert them to .NET tasks.
    $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 }
    if ($ResultType) {
        $asTask = ($asTask | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' }).MakeGenericMethod($ResultType)
    }
    else {
        $asTask = $asTask | Where-Object { $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' }
    }
    $task = $asTask.Invoke($null, @($Operation))
    if (-not $task.Wait($Seconds * 1000)) { throw "Windows did not answer within $Seconds seconds." }
    return $task.GetAwaiter().GetResult()
}

Export-ModuleMember -Function Set-DesktopWallpaper, Set-LockScreenImage
