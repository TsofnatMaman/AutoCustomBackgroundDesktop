# What install.ps1 and uninstall.ps1 share: their window, with a colored header showing the
# title and the current step, a page in the middle, and a status line and buttons at the
# bottom; running a list of steps, with or without the window; and removing the app's
# scheduled task. scripts/build_exe.ps1 copies this file into both EXE files. The scripts
# that use it define Write-Log and $Window.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$Palette = @{
    Navy = '#08193f'; Blue = '#1463e6'; Orange = '#ff6a13'; Green = '#1f883d'; Red = '#c62828'
    Gray = '#6b7280'; Light = '#f3f4f6'; Dark = '#1f2937'; Text = '#111827'; White = '#ffffff'
}

function Get-Color([string]$Name) { [Drawing.ColorTranslator]::FromHtml($Palette[$Name]) }

function New-Font([float]$Size, [switch]$Bold) {
    $style = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    return [Drawing.Font]::new('Segoe UI', $Size, $style)
}

function New-Label([string]$Text, [float]$Size = 10, [string]$Color = 'Text', [switch]$Bold) {
    return New-Object Windows.Forms.Label -Property @{
        Text = $Text; AutoSize = $true; MaximumSize = [Drawing.Size]::new(580, 0)
        Font = New-Font $Size -Bold:$Bold; ForeColor = Get-Color $Color
        Margin = [Windows.Forms.Padding]::new(0, 0, 0, 10)
    }
}

function New-ProgressBar([switch]$Marquee) {
    $style = if ($Marquee) { 'Marquee' } else { 'Continuous' }
    return New-Object Windows.Forms.ProgressBar -Property @{
        Size = [Drawing.Size]::new(580, 12); Style = $style; Margin = [Windows.Forms.Padding]::new(0, 6, 0, 16)
    }
}

function New-Button([switch]$Primary) {
    $button = New-Object Windows.Forms.Button -Property @{
        Size = [Drawing.Size]::new(128, 38); FlatStyle = 'Flat'; Font = New-Font 10 -Bold
        Cursor = [Windows.Forms.Cursors]::Hand; Visible = $false
    }
    if ($Primary) {
        $button.BackColor = Get-Color Blue
        $button.ForeColor = Get-Color White
        $button.FlatAppearance.BorderSize = 0
    }
    else {
        $button.BackColor = Get-Color White
        $button.FlatAppearance.BorderColor = Get-Color Gray
    }
    return $button
}

function New-SetupWindow([string]$Title) {
    # Coordinates are left to right; the right-to-left layout mirrors them for Hebrew.
    $form = New-Object Windows.Forms.Form -Property @{
        Text = $Title; ClientSize = [Drawing.Size]::new(640, 480); StartPosition = 'CenterScreen'
        FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false
        BackColor = Get-Color White; Font = New-Font 10; RightToLeft = 'Yes'; RightToLeftLayout = $true
        Icon = [Drawing.Icon]::ExtractAssociatedIcon([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
    }

    $page = New-Object Windows.Forms.FlowLayoutPanel -Property @{
        Dock = 'Fill'; FlowDirection = 'TopDown'; WrapContents = $false
        Padding = [Windows.Forms.Padding]::new(28, 24, 28, 8)
    }

    $header = New-Object Windows.Forms.Panel -Property @{ Dock = 'Top'; Height = 92 }
    $header.add_Paint({
        param($panel, $paint)
        $area = $panel.ClientRectangle
        $gradient = [Drawing.Drawing2D.LinearGradientBrush]::new($area, (Get-Color Navy), (Get-Color Blue), [single]0)
        $accent = [Drawing.SolidBrush]::new((Get-Color Orange))
        $paint.Graphics.FillRectangle($gradient, $area)
        $paint.Graphics.FillRectangle($accent, 0, $area.Height - 4, $area.Width, 4)
        $gradient.Dispose()
        $accent.Dispose()
    })
    $heading = New-Label '' 17 White -Bold
    $subheading = New-Label '' 10 White
    foreach ($label in $heading, $subheading) { $label.BackColor = [Drawing.Color]::Transparent }
    $heading.Location = [Drawing.Point]::new(26, 14)
    $subheading.Location = [Drawing.Point]::new(28, 54)
    $header.Controls.AddRange(@($heading, $subheading))

    $footer = New-Object Windows.Forms.Panel -Property @{ Dock = 'Bottom'; Height = 66; BackColor = Get-Color Light }
    $status = New-Label '' 9 Gray
    $status.Location = [Drawing.Point]::new(26, 24)
    $primary = New-Button -Primary
    $primary.Location = [Drawing.Point]::new(488, 14)
    $secondary = New-Button
    $secondary.Location = [Drawing.Point]::new(350, 14)
    $footer.Controls.AddRange(@($status, $primary, $secondary))

    # The page fills what the header and footer leave, so it is added first.
    $form.Controls.AddRange(@($page, $header, $footer))

    $setup = [pscustomobject]@{
        Form = $form; Page = $page; Title = $heading; Step = $subheading; Status = $status
        Primary = $primary; Secondary = $secondary; OnPrimary = $null; OnSecondary = $null; Busy = $false
    }
    # The handlers run later, once the caller has stored the window in $Window.
    $primary.add_Click({ & $Window.OnPrimary })
    $secondary.add_Click({ & $Window.OnSecondary })
    $form.add_FormClosing({ param($form, $closing) if ($Window.Busy) { $closing.Cancel = $true } })
    return $setup
}

function Set-Header([string]$Title, [string]$Step) {
    $Window.Title.Text = $Title
    $Window.Step.Text = $Step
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

function Set-Status([string]$Text) {
    if ($Window) {
        $Window.Status.Text = $Text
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
        ColumnCount = 2; RowCount = $Names.Count; AutoSize = $true; Margin = [Windows.Forms.Padding]::new(0, 4, 0, 8)
    }
    foreach ($name in $Names) {
        $marker = New-Label '' 11
        $marker.Margin = [Windows.Forms.Padding]::new(0, 4, 8, 4)
        $text = New-Label $name 11
        $text.Margin = [Windows.Forms.Padding]::new(0, 4, 0, 4)
        $list.Controls.AddRange(@($marker, $text))
        Set-StepState $list ($list.Controls.Count / 2 - 1) 'Pending'
    }
    return $list
}

function Set-StepState($List, [int]$Index, [string]$State) {
    $look = @{
        Pending = '○', 'Gray', $false
        Active  = '●', 'Blue', $true
        Done    = '✔', 'Green', $false
        Skipped = '–', 'Gray', $false
        Failed  = '✖', 'Red', $true
    }[$State]
    $marker = $List.Controls[2 * $Index]
    $text = $List.Controls[2 * $Index + 1]
    $marker.Text = $look[0]
    $marker.ForeColor = $text.ForeColor = Get-Color $look[1]
    $text.Font = New-Font 11 -Bold:$look[2]
}

function Invoke-Steps([object[]]$Steps, [string]$Title, [switch]$ContinueOnError) {
    # Runs @{ Name; Action } steps in order, showing them with a progress bar when there
    # is a window. An action may return 'Skipped'. Returns whether all steps succeeded.
    if ($Window) {
        $list = New-StepList ($Steps | ForEach-Object { $_.Name })
        $bar = New-ProgressBar
        Show-Page $Title '' @($list, $bar)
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
            $bar.Value = 100 * ($i + 1) / $Steps.Count
            Update-Window
        }
        if (-not $succeeded -and -not $ContinueOnError) { break }
    }
    return $succeeded
}

function Remove-Task([string]$Name) {
    # Removes the app's scheduled task, if there is one. Earlier versions made it with
    # administrator rights, and only an administrator can remove a task made that way: for
    # it, Windows asks for those rights for this one deletion, by schtasks.exe, which has no
    # window to start anything else from.
    try { Unregister-ScheduledTask -TaskName $Name -Confirm:$false }
    catch {
        if ($_.CategoryInfo.Category -eq 'ObjectNotFound') { return }
        if ($_.CategoryInfo.Category -ne 'PermissionDenied') { throw }
        Write-Log "The task $Name was made with administrator rights; asking for them to remove it."
        Set-Status 'העדכון היומי נרשם בהרשאות מנהל, ולכן Windows יבקש אישור להסרתו.'
        try { $process = Start-Process schtasks.exe -ArgumentList "/Delete /TN $Name /F" -Verb RunAs -WindowStyle Hidden -PassThru }
        catch { throw "Only an administrator can remove the daily update, since it was made with administrator rights. ($_)" }
        while (-not $process.HasExited) { Wait-Moment 500 }
        if ($process.ExitCode -ne 0) { throw "Could not remove the daily update (schtasks exit code $($process.ExitCode))." }
    }
}
