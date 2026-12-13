Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace WallpaperCountdown -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command); [DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);'

# The window is the installer's own: same styling helpers, same look.
. "$PSScriptRoot\..\SetupWindow.ps1"

function Read-KeyFromUser([switch]$WrongKey) {
    # Asks for the key that decrypts the images. Returns $null when the user skips.
    # Its own taskbar identity: the button then shows this window's icon, not PowerShell's.
    try { [WallpaperCountdown.Native]::SetCurrentProcessExplicitAppUserModelID('WallpaperCountdown.KeyPrompt') | Out-Null } catch { }
    $script:Window = New-SetupWindow 'קוד גישה - שעון הספירה לאחור'
    $form = $Window.Form
    $form.ClientSize = [System.Drawing.Size]::new(640, 410)
    $form.StartPosition = 'Manual'
    $form.TopMost = $true
    $icon = Join-Path $PSScriptRoot '..\icons\install.ico'
    if (Test-Path $icon) { $form.Icon = [System.Drawing.Icon]::new($icon) }
    # On the main screen, where the installer's window is.
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = [System.Drawing.Point]::new($screen.X + [int](($screen.Width - $form.Width) / 2), $screen.Y + [int](($screen.Height - $form.Height) / 2))

    $script:KeyField = New-KeyField
    $script:KeyBox = $KeyField.Controls[0]
    $script:KeyError = New-Label '' 9.5 Red
    if ($WrongKey) { $KeyError.Text = 'הקוד שגוי, נסו שוב.'; $KeyField.Tag.Valid = $false }
    $KeyBox.add_TextChanged({ $KeyError.Text = ''; $KeyField.Tag.Valid = $true; $KeyField.Invalidate(); $Window.Primary.Enabled = [bool]$KeyBox.Text.Trim() })
    Show-Page 'קוד גישה' 'התמונות מוצפנות' @(
        (New-Card @(
            (New-Label 'הזינו את קוד הגישה שקיבלתם' 11 -Bold)
            (New-Label 'הקוד נשמר רק במחשב הזה, ופותח את התמונות בכל עדכון.' 9.5 Gray)
            $KeyField
            $KeyError
        ))
    )
    $script:KeyResult = $null
    Set-Buttons 'אישור' { $script:KeyResult = $KeyBox.Text; $Window.Form.Close() } 'אחר כך' { $Window.Form.Close() }
    $Window.Primary.Enabled = [bool]$KeyBox.Text.Trim()
    # The scheduled task starts this process with a hidden window (run_hidden.vbs), and
    # Windows then hides the first window the process shows. Showing it once more makes
    # it appear.
    $form.add_Shown({ param($form) [WallpaperCountdown.Native]::ShowWindow($form.Handle, 5) | Out-Null; $form.Activate(); $KeyBox.Focus() | Out-Null })
    try {
        $form.ShowDialog() | Out-Null
        if ($KeyResult -and $KeyResult.Trim()) { return $KeyResult }
        return $null
    }
    finally { $form.Dispose() }
}

Export-ModuleMember -Function Read-KeyFromUser
