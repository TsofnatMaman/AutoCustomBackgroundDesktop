Import-Module "$PSScriptRoot/../Src/Modules/Downloads.psm1" -Force

Describe "Get-RemoteBaseUrl" {

    Context "Success Cases" {
        It "Should return the correct GitHub raw URL when all parameters are valid" {
            $mockCfg = @{
                github = @{
                    username   = "jdoe"
                    repository = "project-alpha"
                    branch     = "main"
                }
            }

            Get-RemoteBaseUrl -cfg $mockCfg | Should -Be "https://raw.githubusercontent.com/jdoe/project-alpha/main"
        }
    }

    Context "Failure Cases - Missing Keys" {
        It "Should throw an error if the cfg object is null" {
            { Get-RemoteBaseUrl -cfg $null } | Should -Throw "Missing github setting in configuration."
        }

        It "Should throw an error if the github key is missing" {
            { Get-RemoteBaseUrl -cfg @{ otherKey = "value" } } | Should -Throw "Missing github setting in configuration."
        }
    }

    Context "Failure Cases - Invalid Values" {
        $testCases = @(
            @{ Name = "Empty Username";  Username = "";     Repo = "repo"; Branch = "main" },
            @{ Name = "Whitespace Repo"; Username = "user"; Repo = " ";    Branch = "main" },
            @{ Name = "Null Branch";     Username = "user"; Repo = "repo"; Branch = $null }
        )

        It "Should throw an error when provided: <Name>" -TestCases $testCases {
            param($Name, $Username, $Repo, $Branch)
            $mockCfg = @{
                github = @{
                    username   = $Username
                    repository = $Repo
                    branch     = $Branch
                }
            }

            { Get-RemoteBaseUrl -cfg $mockCfg } |
                Should -Throw "github.username/repository/branch must be set in config.json"
        }
    }
}

Describe "Poll-RemoteConfig" {
    BeforeEach {
        Mock Write-Log {} -ModuleName "Downloads"
        Mock Get-RemoteBaseUrl { "https://mock.com" } -ModuleName "Downloads"

        Mock Invoke-WebRequest {
            param($Uri, $Headers, $OutFile, $TimeoutSec, $ErrorAction)

            @{
                system = @{
                    taskName  = "ChangeWallpaperEveryDay"
                    appFolder = ".wallpaper_countdown"
                }
                github = @{
                    username   = "user"
                    repository = "repo"
                    branch     = "main"
                    imagePath  = "backgrounds/2.jpg"
                }
                wallpaper = @{
                    targetDate = "2026-5-22"
                    text       = "...עוד {days} ימים"
                    time       = "00:30"
                }
            } | ConvertTo-Json -Depth 5 | Set-Content -Path $OutFile -Encoding UTF8
        } -ModuleName "Downloads"

        $script:mockPath = "TestDrive:\config.json"
        $script:mockUrl = "https://example.com/config.json"
    }

    It "Should build the URL if RemoteConfigUrl is missing" {
        $cfg = @{ github = @{ username = "test"; repository = "repo"; branch = "main" } }

        $result = Poll-RemoteConfig -cfg $cfg -RemoteConfigUrl "" -Path $script:mockPath

        Should -Invoke -CommandName Get-RemoteBaseUrl -ModuleName "Downloads"
        $result | Should -Be $true
    }

    It "Should return true if Invoke-WebRequest succeeds and config is valid" {
        $result = Poll-RemoteConfig -RemoteConfigUrl $script:mockUrl -Path $script:mockPath

        $result | Should -Be $true
        Test-Path $script:mockPath | Should -Be $true
    }

    It "Should return false and keep existing config if Invoke-WebRequest fails" {
        '{ "old": true }' | Set-Content -Path $script:mockPath -Encoding UTF8

        Mock Invoke-WebRequest {
            throw "Connection Timeout"
        } -ModuleName "Downloads"

        $result = Poll-RemoteConfig -RemoteConfigUrl $script:mockUrl -Path $script:mockPath

        $result | Should -Be $false
        (Get-Content $script:mockPath -Raw) | Should -Match '"old"'
    }

    It "Should return false and keep existing config if downloaded JSON is invalid" {
        '{ "old": true }' | Set-Content -Path $script:mockPath -Encoding UTF8

        Mock Invoke-WebRequest {
            param($Uri, $Headers, $OutFile, $TimeoutSec, $ErrorAction)
            "not json" | Set-Content -Path $OutFile -Encoding UTF8
        } -ModuleName "Downloads"

        $result = Poll-RemoteConfig -RemoteConfigUrl $script:mockUrl -Path $script:mockPath

        $result | Should -Be $false
        (Get-Content $script:mockPath -Raw) | Should -Match '"old"'
    }

    It "Should send anti-caching headers with the request" {
        Poll-RemoteConfig -RemoteConfigUrl $script:mockUrl -Path $script:mockPath

        Should -Invoke -CommandName Invoke-WebRequest -ModuleName "Downloads" -ParameterFilter {
            $Headers.ContainsKey("Cache-Control") -and
            $Headers["Cache-Control"] -eq "no-cache, no-store, must-revalidate"
        }
    }
}

Describe "Poll-Img" {
    BeforeEach {
        Mock Write-Log {} -ModuleName "Downloads"
        Mock Get-RemoteBaseUrl { "https://mock.com" } -ModuleName "Downloads"
        Mock Poll-Remote { $true } -ModuleName "Downloads"

        $script:mockCfg = @{
            github = @{
                username   = "user"
                repository = "repo"
                branch     = "main"
                imagePath  = "images/bg.jpg"
            }
        }
    }

    It "Should build the Remote URL correctly when not provided" {
        Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "" -Path "C:\test.jpg"

        Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -ParameterFilter {
            $RemoteUrl -eq "https://mock.com/images/bg.jpg"
        }
    }

    It "Should use the default Src path if Path is null" {
        $oldAppData = $env:APPDATA

        try {
            $env:APPDATA = "C:\Users\Test\AppData\Roaming"

            Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "https://manual.com/img.png" -Path ""

            $expectedPath = "C:\Users\Test\AppData\Roaming\.wallpaper_countdown\Src\images\bg.jpg"

            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -ParameterFilter {
                ($Path -replace '[\\/]+', '\') -eq ($expectedPath -replace '[\\/]+', '\')
            }
        }
        finally {
            $env:APPDATA = $oldAppData
        }
    }

    It "Should return the result of Poll-Remote" {
        Mock Poll-Remote { $true } -ModuleName "Downloads"

        Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "http://test.com" -Path "C:\test.jpg" |
            Should -Be $true
    }

    It "Should return false when imagePath is empty" {
        $cfg = @{
            github = @{
                username   = "user"
                repository = "repo"
                branch     = "main"
                imagePath  = ""
            }
        }

        Poll-Img -cfg $cfg -Path "C:\test.jpg" | Should -Be $false
    }

    It "Should return false when imagePath has path traversal" {
        $cfg = @{
            github = @{
                username   = "user"
                repository = "repo"
                branch     = "main"
                imagePath  = "../secret.jpg"
            }
        }

        Poll-Img -cfg $cfg -Path "C:\test.jpg" | Should -Be $false
    }

    Context "Encrypted images" {
        It "Should request the .enc file with the key and stop when it succeeds" {
            Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "https://img.test/bg.jpg" -Path "C:\test.jpg" -Key "my secret key 123" |
                Should -Be $true

            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -Times 1 -Exactly
            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -ParameterFilter {
                $RemoteUrl -eq "https://img.test/bg.jpg.enc" -and $DecryptKey -eq "my secret key 123"
            }
        }

        It "Should fall back to the plain image when the encrypted one cannot be used" {
            Mock Poll-Remote { $RemoteUrl -notlike "*.enc" } -ModuleName "Downloads"

            Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "https://img.test/bg.jpg" -Path "C:\test.jpg" -Key "my secret key 123" |
                Should -Be $true

            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -Times 2 -Exactly
            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -ParameterFilter {
                $RemoteUrl -eq "https://img.test/bg.jpg" -and -not $DecryptKey
            }
        }

        It "Should never ask for the .enc file when no key is stored" {
            Poll-Img -cfg $script:mockCfg -ImgRemoteUrl "https://img.test/bg.jpg" -Path "C:\test.jpg" | Out-Null

            Should -Invoke -CommandName Poll-Remote -ModuleName "Downloads" -Times 0 -Exactly -ParameterFilter {
                $RemoteUrl -like "*.enc"
            }
        }
    }
}

Describe "Test-RemoteEncryptedImage" {
    BeforeEach {
        Mock Get-RemoteBaseUrl { "https://mock.com" } -ModuleName "Downloads"
        $script:cfg = @{ github = @{ username = "u"; repository = "r"; branch = "main"; imagePath = "backgrounds/1.jpg" } }
    }

    It "Should be true when the .enc file exists" {
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200 } } -ModuleName "Downloads"

        Test-RemoteEncryptedImage -cfg $script:cfg | Should -Be $true
        Should -Invoke -CommandName Invoke-WebRequest -ModuleName "Downloads" -ParameterFilter {
            $Uri -eq "https://mock.com/backgrounds/1.jpg.enc" -and $Method -eq "Head"
        }
    }

    It "Should be false when the request fails" {
        Mock Invoke-WebRequest { throw "404" } -ModuleName "Downloads"

        Test-RemoteEncryptedImage -cfg $script:cfg | Should -Be $false
    }

    It "Should be false for an unsafe image path" {
        Mock Invoke-WebRequest { [pscustomobject]@{ StatusCode = 200 } } -ModuleName "Downloads"
        $script:cfg.github.imagePath = "../secret.jpg"

        Test-RemoteEncryptedImage -cfg $script:cfg | Should -Be $false
        Should -Invoke -CommandName Invoke-WebRequest -ModuleName "Downloads" -Times 0 -Exactly
    }
}

Describe "Poll-Remote with DecryptKey" {
    BeforeEach {
        Mock Write-Log {} -ModuleName "Downloads"
        $script:fixture = Join-Path $PSScriptRoot "fixtures/wpe1-sample.enc"
        $script:target = Join-Path $TestDrive "image.bin"
        # Mock bodies run in the module's scope, so bake the fixture path into the body.
        $copyFixture = [scriptblock]::Create("param(`$Uri, `$Headers, `$OutFile, `$TimeoutSec, `$ErrorAction) Copy-Item -LiteralPath '$($script:fixture)' -Destination `$OutFile")
        Mock Invoke-WebRequest $copyFixture -ModuleName "Downloads"
    }

    It "Should install the decrypted file when the key is right" {
        $result = & (Get-Module Downloads) { param($u, $p, $k) Poll-Remote -RemoteUrl $u -Path $p -DecryptKey $k } `            "https://example.com/x.enc" $script:target "correct horse battery staple"

        $result | Should -Be $true
        (Get-Content -LiteralPath $script:target -Raw -Encoding UTF8) | Should -Match "^wallpaper-test-vector-"
        Get-ChildItem $TestDrive -Filter "*.tmp" | Should -BeNullOrEmpty
    }

    It "Should keep the existing file and clean up when the key is wrong" {
        Set-Content -LiteralPath $script:target -Value "OLD" -NoNewline

        $result = & (Get-Module Downloads) { param($u, $p, $k) Poll-Remote -RemoteUrl $u -Path $p -DecryptKey $k } `            "https://example.com/x.enc" $script:target "not the right key at all"

        $result | Should -Be $false
        (Get-Content -LiteralPath $script:target -Raw) | Should -Be "OLD"
        Get-ChildItem $TestDrive -Filter "*.tmp" | Should -BeNullOrEmpty
    }
}

Describe "Get-SafeImageRelativePath" {
    It "Normalizes valid relative image paths" {
        Get-SafeImageRelativePath -ImagePath "backgrounds\1.jpg" | Should -Be "backgrounds/1.jpg"
        Get-SafeImageRelativePath -ImagePath "/images/bg.PNG" | Should -Be "images/bg.PNG"
    }

    It "Rejects unsafe or unsupported values: <Value>" -TestCases @(
        @{ Value = "../x.jpg" },
        @{ Value = "a/../../x.jpg" },
        @{ Value = "C:\Users\me\x.jpg" },
        @{ Value = "a/b.jpg?x=1" },
        @{ Value = "a/b%2e.jpg" },
        @{ Value = "a/b.ps1" },
        @{ Value = "a/b.jpg." },
        @{ Value = "" }
    ) {
        param($Value)
        Get-SafeImageRelativePath -ImagePath $Value | Should -BeNullOrEmpty
    }
}

Describe "Test-PathUnderRoot" {
    It "Accepts paths inside the root and rejects escapes" {
        Test-PathUnderRoot -Path "C:\app\cache\a.jpg" -Root "C:\app" | Should -Be $true
        Test-PathUnderRoot -Path "C:\app\cache\..\..\x.jpg" -Root "C:\app" | Should -Be $false
        Test-PathUnderRoot -Path "C:\app2\x.jpg" -Root "C:\app" | Should -Be $false
    }
}

InModuleScope "Downloads" {
    Describe "Test-JsonConfigFile hardening" {
        BeforeEach {
            $script:good = @{
                system    = @{ taskName = "Task" }
                github    = @{ username = "user"; repository = "repo"; branch = "feat/x"; imagePath = "backgrounds/1.jpg" }
                wallpaper = @{ targetDate = "2030-01-01"; text = "{days}"; time = "00:30" }
            }
        }

        It "Accepts a valid config" {
            $p = Join-Path $TestDrive "ok.json"
            $script:good | ConvertTo-Json -Depth 5 | Set-Content $p
            Test-JsonConfigFile -Path $p | Should -Be $true
        }

        It "Rejects a path-traversing imagePath" {
            $p = Join-Path $TestDrive "bad.json"
            $script:good.github.imagePath = "..\..\x.jpg"
            $script:good | ConvertTo-Json -Depth 5 | Set-Content $p
            Test-JsonConfigFile -Path $p | Should -Be $false
        }

        It "Rejects a config that points at another repository" {
            $p = Join-Path $TestDrive "pivot.json"
            $script:good.github.username = "attacker"
            $script:good | ConvertTo-Json -Depth 5 | Set-Content $p
            Test-JsonConfigFile -Path $p -Expected @{ username = "user"; repository = "repo"; taskName = "Task" } | Should -Be $false
        }

        It "Rejects a changed taskName" {
            $p = Join-Path $TestDrive "task.json"
            $script:good.system.taskName = "Other"
            $script:good | ConvertTo-Json -Depth 5 | Set-Content $p
            Test-JsonConfigFile -Path $p -Expected @{ username = "user"; repository = "repo"; taskName = "Task" } | Should -Be $false
        }
    }
}
