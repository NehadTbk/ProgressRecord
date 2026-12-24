[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    $pc = 'PR-VM01'

    # A made-up credential, built without a password in plain text in one string
    function Get-TestCredential {
        param([string]$Text = 'made-up-test-value')
        $secret = [securestring]::new()
        foreach ($char in $Text.ToCharArray()) { $secret.AppendChar($char) }
        [pscredential]::new('PR-VM01\tester', $secret)
    }
}

Describe 'Get-ProgressRecordCredentialPath' {
    It 'gives one file per PC in the profile of the user' {
        Get-ProgressRecordCredentialPath -ComputerName $pc |
            Should -Be (Join-Path $env:LOCALAPPDATA 'ProgressRecord\credentials\PR-VM01.xml')
    }

    It 'refuses a name that could point to another folder: <_>' -ForEach '..\other', 'a\b', 'C:x', 'PC.xml' {
        { Get-ProgressRecordCredentialPath -ComputerName $_ } | Should -Throw
    }
}

Describe 'Saved credentials' {
    BeforeEach {
        # Never the real folder of the user who runs the tests
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:path = Join-Path $TestDrive "$([guid]::NewGuid())\PR-VM01.xml"
        Mock Get-ProgressRecordCredentialPath { $script:path }
        Mock Get-Credential { throw 'the test should not ask for a credential' }
    }

    It 'reads back what was saved' {
        Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential)
        $credential = Get-ProgressRecordCredential -ComputerName $pc
        $credential.UserName | Should -Be 'PR-VM01\tester'
        $credential.GetNetworkCredential().Password | Should -Be 'made-up-test-value'
    }

    It 'keeps the password unreadable in the file and out of the log' {
        Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential)
        # Also not as the hex of the text, which is what an unencrypted SecureString looks like
        $hex = [System.Convert]::ToHexString([System.Text.Encoding]::Unicode.GetBytes('made-up-test-value'))
        $file = Get-Content -LiteralPath $script:path -Raw
        $file | Should -Not -Match 'made-up-test-value'
        $file | Should -Not -Match $hex
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match 'Credential saved for PR-VM01'
        $log | Should -Not -Match 'made-up-test-value'
    }

    It 'asks for the credential when none is given' {
        Mock Get-Credential { Get-TestCredential }
        Save-ProgressRecordCredential -ComputerName $pc
        Should -Invoke Get-Credential -Times 1 -Exactly
        (Get-ProgressRecordCredential -ComputerName $pc).UserName | Should -Be 'PR-VM01\tester'
    }

    It 'saves nothing when the question is cancelled' {
        Mock Get-Credential { }
        { Save-ProgressRecordCredential -ComputerName $pc } | Should -Throw '*nothing was saved*'
        Test-Path -LiteralPath $script:path | Should -BeFalse
    }

    It 'replaces an older file' {
        Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential)
        Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential -Text 'second-value')
        (Get-ProgressRecordCredential -ComputerName $pc).GetNetworkCredential().Password | Should -Be 'second-value'
    }

    It 'keeps the older file when saving fails halfway, and leaves nothing else behind' {
        Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential)
        Mock Export-Clixml {
            Set-Content -LiteralPath $LiteralPath -Value '<Objs half a file'
            throw 'disk full'
        }
        { Save-ProgressRecordCredential -ComputerName $pc -Credential (Get-TestCredential -Text 'second-value') } | Should -Throw '*disk full*'
        (Get-ProgressRecordCredential -ComputerName $pc).GetNetworkCredential().Password | Should -Be 'made-up-test-value'
        Get-ChildItem -Path (Split-Path $script:path -Parent) | Should -HaveCount 1
    }

    It 'writes nothing and asks nothing with -WhatIf' {
        Save-ProgressRecordCredential -ComputerName $pc -WhatIf
        Should -Invoke Get-Credential -Times 0 -Exactly
        Test-Path -LiteralPath (Split-Path $script:path -Parent) | Should -BeFalse
    }

    It 'returns nothing when there is no file' {
        Get-ProgressRecordCredential -ComputerName $pc | Should -BeNullOrEmpty
    }

    Context 'a file that can not be used' {
        BeforeEach {
            $null = New-Item -Path (Split-Path $script:path -Parent) -ItemType Directory
        }

        It 'throws a clear error for a damaged file' {
            Set-Content -LiteralPath $script:path -Value 'not a credential file'
            { Get-ProgressRecordCredential -ComputerName $pc } |
                Should -Throw '*PR-VM01*Save-ProgressRecordCredential -ComputerName PR-VM01*'
        }

        It 'throws a clear error for a file with something else in it' {
            'just text' | Export-Clixml -LiteralPath $script:path
            { Get-ProgressRecordCredential -ComputerName $pc } | Should -Throw '*it holds no credential*'
        }

        It 'throws a clear error when Windows can not decrypt the password' {
            # What a file from another user or another PC looks like: right form, wrong key
            Get-TestCredential | Export-Clixml -LiteralPath $script:path
            $xml = Get-Content -LiteralPath $script:path -Raw
            $broken = [regex]::Replace($xml, '(<SS N="Password">)([0-9a-f]+)', { param($m) $m.Groups[1].Value + ('0' * $m.Groups[2].Length) })
            $broken | Should -Not -Be $xml
            Set-Content -LiteralPath $script:path -Value $broken
            { Get-ProgressRecordCredential -ComputerName $pc } | Should -Throw '*Save it again*'
        }
    }
}
