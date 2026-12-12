Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace WallpaperCountdown -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);'

function New-Control([string]$Type, [int[]]$Bounds, [hashtable]$Properties) {
    $Properties.Bounds = [System.Drawing.Rectangle]::new($Bounds[0], $Bounds[1], $Bounds[2], $Bounds[3])
    return New-Object "System.Windows.Forms.$Type" -Property $Properties
}

function Read-KeyFromUser([switch]$WrongKey) {
    # Asks for the key that decrypts the images. Returns $null when the user skips.
    $form = New-Object System.Windows.Forms.Form -Property @{
        Text = 'Wallpaper Countdown'
        ClientSize = [System.Drawing.Size]::new(420, 190)
        StartPosition = 'Manual'
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
        MinimizeBox = $false
        TopMost = $true
        RightToLeft = 'Yes'
        RightToLeftLayout = $true
    }
    $message = New-Control Label (15, 15, 390, 45) @{
        Text = "התמונות מוצפנות. הזינו את קוד הגישה שקיבלתם.`nThe images are encrypted. Enter the access key you were given."
    }
    $box = New-Control TextBox (15, 70, 390, 24) @{ UseSystemPasswordChar = $true }
    $note = New-Control Label (15, 100, 390, 36) @{ ForeColor = [System.Drawing.Color]::Firebrick }
    if ($WrongKey) { $note.Text = "הקוד שגוי, נסו שוב.`nWrong key, please try again." }
    $ok = New-Control Button (305, 145, 100, 28) @{ Text = 'אישור / OK'; DialogResult = 'OK' }
    $later = New-Control Button (195, 145, 100, 28) @{ Text = 'אחר כך / Later'; DialogResult = 'Cancel' }

    $form.Controls.AddRange(@($message, $box, $note, $ok, $later))
    # On the main screen, where the installer's window is.
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form.Location = [System.Drawing.Point]::new($screen.X + [int](($screen.Width - $form.Width) / 2), $screen.Y + [int](($screen.Height - $form.Height) / 2))
    $form.AcceptButton = $ok
    $form.CancelButton = $later
    # The scheduled task starts this process with a hidden window (run_hidden.vbs), and
    # Windows then hides the first window the process shows. Showing it once more makes
    # it appear.
    $form.add_Shown({ param($form) [WallpaperCountdown.Native]::ShowWindow($form.Handle, 5) | Out-Null; $form.Activate() })
    try {
        if ($form.ShowDialog() -eq 'OK' -and $box.Text.Trim()) { return $box.Text }
        return $null
    }
    finally { $form.Dispose() }
}

Export-ModuleMember -Function Read-KeyFromUser
