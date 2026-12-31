BeforeAll {
    Import-Module "$PSScriptRoot/../Src/Modules/Calendar.psm1" -Force
}

Describe 'ConvertTo-HebrewNumber' {
    It 'writes <Number> (<Field>) as <Expected>' -TestCases @(
        @{ Number = 1; Field = 'Day'; Expected = [char]0x05D0 + [char]0x05F3 }             # א׳ (geresh, one letter)
        @{ Number = 15; Field = 'Day'; Expected = 'ט' + [char]0x05F4 + 'ו' }               # ט״ו, not י״ה
        @{ Number = 16; Field = 'Day'; Expected = 'ט' + [char]0x05F4 + 'ז' }               # ט״ז, not י״ו
        @{ Number = 22; Field = 'Day'; Expected = 'כ' + [char]0x05F4 + 'ב' }               # כ״ב
        @{ Number = 30; Field = 'Day'; Expected = 'ל' + [char]0x05F3 }                     # ל׳ (geresh, one letter)
        @{ Number = 5100; Field = 'Year'; Expected = 'ק' + [char]0x05F3 }                  # ק׳ (the hundreds alone)
        @{ Number = 5200; Field = 'Year'; Expected = 'ר' + [char]0x05F3 }                  # ר׳
        @{ Number = 5787; Field = 'Year'; Expected = 'תשפ' + [char]0x05F4 + 'ז' }          # תשפ״ז
    ) {
        InModuleScope Calendar -Parameters @{ Number = $Number; Field = $Field; Expected = $Expected } {
            ConvertTo-HebrewNumber $Number $Field | Should -Be $Expected
        }
    }

    It 'fails for a number that is not from the hundreds to the units' {
        InModuleScope Calendar {
            { ConvertTo-HebrewNumber 0 'Day' } | Should -Throw
            { ConvertTo-HebrewNumber 5000 'Year' } | Should -Throw
        }
    }
}

Describe 'Get-HebrewDateText' {
    It 'formats <Date> as <Expected>' -TestCases @(
        @{ Date = '2026-12-13'; Expected = 'ג׳ בטבת תשפ״ז' }
        @{ Date = '2026-12-26'; Expected = 'ט״ז בטבת תשפ״ז' }
        @{ Date = '2026-12-31'; Expected = 'כ״א בטבת תשפ״ז' }
        @{ Date = '2027-01-01'; Expected = 'כ״ב בטבת תשפ״ז' }
        @{ Date = '2026-02-17'; Expected = 'ל׳ בשבט תשפ״ו' }
        # Adar is a single month outside a leap year, shown as plain "אדר".
        @{ Date = '2026-03-03'; Expected = 'י״ד באדר תשפ״ו' }
        @{ Date = '2026-03-04'; Expected = 'ט״ו באדר תשפ״ו' }
        # 5787 is a leap year, with an Adar I and an Adar II.
        @{ Date = '2027-02-08'; Expected = 'א׳ באדר א׳ תשפ״ז' }
        @{ Date = '2027-03-10'; Expected = 'א׳ באדר ב׳ תשפ״ז' }
    ) {
        Get-HebrewDateText ([datetime]$Date) | Should -Be $Expected
    }
}
