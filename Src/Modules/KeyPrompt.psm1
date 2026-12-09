Import-Module "$PSScriptRoot/Logging.psm1"

function Read-WpeKeyDialog {
    # Shows a small password dialog. Returns the typed key, or $null when the
    # user skips or closes it. Used by the daily run when the repository starts
    # publishing encrypted images after installation, or when the key changes.
    param([string]$Note = "")

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Wallpaper Countdown"
    $form.StartPosition = "CenterScreen"
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.TopMost = $true
    $form.ClientSize = New-Object System.Drawing.Size(420, 190)
    $form.RightToLeft = "Yes"
    $form.RightToLeftLayout = $true

    $label = New-Object System.Windows.Forms.Label
    $label.Text = "התמונות החדשות מוצפנות. הזינו את קוד הגישה שקיבלתם.`nThe new images are encrypted. Enter the access key you were given."
    $label.SetBounds(15, 15, 390, 45)
    $form.Controls.Add($label)

    $box = New-Object System.Windows.Forms.TextBox
    $box.UseSystemPasswordChar = $true
    $box.SetBounds(15, 70, 390, 24)
    $form.Controls.Add($box)

    $noteLabel = New-Object System.Windows.Forms.Label
    $noteLabel.Text = $Note
    $noteLabel.ForeColor = [System.Drawing.Color]::Firebrick
    $noteLabel.SetBounds(15, 100, 390, 36)
    $form.Controls.Add($noteLabel)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = "אישור / OK"
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.SetBounds(305, 145, 100, 28)
    $form.Controls.Add($ok)

    $skip = New-Object System.Windows.Forms.Button
    $skip.Text = "אחר כך / Later"
    $skip.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $skip.SetBounds(195, 145, 100, 28)
    $form.Controls.Add($skip)

    $form.AcceptButton = $ok
    $form.CancelButton = $skip

    try {
        if ($form.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and -not [string]::IsNullOrWhiteSpace($box.Text)) {
            return $box.Text
        }
        return $null
    }
    finally {
        $form.Dispose()
    }
}

Export-ModuleMember -Function Read-WpeKeyDialog
