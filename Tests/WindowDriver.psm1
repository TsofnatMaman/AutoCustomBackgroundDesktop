# Drives the app's windows from the process that shows them, so what runs in them is measured
# too (see RunAll.ps1). Tests/EndToEnd.ps1 drives them from outside, with a real mouse.

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# An error in a window fails the test, instead of opening Windows' error window.
[Windows.Forms.Application]::SetUnhandledExceptionMode('ThrowException')

function Send-Event($Control, [string]$Name, $Arguments = [EventArgs]::Empty) {
    # Raises an event of a control, such as "MouseEnter", as Windows would.
    $method = $Control.GetType().GetMethod("On$Name", [Reflection.BindingFlags]'Instance, Public, NonPublic')
    $method.Invoke($Control, [object[]]@($Arguments.PSObject.BaseObject)) | Out-Null
}

function Invoke-Paint($Control) {
    # Paints a control and the ones in it, also where the window is hidden.
    $bitmap = [Drawing.Bitmap]::new([Math]::Max(1, $Control.Width), [Math]::Max(1, $Control.Height))
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try { Send-Event $Control 'Paint' ([Windows.Forms.PaintEventArgs]::new($graphics, $Control.ClientRectangle)) }
    finally { $graphics.Dispose(); $bitmap.Dispose() }
    foreach ($child in $Control.Controls) { Invoke-Paint $child }
}

function Find-Control($Parent, [string]$Text) {
    # The visible, enabled control with this text.
    foreach ($control in $Parent.Controls) {
        if ($control.Text -eq $Text -and $control.Visible -and $control.Enabled) { return $control }
        $found = Find-Control $control $Text
        if ($found) { return $found }
    }
}

function Find-TextBox($Parent) {
    # The first text box.
    foreach ($control in $Parent.Controls) {
        if ($control -is [Windows.Forms.TextBox]) { return $control }
        $found = Find-TextBox $control
        if ($found) { return $found }
    }
}

function Invoke-WithWindow([scriptblock]$Action, [object[]]$Steps) {
    # Runs what opens a window, and goes through the steps in it: a text is clicked, once it
    # is there, and a script block gets the window and is tried until it returns $true.
    $state = @{ Steps = $Steps; Next = 0; Deadline = (Get-Date).AddSeconds(30); Working = $false; Problem = $null }
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 20; Tag = $state }
    $timer.add_Tick({
        param($timer)
        $state = $timer.Tag
        $form = [Windows.Forms.Application]::OpenForms | Select-Object -Last 1
        if ($state.Working -or -not $form -or -not $form.Visible) { return }
        $state.Working = $true
        $click = $null
        try {
            $step = if ($state.Next -lt $state.Steps.Count) { $state.Steps[$state.Next] }
            if ([DateTime]::Now -gt $state.Deadline) { throw "The window stayed open, waiting for step $($state.Next + 1): $step" }
            if ($step -is [scriptblock]) { $done = @(& $step $form) -contains $true }
            elseif ($step) {
                $click = Find-Control $form $step
                $done = [bool]$click
                if ($click) { Invoke-Paint $form }
            }
            else { $done = $false }
            if ($done) {
                $state.Next++
                $state.Deadline = [DateTime]::Now.AddSeconds(30)
            }
        }
        catch {
            $state.Problem = "$_"
            $timer.Stop()
            $form.Dispose()
            return
        }
        finally { $state.Working = $false }
        # What a click starts can take long, and the next steps can come while it runs.
        if ($click) { Send-Event $click 'Click' }
    })
    $timer.Start()
    try { & $Action } finally { $timer.Dispose() }
    if ($state.Problem) { throw $state.Problem }
    if ($state.Next -lt $Steps.Count) { throw "The window closed before step $($state.Next + 1): $($Steps[$state.Next])" }
}

Export-ModuleMember -Function Send-Event, Invoke-Paint, Find-Control, Find-TextBox, Invoke-WithWindow
