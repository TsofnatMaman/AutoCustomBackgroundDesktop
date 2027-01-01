BeforeAll {
    Import-Module "$PSScriptRoot/WindowDriver.psm1"
    Import-Module "$PSScriptRoot/../Src/Modules/UpdatePrompt.psm1" -Force
}

Describe 'Read-UpdateAnswer' {
    It 'shows the version and what is new, and returns the answer: <Button>' -TestCases @(
        @{ Button = 'עדכון'; Answer = 'Update' }
        @{ Button = 'אחר כך'; Answer = 'Later' }
    ) {
        $shown = {
            param($form)
            Find-Control $form 'גרסה 7 של זרקור של השראה' | Should -Not -BeNullOrEmpty
            Find-Control $form 'תמונות חדות יותר' | Should -Not -BeNullOrEmpty
            $true
        }
        Invoke-WithWindow { Read-UpdateAnswer 7 'תמונות חדות יותר' } $shown, $Button | Should -Be $Answer
    }

    It 'is not approved by a stray Enter' {
        $steps = { param($form) $null -eq $form.AcceptButton }, 'אחר כך'
        Invoke-WithWindow { Read-UpdateAnswer 7 'x' } $steps | Should -Be 'Later'
    }

    It 'closes when nobody answers' {
        Read-UpdateAnswer 7 'x' -Minutes 0.01 | Should -Be 'None'
    }
}
