# The window is the installer's own: same styling helpers, same look.
. "$PSScriptRoot\..\SetupWindow.ps1"

function Read-UpdateAnswer([int]$Version, [string]$Notes, [switch]$NewSettings, [double]$Minutes = 5) {
    # Asks whether to install a new version: 'Update', 'Later', or 'None' when nobody answers
    # in time. Without a limit the daily task would stay in this run and skip the next ones.
    $script:Window = New-PromptWindow 'עדכון תוכנה - זרקור של השראה' 450
    $form = $Window.Form
    Show-Page 'יש גרסה חדשה' "גרסה $Version של זרקור של השראה" @(
        (New-Card @(
            (New-Label 'מה חדש:' 11 -Bold)
            (New-Label $Notes 11)
        ))
        (New-Label 'העדכון נבדק ואומת בחתימה דיגיטלית. ההגדרות וקוד הגישה שלכם יישמרו.' 9.5 Gray)
        if ($NewSettings) { New-Label 'יש אפשרויות חדשות לבחירה: אחרי העדכון ייפתח חלון הגדרות קצר, עם הבחירות הקיימות שלכם.' 9.5 }
    )
    $script:UpdateAnswer = 'Later'
    Set-Buttons 'עדכון' { $script:UpdateAnswer = 'Update'; $Window.Form.Close() } 'אחר כך' { $Window.Form.Close() }
    # The window can open while the user types elsewhere: a stray Enter must not approve it.
    $form.AcceptButton = $null
    $form.add_Shown({ $Window.Secondary.Focus() | Out-Null })
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = [int]($Minutes * 60000) }
    $timer.add_Tick({ $script:UpdateAnswer = 'None'; $Window.Form.Close() })
    $timer.Start()
    try {
        $form.ShowDialog() | Out-Null
        return $UpdateAnswer
    }
    finally { $timer.Dispose(); $form.Dispose() }
}

Export-ModuleMember -Function Read-UpdateAnswer
