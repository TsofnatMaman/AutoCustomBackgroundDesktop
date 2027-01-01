# The window of install.ps1 and uninstall.ps1: a colored header with the title and the
# current step, a page in the middle, and a status line and buttons at the bottom. Also
# runs a list of steps, with or without the window, and holds the page that asks for the
# access key, which Modules/KeyPrompt.psm1 shows too. scripts/build_exe.ps1 copies this file
# into both EXE files; the scripts that use it define Write-Log and $Window.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# The look: a navy header gradient with soft glows, the sunrise accent line, rounded cards,
# orange buttons and a numbered timeline of steps.
$Palette = @{
    Navy = '#08193f'; Blue = '#1463e6'; Purple = '#7b3fe4'; Pink = '#ff4f8b'; Orange = '#ff6a13'; Sun = '#ffb81c'
    Green = '#12783b'; Red = '#b42318'; Gray = '#55627f'; Text = '#0e1a3b'; White = '#ffffff'
    Bg = '#f4f7fd'; Line = '#dde5f4'; Light = '#eef2fa'; Dark = '#0a1535'
}
$Sunrise = @{ Colors = '#1463e6', '#7b3fe4', '#ff4f8b', '#ff6a13', '#ffb81c'; Positions = 0, .38, .68, .88, 1 }

function Get-Color([string]$Name, [int]$Alpha = 255) {
    # A name from $Palette, or a color such as '#1463e6'.
    $html = if ($Name.StartsWith('#')) { $Name } else { $Palette[$Name] }
    return [Drawing.Color]::FromArgb($Alpha, [Drawing.ColorTranslator]::FromHtml($html))
}

function New-Font([float]$Size, [switch]$Bold) {
    $style = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    return [Drawing.Font]::new('Segoe UI', $Size, $style)
}

function Set-DoubleBuffered($Control) {
    # Painted controls would otherwise flicker as they change.
    [Windows.Forms.Control].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance, NonPublic').SetValue($Control, $true, $null)
}

# --- Painting -----------------------------------------------------------------------
# Text is drawn with TextRenderer, as the window's own controls draw theirs.

function New-RoundedPath([single]$X, [single]$Y, [single]$Width, [single]$Height, [single]$Radius) {
    $d = [Math]::Min(2 * $Radius, [Math]::Min($Width, $Height))
    $path = [Drawing.Drawing2D.GraphicsPath]::new()
    $path.AddArc($X, $Y, $d, $d, 180, 90)
    $path.AddArc($X + $Width - $d, $Y, $d, $d, 270, 90)
    $path.AddArc($X + $Width - $d, $Y + $Height - $d, $d, $d, 0, 90)
    $path.AddArc($X, $Y + $Height - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function New-GradientBrush([Drawing.RectangleF]$Area, [string[]]$Colors, [single]$Angle, [single[]]$Positions) {
    # $Angle in degrees, clockwise from left to right.
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($Area, (Get-Color $Colors[0]), (Get-Color $Colors[-1]), $Angle)
    if ($Colors.Count -gt 2) {
        if (-not $Positions) { $Positions = 0..($Colors.Count - 1) | ForEach-Object { $_ / ($Colors.Count - 1) } }
        $blend = [Drawing.Drawing2D.ColorBlend]::new($Colors.Count)
        $blend.Colors = [Drawing.Color[]]@($Colors | ForEach-Object { Get-Color $_ })
        $blend.Positions = [single[]]$Positions
        $brush.InterpolationColors = $blend
    }
    return $brush
}

function New-SunriseBrush([Drawing.RectangleF]$Area) {
    return New-GradientBrush $Area $Sunrise.Colors 0 $Sunrise.Positions
}

function Add-Glow($Graphics, [single]$CenterX, [single]$CenterY, [single]$Width, [single]$Height, [string]$Color, [int]$Alpha) {
    # A soft round light.
    $path = [Drawing.Drawing2D.GraphicsPath]::new()
    $path.AddEllipse($CenterX - $Width / 2, $CenterY - $Height / 2, $Width, $Height)
    $brush = [Drawing.Drawing2D.PathGradientBrush]::new($path)
    $brush.CenterColor = Get-Color $Color $Alpha
    $brush.SurroundColors = [Drawing.Color[]]@(Get-Color $Color 0)
    $Graphics.FillPath($brush, $path)
    $brush.Dispose()
    $path.Dispose()
}

function Clear-Corners($Control, $Graphics) {
    # A rounded control first fills its corners with its parent's color.
    $brush = [Drawing.SolidBrush]::new($Control.Parent.BackColor)
    $Graphics.FillRectangle($brush, $Control.ClientRectangle)
    $brush.Dispose()
}

function Write-Centered($Graphics, [string]$Text, $Font, [Drawing.Rectangle]$Area, [Drawing.Color]$Color) {
    $flags = [Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, NoPadding'
    [Windows.Forms.TextRenderer]::DrawText($Graphics, $Text, $Font, $Area, $Color, $flags)
}

function Write-Header($Panel, $Graphics) {
    $Graphics.SmoothingMode = 'AntiAlias'
    $area = [Drawing.RectangleF]$Panel.ClientRectangle
    $base = New-GradientBrush $area '#06143a', '#0b2a6b', '#12388a' 20
    $Graphics.FillRectangle($base, $area)
    $base.Dispose()
    Add-Glow $Graphics ($area.Width * .78) 0 ($area.Width * .7) ($area.Height * 2.6) Purple 150
    Add-Glow $Graphics $area.Width $area.Height ($area.Width * .6) ($area.Height * 2.4) Orange 120
    Add-Glow $Graphics 0 0 ($area.Width * .6) ($area.Height * 2.4) Blue 150

    # The header's faint grid.
    $grid = [Drawing.Pen]::new((Get-Color White 14))
    for ($x = 23; $x -lt $area.Width; $x += 46) { $Graphics.DrawLine($grid, $x, 0, $x, $area.Height) }
    for ($y = 23; $y -lt $area.Height; $y += 46) { $Graphics.DrawLine($grid, 0, $y, $area.Width, $y) }
    $grid.Dispose()

    $accent = New-SunriseBrush ([Drawing.RectangleF]::new(0, $area.Height - 4, $area.Width, 4))
    $Graphics.FillRectangle($accent, 0, $area.Height - 4, $area.Width, 4)
    $accent.Dispose()
}

function Write-Card($Card, $Graphics) {
    $look = @{
        Card  = 'White', 'Line'
        Error = '#fdeeec', '#f2c4be'
    }[$Card.Tag]
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Card $Graphics
    $path = New-RoundedPath .5 .5 ($Card.Width - 1) ($Card.Height - 1) 16
    $fill = [Drawing.SolidBrush]::new((Get-Color $look[0]))
    $border = [Drawing.Pen]::new((Get-Color $look[1]))
    $Graphics.FillPath($fill, $path)
    $Graphics.DrawPath($border, $path)
    $fill.Dispose(); $border.Dispose(); $path.Dispose()
}

function Write-Button($Button, $Graphics) {
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Button $Graphics
    $area = [Drawing.RectangleF]::new(1, 1, $Button.Width - 2, $Button.Height - 2)
    $path = New-RoundedPath $area.X $area.Y $area.Width $area.Height 12
    if ($Button.Tag.Primary) {
        $fill = if ($Button.Enabled) { New-GradientBrush $area '#ff8a2b', '#ff6a13', '#ff4f8b' 30 0, .5, 1 }
                else { [Drawing.SolidBrush]::new((Get-Color '#c5cde0')) }
        $Graphics.FillPath($fill, $path)
        $fill.Dispose()
        if ($Button.Tag.Hover -and $Button.Enabled) {
            $light = [Drawing.SolidBrush]::new((Get-Color White 36))
            $Graphics.FillPath($light, $path)
            $light.Dispose()
        }
        $color = Get-Color White
    }
    else {
        $fill = [Drawing.SolidBrush]::new((Get-Color White))
        $border = [Drawing.Pen]::new((Get-Color $(if ($Button.Tag.Hover) { 'Blue' } else { '#c8d3ea' })), 1.5)
        $Graphics.FillPath($fill, $path)
        $Graphics.DrawPath($border, $path)
        $fill.Dispose(); $border.Dispose()
        $color = Get-Color Text
    }
    $path.Dispose()
    Write-Centered $Graphics $Button.Text $Button.Font $Button.ClientRectangle $color
}

function Write-ProgressBar($Bar, $Graphics) {
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Bar $Graphics
    $area = [Drawing.RectangleF]::new(0, 0, $Bar.Width, $Bar.Height)
    $track = New-RoundedPath 0 0 $area.Width $area.Height ($area.Height / 2)
    $empty = [Drawing.SolidBrush]::new((Get-Color Line))
    $Graphics.FillPath($empty, $track)
    $empty.Dispose()

    if ($Bar.Tag.Marquee) { $from = ($Bar.Tag.Offset - .3) * $area.Width; $width = .3 * $area.Width }
    else { $from = 0; $width = $area.Width * $Bar.Tag.Value / 100 }
    # Fills from the right, the way Hebrew reads.
    if ($Bar.RightToLeft -eq 'Yes') { $from = $area.Width - $from - $width }
    if ($width -gt 0) {
        $Graphics.SetClip($track)
        $fill = New-SunriseBrush $area
        $Graphics.FillRectangle($fill, [single]$from, 0, [single]$width, $area.Height)
        $fill.Dispose()
        $Graphics.ResetClip()
    }
    $track.Dispose()
}

function Write-StepMarker($Marker, $Graphics) {
    # A numbered circle on the timeline that joins the steps.
    $Graphics.SmoothingMode = 'AntiAlias'
    $step = $Marker.Tag
    $x = $Marker.Width / 2; $y = $Marker.Height / 2; $r = 14
    $line = [Drawing.Pen]::new((Get-Color '#d3ddf0'), 3)
    if ($step.Index -gt 0) { $Graphics.DrawLine($line, $x, 0, $x, $y) }
    if ($step.Index -lt $step.Count - 1) { $Graphics.DrawLine($line, $x, $y, $x, $Marker.Height) }
    $line.Dispose()

    $circle = [Drawing.RectangleF]::new($x - $r, $y - $r, 2 * $r, 2 * $r)
    $look = @{
        Pending = $null, "$($step.Index + 1)", 'Gray'
        Active  = 'Active', "$($step.Index + 1)", 'White'
        Done    = 'Green', '✓', 'White'
        Skipped = '#e3e8f2', '–', 'Gray'
        Failed  = 'Red', '✕', 'White'
    }[$step.State]
    if ($look[0] -eq 'Active') {
        Add-Glow $Graphics $x $y (2 * $r + 14) (2 * $r + 14) Blue 110
        $fill = New-GradientBrush $circle 'Blue', 'Purple' 45
    }
    elseif ($look[0]) { $fill = [Drawing.SolidBrush]::new((Get-Color $look[0])) }
    else { $fill = [Drawing.SolidBrush]::new((Get-Color White)) }
    $Graphics.FillEllipse($fill, $circle)
    $fill.Dispose()
    if (-not $look[0]) {
        $ring = [Drawing.Pen]::new((Get-Color '#c3cee6'), 2)
        $Graphics.DrawEllipse($ring, $circle)
        $ring.Dispose()
    }
    $text = [Drawing.Rectangle]::new([int]($x - $r), [int]($y - $r), 2 * $r, 2 * $r)
    Write-Centered $Graphics $look[1] (New-Font 10 -Bold) $text (Get-Color $look[2])
}

function Write-Option($Option, $Graphics) {
    # A choice as a whole row: a rounded box at the right with a check mark, then its text.
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Option $Graphics
    $on = $Option.Checked
    $row = New-RoundedPath 1 1 ($Option.Width - 2) ($Option.Height - 2) 12
    $fill = [Drawing.SolidBrush]::new((Get-Color $(if ($on) { '#eef3fe' } else { 'White' })))
    $edge = if ($on) { 'Blue' } elseif ($Option.Tag.Hover) { '#9fb6e6' } else { '#d3ddf0' }
    $border = [Drawing.Pen]::new((Get-Color $edge), $(if ($on) { 1.5 } else { 1 }))
    $Graphics.FillPath($fill, $row)
    $Graphics.DrawPath($border, $row)
    $fill.Dispose(); $border.Dispose(); $row.Dispose()

    $size = 22
    $box = [Drawing.RectangleF]::new($Option.Width - 16 - $size, ($Option.Height - $size) / 2, $size, $size)
    $square = New-RoundedPath $box.X $box.Y $box.Width $box.Height 7
    if ($on) {
        $fill = New-GradientBrush $box 'Blue', 'Purple' 45
        $Graphics.FillPath($fill, $square)
        $fill.Dispose()
        $tick = [Drawing.Pen]::new((Get-Color White), 2.4)
        $tick.StartCap = $tick.EndCap = 'Round'
        $tick.LineJoin = 'Round'
        $Graphics.DrawLines($tick, [Drawing.PointF[]]@(
                [Drawing.PointF]::new($box.X + 6, $box.Y + 11.5)
                [Drawing.PointF]::new($box.X + 9.5, $box.Y + 15)
                [Drawing.PointF]::new($box.X + 16, $box.Y + 7.5)))
        $tick.Dispose()
    }
    else {
        $fill = [Drawing.SolidBrush]::new((Get-Color White))
        $ring = [Drawing.Pen]::new((Get-Color '#b4c2de'), 1.5)
        $Graphics.FillPath($fill, $square)
        $Graphics.DrawPath($ring, $square)
        $fill.Dispose(); $ring.Dispose()
    }
    $square.Dispose()

    $text = [Drawing.Rectangle]::new(14, 0, [int]$box.X - 12 - 14, $Option.Height)
    $flags = [Windows.Forms.TextFormatFlags]'Right, VerticalCenter, SingleLine, RightToLeft, EndEllipsis'
    [Windows.Forms.TextRenderer]::DrawText($Graphics, $Option.Text, $Option.Font, $text, (Get-Color Text), $flags)
}

function Write-Field($Field, $Graphics) {
    # A rounded input box; blue while typing in it, red while what it holds is not valid.
    $Graphics.SmoothingMode = 'AntiAlias'
    Clear-Corners $Field $Graphics
    $path = New-RoundedPath 1 1 ($Field.Width - 2) ($Field.Height - 2) 10
    $edge = if (-not $Field.Tag.Valid) { 'Red' } elseif ($Field.Tag.Focused) { 'Blue' } else { '#c8d3ea' }
    $fill = [Drawing.SolidBrush]::new((Get-Color White))
    $border = [Drawing.Pen]::new((Get-Color $edge), $(if ($Field.Tag.Focused -or -not $Field.Tag.Valid) { 2 } else { 1.5 }))
    $Graphics.FillPath($fill, $path)
    $Graphics.DrawPath($border, $path)
    $fill.Dispose(); $border.Dispose(); $path.Dispose()
}

# --- Controls -----------------------------------------------------------------------

function New-Label([string]$Text, [float]$Size = 10, [string]$Color = 'Text', [switch]$Bold) {
    # As wide as the page, with its text at the right; see New-SetupWindow.
    return New-Object Windows.Forms.Label -Property @{
        Text = $Text; AutoSize = $true; MinimumSize = [Drawing.Size]::new(580, 0); MaximumSize = [Drawing.Size]::new(580, 0)
        Font = New-Font $Size -Bold:$Bold; ForeColor = Get-Color $Color
        Margin = [Windows.Forms.Padding]::new(0, 0, 0, 10)
    }
}

function New-Card([object[]]$Controls, [ValidateSet('Card', 'Error')][string]$Style = 'Card') {
    # A rounded box around controls.
    $fill = @{ Card = 'White'; Error = '#fdeeec' }[$Style]
    $card = New-Object Windows.Forms.FlowLayoutPanel -Property @{
        FlowDirection = 'TopDown'; WrapContents = $false; AutoSize = $true; AutoSizeMode = 'GrowAndShrink'
        MinimumSize = [Drawing.Size]::new(580, 0); MaximumSize = [Drawing.Size]::new(580, 0)
        Padding = [Windows.Forms.Padding]::new(9, 14, 9, 6); Margin = [Windows.Forms.Padding]::new(0, 2, 0, 12)
        BackColor = Get-Color $fill; Tag = $Style
    }
    Set-DoubleBuffered $card
    foreach ($control in $Controls) {
        if ($control -is [Windows.Forms.Label]) { $control.MinimumSize = $control.MaximumSize = [Drawing.Size]::new(544, 0) }
    }
    $card.Controls.AddRange([Windows.Forms.Control[]]$Controls)
    $card.add_Paint({ param($card, $paint) Write-Card $card $paint.Graphics })
    return $card
}

function New-ProgressBar([switch]$Marquee) {
    $bar = New-Object Windows.Forms.Panel -Property @{
        Size = [Drawing.Size]::new(580, 10); Margin = [Windows.Forms.Padding]::new(0, 8, 0, 16)
        Tag = @{ Value = 0; Marquee = [bool]$Marquee; Offset = 0.0; Shown = $false }
    }
    Set-DoubleBuffered $bar
    $bar.add_Paint({ param($bar, $paint) Write-ProgressBar $bar $paint.Graphics })
    if ($Marquee) {
        $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 30; Tag = $bar }
        $timer.add_Tick({
            param($timer)
            $bar = $timer.Tag
            if ($bar.Parent) { $bar.Tag.Shown = $true }
            if ($bar.IsDisposed -or ($bar.Tag.Shown -and -not $bar.Parent)) { $timer.Stop(); $timer.Dispose(); return }
            $bar.Tag.Offset = ($bar.Tag.Offset + .012) % 1.3
            $bar.Invalidate()
        })
        $timer.Start()
    }
    return $bar
}

function Set-Progress($Bar, [double]$Percent) {
    $Bar.Tag.Value = $Percent
    $Bar.Invalidate()
}

function New-Button([switch]$Primary) {
    $button = New-Object Windows.Forms.Button -Property @{
        Size = [Drawing.Size]::new(132, 42); FlatStyle = 'Flat'; Font = New-Font 10.5 -Bold
        Cursor = [Windows.Forms.Cursors]::Hand; Visible = $false; BackColor = Get-Color White
        Tag = @{ Primary = [bool]$Primary; Hover = $false }
    }
    $button.FlatAppearance.BorderSize = 0
    $button.FlatAppearance.MouseOverBackColor = $button.FlatAppearance.MouseDownBackColor = Get-Color White
    $button.add_MouseEnter({ param($button) $button.Tag.Hover = $true; $button.Invalidate() })
    $button.add_MouseLeave({ param($button) $button.Tag.Hover = $false; $button.Invalidate() })
    $button.add_Paint({ param($button, $paint) Write-Button $button $paint.Graphics })
    return $button
}

function New-Option([string]$Text, [bool]$Checked) {
    # A check box drawn as a full-width row. Its text stays its name for screen readers.
    $option = New-Object Windows.Forms.CheckBox -Property @{
        Text = $Text; Checked = $Checked; AutoSize = $false; Size = [Drawing.Size]::new(544, 42)
        Font = New-Font 10.5; Cursor = [Windows.Forms.Cursors]::Hand; Margin = [Windows.Forms.Padding]::new(0, 0, 0, 8)
        Tag = @{ Hover = $false }
    }
    Set-DoubleBuffered $option
    $option.add_MouseEnter({ param($option) $option.Tag.Hover = $true; $option.Invalidate() })
    $option.add_MouseLeave({ param($option) $option.Tag.Hover = $false; $option.Invalidate() })
    $option.add_Paint({ param($option, $paint) Write-Option $option $paint.Graphics })
    return $option
}

function New-TimeField([string]$Time) {
    # A rounded box for a time of day as HH:mm. Up and down change it by 15 minutes.
    # Get-TimeField reads it: $null while what it holds is not a time.
    $field = New-Object Windows.Forms.Panel -Property @{
        Size = [Drawing.Size]::new(132, 44); Margin = [Windows.Forms.Padding]::new(0, 2, 0, 10)
        Tag = @{ Valid = $true; Focused = $false }
    }
    Set-DoubleBuffered $field
    $field.add_Paint({ param($field, $paint) Write-Field $field $paint.Graphics })
    $box = New-Object Windows.Forms.TextBox -Property @{
        Text = $Time; BorderStyle = 'None'; Font = New-Font 14 -Bold; TextAlign = 'Center'; MaxLength = 5
        RightToLeft = 'No'; BackColor = Get-Color White; ForeColor = Get-Color Text
        Location = [Drawing.Point]::new(12, 9); Width = 108
    }
    $box.add_TextChanged({
        param($box)
        $box.Parent.Tag.Valid = [bool](Get-TimeField $box.Parent)
        $box.Parent.Invalidate()
    })
    $box.add_Enter({ param($box) $box.Parent.Tag.Focused = $true; $box.Parent.Invalidate() })
    $box.add_Leave({
        param($box)
        $box.Parent.Tag.Focused = $false
        $time = Get-TimeField $box.Parent
        if ($time) { $box.Text = $time }
        $box.Parent.Invalidate()
    })
    $box.add_KeyDown({
        param($box, $key)
        $step = @{ Up = 15; Down = -15 }["$($key.KeyCode)"]
        if (-not $step) { return }
        $key.SuppressKeyPress = $true
        $time = Get-TimeField $box.Parent
        if (-not $time) { return }
        # Rounds to the quarter hour, then moves by one.
        $minutes = [int]([TimeSpan]$time).TotalMinutes
        $minutes = ([Math]::Floor($minutes / 15) * 15 + $(if ($step -gt 0 -or $minutes % 15 -eq 0) { $step } else { 0 }) + 1440) % 1440
        $box.Text = [TimeSpan]::FromMinutes($minutes).ToString('hh\:mm')
        $box.SelectAll()
    })
    $field.Controls.Add($box)
    return $field
}

function New-TextField([switch]$Secret) {
    # A rounded box for a line of text, a secret one shown as dots. The text is in $field.Controls[0].
    $field = New-Object Windows.Forms.Panel -Property @{
        Size = [Drawing.Size]::new(544, 46); Margin = [Windows.Forms.Padding]::new(0, 4, 0, 10)
        Tag = @{ Valid = $true; Focused = $false }
    }
    Set-DoubleBuffered $field
    $field.add_Paint({ param($field, $paint) Write-Field $field $paint.Graphics })
    $box = New-Object Windows.Forms.TextBox -Property @{
        UseSystemPasswordChar = [bool]$Secret; BorderStyle = 'None'; Font = New-Font 13; RightToLeft = 'No'
        BackColor = Get-Color White; ForeColor = Get-Color Text; Location = [Drawing.Point]::new(14, 10); Width = 516
    }
    $box.add_Enter({ param($box) $box.Parent.Tag.Focused = $true; $box.Parent.Invalidate() })
    $box.add_Leave({ param($box) $box.Parent.Tag.Focused = $false; $box.Parent.Invalidate() })
    $field.Controls.Add($box)
    return $field
}

function Get-TimeField($Field) {
    # The time in the field as HH:mm, or $null.
    $text = $Field.Controls[0].Text.Trim()
    if ($text -notmatch '^([01]?\d|2[0-3]):([0-5]\d)$') { return $null }
    return '{0:00}:{1}' -f [int]$Matches[1], $Matches[2]
}

function New-SetupWindow([string]$Title, [string]$IconFile) {
    # $IconFile is for a script that PowerShell runs; an EXE has no such file, and shows its own icon.
    # Coordinates are left to right, so the right-to-left places are set here and by
    # Set-Header and Set-Status: the text at the right, the main button at the far left.
    $form = New-Object Windows.Forms.Form -Property @{
        Text = $Title; ClientSize = [Drawing.Size]::new(640, 540); StartPosition = 'CenterScreen'
        FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false
        BackColor = Get-Color Bg; ForeColor = Get-Color Text; Font = New-Font 10; RightToLeft = 'Yes'; RightToLeftLayout = $true
        Icon = [Drawing.Icon]::ExtractAssociatedIcon([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
    }

    $page = New-Object Windows.Forms.FlowLayoutPanel -Property @{
        Dock = 'Fill'; FlowDirection = 'TopDown'; WrapContents = $false; BackColor = Get-Color Bg
        # A right-to-left FlowLayoutPanel puts both side paddings at the right of what it
        # holds, so each is half the room wanted there; New-Card's are the same. Controls
        # as wide as the page (580 pixels) then leave as much room at the left, and labels
        # are that wide so that their text lines up at the right.
        Padding = [Windows.Forms.Padding]::new(15, 22, 15, 8)
    }

    $header = New-Object Windows.Forms.Panel -Property @{ Dock = 'Top'; Height = 104 }
    Set-DoubleBuffered $header
    $header.add_Paint({ param($panel, $paint) Write-Header $panel $paint.Graphics })
    $heading = New-Label '' 18 White -Bold
    $heading.BackColor = [Drawing.Color]::Transparent
    $heading.MinimumSize = [Drawing.Size]::Empty
    $heading.Location = [Drawing.Point]::new(24, 14)
    # The current step, in a "pill".
    $subheading = New-Label '' 9.5 White -Bold
    $subheading.BackColor = Get-Color White 34
    $subheading.Padding = [Windows.Forms.Padding]::new(10, 3, 10, 3)
    $subheading.MinimumSize = [Drawing.Size]::Empty
    $subheading.Location = [Drawing.Point]::new(28, 60)
    $header.Controls.AddRange(@($heading, $subheading))

    $footer = New-Object Windows.Forms.Panel -Property @{ Dock = 'Bottom'; Height = 72; BackColor = Get-Color White }
    $footer.add_Paint({
        param($panel, $paint)
        $line = [Drawing.Pen]::new((Get-Color Line))
        $paint.Graphics.DrawLine($line, 0, 0, $panel.Width, 0)
        $line.Dispose()
    })
    $status = New-Label '' 9 Gray
    $status.Location = [Drawing.Point]::new(30, 27)
    $status.MinimumSize = [Drawing.Size]::Empty
    $primary = New-Button -Primary
    $primary.Location = [Drawing.Point]::new(28, 15)
    $secondary = New-Button
    $secondary.Location = [Drawing.Point]::new(172, 15)
    $footer.Controls.AddRange(@($status, $primary, $secondary))

    # The page fills what the header and footer leave, so it is added first.
    $form.Controls.AddRange(@($page, $header, $footer))

    $setup = [pscustomobject]@{
        Form = $form; Page = $page; Title = $heading; Step = $subheading; Status = $status
        Primary = $primary; Secondary = $secondary; OnPrimary = $null; OnSecondary = $null; Busy = $false
    }
    # The handlers run later, once the caller has stored the window in $Window.
    $form.AcceptButton = $primary
    $primary.add_Click({ & $Window.OnPrimary })
    $secondary.add_Click({ & $Window.OnSecondary })
    if ($IconFile -and (Test-Path -LiteralPath $IconFile)) {
        $form.Icon = [Drawing.Icon]::new($IconFile)
        Add-Type -Namespace WallpaperRotation -Name Native -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);
'@
        # Its own taskbar identity: the button then shows this icon, not PowerShell's.
        [WallpaperRotation.Native]::SetCurrentProcessExplicitAppUserModelID('WallpaperRotation') | Out-Null
        # run_hidden.vbs starts PowerShell with a hidden window, and Windows then hides the
        # first window the process shows. Showing it once more makes it appear.
        $form.add_Shown({ param($form) [WallpaperRotation.Native]::ShowWindow($form.Handle, 5) | Out-Null; $form.Activate() })
    }
    $form.add_FormClosing({ param($form, $closing) if ($Window.Busy) { $closing.Cancel = $true } })
    return $setup
}

function New-PromptWindow([string]$Title, [int]$Height) {
    # A window with which the daily run asks the user something: above the other windows, on
    # the main screen, where the installer's window is.
    $setup = New-SetupWindow $Title "$PSScriptRoot\icons\install.ico"
    $form = $setup.Form
    $form.ClientSize = [Drawing.Size]::new(640, $Height)
    $form.StartPosition = 'Manual'
    $form.TopMost = $true
    $screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = [Drawing.Point]::new($screen.X + [int](($screen.Width - $form.Width) / 2), $screen.Y + [int](($screen.Height - $form.Height) / 2))
    return $setup
}

function Set-Header([string]$Title, [string]$Step) {
    $Window.Title.Text = $Title
    $Window.Step.Text = $Step
    $Window.Step.Visible = [bool]$Step
    foreach ($label in $Window.Title, $Window.Step) { Set-AtRight $label }
}

function Set-AtRight($Label) {
    $Label.Left = $Window.Form.ClientSize.Width - 30 - $Label.PreferredSize.Width
}

function Set-Buttons([string]$Primary, [scriptblock]$OnPrimary, [string]$Secondary, [scriptblock]$OnSecondary) {
    $Window.Primary.Text = $Primary
    $Window.Primary.Visible = [bool]$Primary
    $Window.Primary.Enabled = $true
    $Window.OnPrimary = $OnPrimary
    $Window.Secondary.Text = $Secondary
    $Window.Secondary.Visible = [bool]$Secondary
    $Window.OnSecondary = $OnSecondary
}

function Show-Page([string]$Title, [string]$Step, [object[]]$Controls) {
    # Buttons are set afterwards with Set-Buttons; a page starts without any.
    Set-Header $Title $Step
    Set-Buttons
    $Window.Status.Text = ''
    $Window.Page.Controls.Clear()
    $Window.Page.Controls.AddRange([Windows.Forms.Control[]]$Controls)
    Update-Window
}

function Show-KeyPage {
    # Asks for the access key: what is typed is in $KeyBox. The caller adds the buttons.
    $script:KeyField = New-TextField -Secret
    $script:KeyBox = $KeyField.Controls[0]
    $script:KeyError = New-Label '' 9.5 Red
    $KeyBox.add_TextChanged({ $KeyError.Text = ''; $KeyField.Tag.Valid = $true; $KeyField.Invalidate(); $Window.Primary.Enabled = [bool]$KeyBox.Text.Trim() })

    Show-Page 'קוד גישה' 'התמונות מוצפנות' @(
        (New-Card @(
            (New-Label 'הזינו את קוד הגישה שקיבלתם' 11 -Bold)
            (New-Label 'הקוד נשמר רק במחשב הזה, ופותח את התמונות בכל עדכון.' 9.5 Gray)
            $KeyField
            $KeyError
        ))
    )
}

function Show-KeyError {
    $KeyError.Text = 'הקוד שגוי, נסו שוב.'
    $KeyField.Tag.Valid = $false
    $KeyField.Invalidate()
}

function Set-Status([string]$Text) {
    if ($Window) {
        $Window.Status.Text = $Text
        Set-AtRight $Window.Status
        Update-Window
    }
}

function Update-Window {
    if ($Window) { [Windows.Forms.Application]::DoEvents() }
}

function Wait-Moment([int]$Milliseconds) {
    # Keeps the window responsive while waiting.
    $until = (Get-Date).AddMilliseconds($Milliseconds)
    while ((Get-Date) -lt $until) {
        Update-Window
        Start-Sleep -Milliseconds 50
    }
}

function New-StepList([string[]]$Names) {
    $list = New-Object Windows.Forms.TableLayoutPanel -Property @{
        ColumnCount = 2; RowCount = $Names.Count; AutoSize = $true; Margin = [Windows.Forms.Padding]::new(0)
    }
    for ($i = 0; $i -lt $Names.Count; $i++) {
        $marker = New-Object Windows.Forms.Panel -Property @{
            Size = [Drawing.Size]::new(40, 42); Margin = [Windows.Forms.Padding]::new(0)
            Tag = @{ Index = $i; Count = $Names.Count; State = 'Pending' }
        }
        Set-DoubleBuffered $marker
        $marker.add_Paint({ param($marker, $paint) Write-StepMarker $marker $paint.Graphics })
        $text = New-Label $Names[$i] 11
        $text.MinimumSize = [Drawing.Size]::Empty
        $text.MaximumSize = [Drawing.Size]::new(480, 0)
        $text.Margin = [Windows.Forms.Padding]::new(10, 10, 0, 0)
        $list.Controls.AddRange(@($marker, $text))
        Set-StepState $list $i 'Pending'
    }
    return $list
}

function Set-StepState($List, [int]$Index, [string]$State) {
    $look = @{
        Pending = 'Gray', $false
        Active  = 'Text', $true
        Done    = 'Text', $false
        Skipped = 'Gray', $false
        Failed  = 'Red', $true
    }[$State]
    $marker = $List.Controls[2 * $Index]
    $text = $List.Controls[2 * $Index + 1]
    $marker.Tag.State = $State
    $marker.Invalidate()
    $text.ForeColor = Get-Color $look[0]
    $text.Font = New-Font 11 -Bold:$look[1]
}

function Invoke-Steps([object[]]$Steps, [string]$Title, [switch]$ContinueOnError) {
    # Runs @{ Name; Action } steps in order, showing them with a progress bar when there
    # is a window. An action may return 'Skipped'. Returns whether all steps succeeded.
    if ($Window) {
        $list = New-StepList ($Steps | ForEach-Object { $_.Name })
        $bar = New-ProgressBar
        Show-Page $Title '' @((New-Card @($list)), $bar)
    }

    $succeeded = $true
    for ($i = 0; $i -lt $Steps.Count; $i++) {
        $step = $Steps[$i]
        Write-Log "Step $($i + 1)/$($Steps.Count): $($step.Name)"
        if ($Window) {
            Set-Header $Title "שלב $($i + 1) מתוך $($Steps.Count): $($step.Name)"
            Set-StepState $list $i 'Active'
            Update-Window
        }

        try {
            $state = if (@(& $step.Action) -contains 'Skipped') { 'Skipped' } else { 'Done' }
        }
        catch {
            Write-Log "Failed: $($step.Name): $_"
            $script:LastError = "$_"
            $state = 'Failed'
            $succeeded = $false
        }

        if ($Window) {
            Set-StepState $list $i $state
            Set-Status ''
            Set-Progress $bar (100 * ($i + 1) / $Steps.Count)
            Update-Window
        }
        if (-not $succeeded -and -not $ContinueOnError) { break }
    }
    return $succeeded
}
