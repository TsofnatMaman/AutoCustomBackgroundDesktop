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

Describe 'Export-CountdownImage' {
    It 'writes a PNG with the text from a <Name> image' -TestCases @(
        @{ Name = 'Jpeg' }
        @{ Name = 'Png' }
    ) {
        $base = Join-Path $TestDrive "base.$Name"
        $output = Join-Path $TestDrive 'wallpaper.png'
        New-TestImage $base ([Drawing.Imaging.ImageFormat]::$Name)

        Export-CountdownImage $base $output 'עוד 5 ימים'

        $bytes = [IO.File]::ReadAllBytes($output)
        [BitConverter]::ToString($bytes, 0, 4) | Should -Be '89-50-4E-47'
    }

    It 'fails without touching the output when the base is not an image' {
        $base = Join-Path $TestDrive 'broken.jpg'
        $output = Join-Path $TestDrive 'kept.png'
        Set-Content $base 'not an image'
        Set-Content $output 'old'

        { Export-CountdownImage $base $output 'text' } | Should -Throw
        Get-Content $output | Should -Be 'old'
    }
}
