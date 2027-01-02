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
    # Burns the Hebrew date into a small label in the bottom-left corner -- sized to the
    # text, not a bar across the image -- and raised clear of the bottom edge so a taskbar
    # there does not cover it.
    $graphics = [Drawing.Graphics]::FromImage($Image)
    try {
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $fontSize = [Math]::Max(12, [single]$Image.Height * 0.016)
        $font = [Drawing.Font]::new('Segoe UI', $fontSize, [Drawing.FontStyle]::Bold)
        $format = [Drawing.StringFormat]::new([Drawing.StringFormatFlags]::DirectionRightToLeft)
        $format.Alignment = [Drawing.StringAlignment]::Center
        $format.LineAlignment = [Drawing.StringAlignment]::Center
        try {
            $padding = $fontSize * 0.7
            $textSize = $graphics.MeasureString($Text, $font)
            $boxWidth = $textSize.Width + 2 * $padding
            $boxHeight = $textSize.Height + 2 * $padding
            $left = [single]$Image.Width * 0.015
            $bottomClearance = [single]$Image.Height * 0.055   # clear of a typical taskbar
            $box = [Drawing.RectangleF]::new($left, $Image.Height - $bottomClearance - $boxHeight, $boxWidth, $boxHeight)

            $fill = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(150, 0, 0, 0))
            try { $graphics.FillRectangle($fill, $box) } finally { $fill.Dispose() }

            $brush = [Drawing.SolidBrush]::new([Drawing.Color]::White)
            try { $graphics.DrawString($Text, $font, $brush, $box, $format) } finally { $brush.Dispose() }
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
