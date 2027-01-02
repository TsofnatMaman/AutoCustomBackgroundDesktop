BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Image.psm1" -Force

    function New-TestImage([string]$Path, [Drawing.Imaging.ImageFormat]$Format) {
        $bitmap = [Drawing.Bitmap]::new(300, 200)
        try { $bitmap.Save($Path, $Format) } finally { $bitmap.Dispose() }
    }
}

Describe 'Test-ImageBytes' {
    It 'accepts an image' {
        $path = Join-Path $TestDrive 'image.jpg'
        New-TestImage $path ([Drawing.Imaging.ImageFormat]::Jpeg)
        Test-ImageBytes ([IO.File]::ReadAllBytes($path)) | Should -BeTrue
    }

    It 'rejects other bytes' {
        Test-ImageBytes ([Text.Encoding]::UTF8.GetBytes('not an image')) | Should -BeFalse
    }
}

Describe 'Export-WallpaperImage' {
    It 'writes a PNG from a <Name> image' -TestCases @(
        @{ Name = 'Jpeg' }
        @{ Name = 'Png' }
    ) {
        $base = Join-Path $TestDrive "base.$Name"
        $output = Join-Path $TestDrive 'wallpaper.png'
        New-TestImage $base ([Drawing.Imaging.ImageFormat]::$Name)

        Export-WallpaperImage ([IO.File]::ReadAllBytes($base)) $output

        $bytes = [IO.File]::ReadAllBytes($output)
        [BitConverter]::ToString($bytes, 0, 4) | Should -Be '89-50-4E-47'
    }

    It 'fails without touching the output when the bytes are not an image' {
        $output = Join-Path $TestDrive 'kept.png'
        Set-Content $output 'old'

        { Export-WallpaperImage ([Text.Encoding]::UTF8.GetBytes('not an image')) $output } | Should -Throw
        Get-Content $output | Should -Be 'old'
    }

    function Get-NonWhiteBounds($Bitmap) {
        # The bounding box of every pixel that isn't pure white, or $null if there is none.
        # Used instead of a hard-coded pixel so the test doesn't depend on exact font metrics.
        $white = [Drawing.Color]::FromArgb(255, 255, 255, 255)
        $minX = $minY = [int]::MaxValue
        $maxX = $maxY = -1
        for ($y = 0; $y -lt $Bitmap.Height; $y++) {
            for ($x = 0; $x -lt $Bitmap.Width; $x++) {
                if ($Bitmap.GetPixel($x, $y) -ne $white) {
                    if ($x -lt $minX) { $minX = $x }
                    if ($x -gt $maxX) { $maxX = $x }
                    if ($y -lt $minY) { $minY = $y }
                    if ($y -gt $maxY) { $maxY = $y }
                }
            }
        }
        if ($maxX -lt 0) { return $null }
        [pscustomobject]@{ MinX = $minX; MaxX = $maxX; MinY = $minY; MaxY = $maxY }
    }

    It 'draws a small label in the bottom-left corner with a DateLabel, and none without one' {
        $base = Join-Path $TestDrive 'plain.png'
        $withLabel = Join-Path $TestDrive 'with-label.png'
        $withoutLabel = Join-Path $TestDrive 'without-label.png'
        $bitmap = [Drawing.Bitmap]::new(300, 200)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $graphics.Clear([Drawing.Color]::White)
        $graphics.Dispose()
        $bitmap.Save($base, [Drawing.Imaging.ImageFormat]::Png)
        $bitmap.Dispose()
        $bytes = [IO.File]::ReadAllBytes($base)

        Export-WallpaperImage $bytes $withLabel 'כ״ב בכסלו תשפ״ז'
        Export-WallpaperImage $bytes $withoutLabel

        $labelled = [Drawing.Bitmap]::new($withLabel)
        $plain = [Drawing.Bitmap]::new($withoutLabel)
        try {
            $bounds = Get-NonWhiteBounds $labelled
            $bounds | Should -Not -BeNullOrEmpty                # something was drawn
            $bounds.MinX | Should -BeLessThan ($labelled.Width * 0.4)    # anchored to the left...
            $bounds.MaxX | Should -BeLessThan ($labelled.Width * 0.6)    # ...not a bar across the whole width
            $bounds.MaxY | Should -BeLessThan ($labelled.Height - 1)     # clear of the very bottom edge
            Get-NonWhiteBounds $plain | Should -BeNullOrEmpty
        }
        finally { $labelled.Dispose(); $plain.Dispose() }
    }
}
