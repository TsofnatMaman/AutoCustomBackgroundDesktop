Add-Type -AssemblyName System.Drawing

$MaxPixels = 120000000

function Test-ImageBytes([byte[]]$Bytes) {
    # True when the bytes are a readable image of a reasonable size.
    $stream = [IO.MemoryStream]::new($Bytes)
    try {
        $image = [Drawing.Image]::FromStream($stream, $false, $true)
        try { return [long]$image.Width * $image.Height -le $MaxPixels } finally { $image.Dispose() }
    }
    catch { return $false }
    finally { $stream.Dispose() }
}

function Export-WallpaperImage([byte[]]$Bytes, [string]$OutputPath) {
    # Saves the image as PNG, the one format Windows takes for the desktop and the lock screen.
    $stream = [IO.MemoryStream]::new($Bytes)
    try {
        $image = [Drawing.Image]::FromStream($stream)
        try { $image.Save($OutputPath, [Drawing.Imaging.ImageFormat]::Png) } finally { $image.Dispose() }
    }
    finally { $stream.Dispose() }
}

Export-ModuleMember -Function Test-ImageBytes, Export-WallpaperImage
