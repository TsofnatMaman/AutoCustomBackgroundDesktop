# The window is the installer's own: same styling helpers, same look.
. "$PSScriptRoot\..\SetupWindow.ps1"

function Read-KeyFromUser([switch]$WrongKey) {
    # Asks for the key that decrypts the images. Returns $null when the user skips.
    $script:Window = New-SetupWindow 'קוד גישה - שעון הספירה לאחור' "$PSScriptRoot\..\icons\install.ico"
    $form = $Window.Form
    $form.ClientSize = [System.Drawing.Size]::new(640, 410)
    $form.StartPosition = 'Manual'
    $form.TopMost = $true
    # On the main screen, where the installer's window is.
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = [System.Drawing.Point]::new($screen.X + [int](($screen.Width - $form.Width) / 2), $screen.Y + [int](($screen.Height - $form.Height) / 2))

    Show-KeyPage
    if ($WrongKey) { Show-KeyError }
    $script:KeyResult = $null
    Set-Buttons 'אישור' { $script:KeyResult = $KeyBox.Text; $Window.Form.Close() } 'אחר כך' { $Window.Form.Close() }
    $Window.Primary.Enabled = $false
    $form.add_Shown({ $KeyBox.Focus() | Out-Null })
    try {
        $form.ShowDialog() | Out-Null
        if ($KeyResult -and $KeyResult.Trim()) { return $KeyResult }
        return $null
    }
    finally { $form.Dispose() }
}

Export-ModuleMember -Function Read-KeyFromUser
