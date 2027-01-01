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
        $white = [Drawing.Color]::FromArgb(255, 255, 255, 255)

        Export-WallpaperImage $bytes $withLabel 'כ״ב בכסלו תשפ״ז'
        Export-WallpaperImage $bytes $withoutLabel

        $labelled = [Drawing.Bitmap]::new($withLabel)
        $plain = [Drawing.Bitmap]::new($withoutLabel)
        try {
            $labelled.GetPixel(20, 170) | Should -Not -Be $white            # inside the corner label
            $labelled.GetPixel(280, 170) | Should -Be $white                # not a bar across the whole width
            $labelled.GetPixel(20, 198) | Should -Be $white                 # clear of the very bottom edge
            $plain.GetPixel(20, 170) | Should -Be $white
        }
        finally { $labelled.Dispose(); $plain.Dispose() }
    }
}
