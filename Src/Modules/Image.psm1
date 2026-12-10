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

function Export-CountdownImage([string]$BasePath, [string]$OutputPath, [string]$Text) {
    # Draws $Text in the middle of the image, with a shadow on a dark translucent box,
    # and saves the result as PNG.
    $source = [Drawing.Image]::FromFile($BasePath)
    try { $bitmap = [Drawing.Bitmap]::new($source) } finally { $source.Dispose() }

    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $graphics.SmoothingMode = 'HighQuality'
        $graphics.TextRenderingHint = 'AntiAlias'
        $font = [Drawing.Font]::new('David', 72, [Drawing.FontStyle]::Bold)
        $boxBrush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(120, 0, 0, 0))
        $shadowBrush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(150, 0, 0, 0))
        $centered = [Drawing.StringFormat]::new()
        $centered.Alignment = 'Center'
        $centered.LineAlignment = 'Center'

        $size = $graphics.MeasureString($Text, $font)
        $x = $bitmap.Width / 2
        $y = $bitmap.Height / 2
        $padding = 30
        $box = [Drawing.RectangleF]::new($x - $size.Width / 2 - $padding, $y - $size.Height / 2 - $padding, $size.Width + 2 * $padding, $size.Height + 2 * $padding)

        $graphics.FillRectangle($boxBrush, $box)
        $graphics.DrawString($Text, $font, $shadowBrush, [Drawing.PointF]::new($x + 4, $y + 4), $centered)
        $graphics.DrawString($Text, $font, [Drawing.Brushes]::White, [Drawing.PointF]::new($x, $y), $centered)
        $bitmap.Save($OutputPath, [Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        foreach ($item in $centered, $shadowBrush, $boxBrush, $font, $graphics, $bitmap) {
            if ($item) { $item.Dispose() }
        }
    }
}

Export-ModuleMember -Function Test-ImageBytes, Export-CountdownImage
