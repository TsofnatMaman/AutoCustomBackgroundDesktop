# The window is the installer's own: same styling helpers, same look.
. "$PSScriptRoot\..\SetupWindow.ps1"

function Read-KeyFromUser([switch]$WrongKey) {
    # Asks for the key that decrypts the images. Returns $null when the user skips.
    $script:Window = New-PromptWindow 'קוד גישה - זרקור של השראה' 410
    $form = $Window.Form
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
