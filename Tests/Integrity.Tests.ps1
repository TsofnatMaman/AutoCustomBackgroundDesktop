# The verification functions live inside install.ps1 (they must run from the signed
# EXE, never from downloaded files), so load just those function definitions.
BeforeAll {
    $installScript = Join-Path $PSScriptRoot '..\Src\install.ps1'
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $installScript), [ref]$tokens, [ref]$errors)
    foreach ($name in @('Get-VerifiedManifestPayload', 'Assert-TreeMatchesManifest')) {
        $fn = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
        if (-not $fn) { throw "$name not found in install.ps1" }
        . ([scriptblock]::Create($fn.Extent.Text))
    }

    function New-SignedManifest {
        param($Rsa, [string]$PayloadText)
        $sig = $Rsa.SignData([System.Text.Encoding]::UTF8.GetBytes($PayloadText), 'SHA256')
        return (@{ payload = $PayloadText; signature = [Convert]::ToBase64String($sig) } | ConvertTo-Json)
    }
}

Describe 'Release manifest verification' {
    BeforeEach {
        $script:rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider 2048
        $script:pub = $script:rsa.ToXmlString($false)
        $script:sha = 'a' * 40
        $script:payload = (@{ version = 1; source_commit = $script:sha; files = @{ 'Src/daily_run.ps1' = 'x' } } | ConvertTo-Json -Compress)
    }
    AfterEach { $script:rsa.Dispose() }

    It 'accepts a correctly signed manifest' {
        $manifest = New-SignedManifest -Rsa $script:rsa -PayloadText $script:payload
        (Get-VerifiedManifestPayload -PublicKeyXml $script:pub -ManifestJson $manifest).source_commit | Should -Be $script:sha
    }

    It 'rejects a tampered payload' {
        $manifest = New-SignedManifest -Rsa $script:rsa -PayloadText $script:payload
        $tampered = $manifest.Replace('daily_run', 'evil_run')
        { Get-VerifiedManifestPayload -PublicKeyXml $script:pub -ManifestJson $tampered } | Should -Throw
    }

    It 'rejects a manifest signed with a different key' {
        $other = New-Object System.Security.Cryptography.RSACryptoServiceProvider 2048
        try {
            $manifest = New-SignedManifest -Rsa $other -PayloadText $script:payload
            { Get-VerifiedManifestPayload -PublicKeyXml $script:pub -ManifestJson $manifest } | Should -Throw
        }
        finally { $other.Dispose() }
    }

    It 'rejects a malformed manifest' {
        { Get-VerifiedManifestPayload -PublicKeyXml $script:pub -ManifestJson '{}' } | Should -Throw
    }
}

Describe 'Install tree verification' {
    BeforeEach {
        $script:root = Join-Path $TestDrive 'tree'
        New-Item -ItemType Directory -Path (Join-Path $script:root 'Src\Modules') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:root 'Src\daily_run.ps1') -Value 'run'
        Set-Content -LiteralPath (Join-Path $script:root 'Src\Modules\A.psm1') -Value 'mod'
        function Hash($p) { (Get-FileHash -LiteralPath (Join-Path $script:root $p) -Algorithm SHA256).Hash.ToLowerInvariant() }
        $script:good = [pscustomobject]@{ files = [pscustomobject]@{
            'Src/daily_run.ps1' = (Hash 'Src\daily_run.ps1')
            'Src/Modules/A.psm1' = (Hash 'Src\Modules\A.psm1')
        } }
    }

    It 'accepts a tree that matches' {
        { Assert-TreeMatchesManifest -Payload $script:good -Root $script:root } | Should -Not -Throw
    }

    It 'rejects a modified file' {
        Set-Content -LiteralPath (Join-Path $script:root 'Src\daily_run.ps1') -Value 'changed'
        { Assert-TreeMatchesManifest -Payload $script:good -Root $script:root } | Should -Throw
    }

    It 'rejects an extra executable file under Src' {
        Set-Content -LiteralPath (Join-Path $script:root 'Src\Modules\Evil.psm1') -Value 'evil'
        { Assert-TreeMatchesManifest -Payload $script:good -Root $script:root } | Should -Throw
    }

    It 'rejects a missing file' {
        Remove-Item -LiteralPath (Join-Path $script:root 'Src\Modules\A.psm1')
        { Assert-TreeMatchesManifest -Payload $script:good -Root $script:root } | Should -Throw
    }

    It 'rejects a manifest path that escapes the tree' {
        $bad = [pscustomobject]@{ files = [pscustomobject]@{ '../outside.ps1' = 'abc' } }
        { Assert-TreeMatchesManifest -Payload $bad -Root $script:root } | Should -Throw
    }
}
