BeforeAll {
    Import-Module "$PSScriptRoot/WindowDriver.psm1"
    Import-Module "$PSScriptRoot/../Src/Modules/KeyPrompt.psm1" -Force
}

Describe 'Read-KeyFromUser' {
    It 'returns the typed key' {
        $steps = {
            param($form)
            (Find-Control $form 'אישור') | Should -BeNullOrEmpty -Because 'nothing is typed yet'
            (Find-TextBox $form).Text = 'my key'
            $true
        }, 'אישור'
        Invoke-WithWindow { Read-KeyFromUser } $steps | Should -Be 'my key'
    }

    It 'says that the last key was wrong, until another one is typed' {
        $steps = {
            param($form)
            Find-Control $form 'הקוד שגוי, נסו שוב.' | Should -Not -BeNullOrEmpty
            (Find-TextBox $form).Text = 'x'
            Find-Control $form 'הקוד שגוי, נסו שוב.' | Should -BeNullOrEmpty
            $true
        }, 'אחר כך'
        Invoke-WithWindow { Read-KeyFromUser -WrongKey } $steps | Should -BeNullOrEmpty
    }
}
