# What the windows of the installer and the uninstaller do not show in their own tests.

BeforeAll {
    Import-Module "$PSScriptRoot/WindowDriver.psm1"
    . "$PSScriptRoot/../Src/SetupWindow.ps1"
    $log = [Collections.Generic.List[string]]::new()
    function Write-Log([string]$Message) { $log.Add($Message) }
}

Describe 'the controls' {
    BeforeEach { $Window = New-SetupWindow 'test' }
    AfterEach { $Window.Form.Dispose() }

    It 'draws a card of each style' {
        foreach ($style in 'Card', 'Error', 'Info') {
            $Window.Page.Controls.Add((New-Card @((New-Label 'text')) $style))
        }
        { Invoke-Paint $Window.Page } | Should -Not -Throw
    }

    It 'marks a button and an option while the mouse is on them' {
        $option = New-Option 'choice' $false
        $Window.Page.Controls.Add($option)
        foreach ($control in $Window.Primary, $Window.Secondary, $option) {
            Send-Event $control 'MouseEnter'
            $control.Tag.Hover | Should -BeTrue
            Invoke-Paint $control
            Send-Event $control 'MouseLeave'
            $control.Tag.Hover | Should -BeFalse
            Invoke-Paint $control
        }
    }

    It 'draws a disabled button' {
        $Window.Primary.Enabled = $false
        { Invoke-Paint $Window.Primary } | Should -Not -Throw
    }

    It 'draws each state of a step' {
        $states = 'Pending', 'Active', 'Done', 'Skipped', 'Failed'
        $list = New-StepList $states
        $Window.Page.Controls.Add($list)
        for ($i = 0; $i -lt $states.Count; $i++) { Set-StepState $list $i $states[$i] }
        $list.Controls[2].Tag.State | Should -Be 'Active'
        { Invoke-Paint $list } | Should -Not -Throw
    }

    It 'moves a progress bar without an end while it is on the page' {
        $bar = New-ProgressBar -Marquee
        $Window.Page.Controls.Add($bar)
        Wait-Moment 200
        Invoke-Paint $bar
        $moved = $bar.Tag.Offset
        $moved | Should -BeGreaterThan 0
        $Window.Page.Controls.Clear()
        Wait-Moment 200
        $stopped = $bar.Tag.Offset
        Wait-Moment 200
        $bar.Tag.Offset | Should -Be $stopped
    }
}

Describe 'the time field' {
    BeforeEach {
        $Window = New-SetupWindow 'test'
        $field = New-TimeField '00:30'
        $box = $field.Controls[0]
        $Window.Page.Controls.Add($field)
        function Send-Key([Windows.Forms.Keys]$Key) { Send-Event $box 'KeyDown' ([Windows.Forms.KeyEventArgs]::new($Key)) }
    }
    AfterEach { $Window.Form.Dispose() }

    It 'reads "<Text>" as <Time>' -TestCases @(
        @{ Text = '7:05'; Time = '07:05' }
        @{ Text = ' 23:59 '; Time = '23:59' }
        @{ Text = '24:00'; Time = $null }
        @{ Text = '1230'; Time = $null }
    ) {
        $box.Text = $Text
        Get-TimeField $field | Should -Be $Time
        $field.Tag.Valid | Should -Be ([bool]$Time)
        Invoke-Paint $field
    }

    It 'moves from <From> to <To> with <Key>' -TestCases @(
        @{ From = '00:30'; Key = 'Up'; To = '00:45' }
        @{ From = '00:37'; Key = 'Up'; To = '00:45' }
        @{ From = '23:50'; Key = 'Up'; To = '00:00' }
        @{ From = '00:37'; Key = 'Down'; To = '00:30' }
        @{ From = '00:00'; Key = 'Down'; To = '23:45' }
        @{ From = '00:37'; Key = 'A'; To = '00:37' }
        @{ From = 'wrong'; Key = 'Up'; To = 'wrong' }
    ) {
        $box.Text = $From
        Send-Key $Key
        $box.Text | Should -Be $To
    }

    It 'completes the time when it is left' {
        Send-Event $box 'Enter'
        $field.Tag.Focused | Should -BeTrue
        Invoke-Paint $field
        $box.Text = '7:05'
        Send-Event $box 'Leave'
        $field.Tag.Focused | Should -BeFalse
        $box.Text | Should -Be '07:05'
    }
}

Describe 'the key field' {
    It 'knows whether it is typed in' {
        $field = New-KeyField
        Send-Event $field.Controls[0] 'Enter'
        $field.Tag.Focused | Should -BeTrue
        Send-Event $field.Controls[0] 'Leave'
        $field.Tag.Focused | Should -BeFalse
    }
}

Describe 'Invoke-Steps without a window' {
    BeforeEach {
        $Window = $null
        $log.Clear()
        $ran = [Collections.Generic.List[string]]::new()
        $steps = @(
            @{ Name = 'one'; Action = { $ran.Add('one'); 'Skipped' } }
            @{ Name = 'two'; Action = { throw 'broken' } }
            @{ Name = 'three'; Action = { $ran.Add('three') } }
        )
    }

    It 'stops at a step that fails' {
        Invoke-Steps $steps 'title' | Should -BeFalse
        $ran | Should -Be 'one'
        $log | Should -Contain 'Failed: two: broken'
    }

    It 'goes on after it when asked' {
        Invoke-Steps $steps 'title' -ContinueOnError | Should -BeFalse
        $ran | Should -Be 'one', 'three'
    }

    It 'tells when all of them succeeded' {
        Invoke-Steps $steps[0, 2] 'title' | Should -BeTrue
    }
}
