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

function Add-DateLabel($Image, [string]$Text) {
    # Burns a line of right-to-left text (the Hebrew date) along the bottom of the image, on
    # a dark bar so it reads over any background.
    $graphics = [Drawing.Graphics]::FromImage($Image)
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $fontSize = [Math]::Max(14, [single]$Image.Height * 0.022)
        $font = [Drawing.Font]::new('Segoe UI', $fontSize, [Drawing.FontStyle]::Bold)
        $format = [Drawing.StringFormat]::new([Drawing.StringFormatFlags]::DirectionRightToLeft)
        $format.Alignment = [Drawing.StringAlignment]::Far
        $format.LineAlignment = [Drawing.StringAlignment]::Far
        try {
            $margin = $Image.Width * 0.03
            $barHeight = $graphics.MeasureString($Text, $font).Height + $fontSize
            $bar = [Drawing.RectangleF]::new(0, $Image.Height - $barHeight, $Image.Width, $barHeight)
            $fill = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(130, 0, 0, 0))
            try { $graphics.FillRectangle($fill, $bar) } finally { $fill.Dispose() }

            $area = [Drawing.RectangleF]::new($margin, $bar.Y, $Image.Width - 2 * $margin, $bar.Height)
            $brush = [Drawing.SolidBrush]::new([Drawing.Color]::White)
            try { $graphics.DrawString($Text, $font, $brush, $area, $format) } finally { $brush.Dispose() }
        }
        finally { $font.Dispose(); $format.Dispose() }
    }
    finally { $graphics.Dispose() }
}

function Export-WallpaperImage([byte[]]$Bytes, [string]$OutputPath, [string]$DateLabel) {
    # Saves the image as PNG, the one format Windows takes for the desktop and the lock
    # screen. With a DateLabel, draws it along the bottom first (see Add-DateLabel).
    $stream = [IO.MemoryStream]::new($Bytes)
    try {
        $image = [Drawing.Image]::FromStream($stream)
        try {
            if ($DateLabel) { Add-DateLabel $image $DateLabel }
            $image.Save($OutputPath, [Drawing.Imaging.ImageFormat]::Png)
        }
        finally { $image.Dispose() }
    }
    finally { $stream.Dispose() }
}

Export-ModuleMember -Function Test-ImageBytes, Export-WallpaperImage
