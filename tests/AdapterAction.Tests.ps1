[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    . "$moduleFolder\Private\Logging\Write-ProgressRecordLog.ps1"
    . "$moduleFolder\Private\Logging\Clear-ProgressRecordLog.ps1"
    . "$moduleFolder\Private\Adapters\Invoke-AdapterAction.ps1"

    # A fake adapter that remembers the actions it got
    function Get-TestAdapter {
        $calls = [System.Collections.Generic.List[string]]::new()
        @{
            Name     = 'Fake'
            Supports = @('Pause', 'Resume', 'Cancel')
            Pause    = { param($Id) $calls.Add("Pause $Id"); $true }.GetNewClosure()
            Resume   = { param($Id) $calls.Add("Resume $Id"); $true }.GetNewClosure()
            Cancel   = { param($Id) $calls.Add("Cancel $Id"); $true }.GetNewClosure()
            Calls    = $calls
        }
    }

    function Get-TestLog {
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
    }
}

Describe 'Invoke-AdapterAction' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $adapter = Get-TestAdapter
    }

    It 'runs the action, returns true and logs it' {
        Invoke-AdapterAction -Adapter $adapter -Action Pause -Id 'job1' -Name 'PR-test' | Should -BeTrue
        $adapter.Calls | Should -Be @('Pause job1')
        Get-TestLog | Should -Match '\[Adapter Fake\] Pause done Id=job1 Name=PR-test'
    }

    It 'calls nothing with -WhatIf and logs what it would do' {
        Invoke-AdapterAction -Adapter $adapter -Action Cancel -Id 'job1' -Name 'PR-test' -WhatIf | Should -BeFalse
        $adapter.Calls | Should -HaveCount 0
        Get-TestLog | Should -Match 'Dry run, would Cancel Id=job1 Name=PR-test'
    }

    It 'calls nothing when the caller runs with -WhatIf' {
        $WhatIfPreference = $true
        Invoke-AdapterAction -Adapter $adapter -Action Pause -Id 'job1' | Should -BeFalse
        $adapter.Calls | Should -HaveCount 0
    }

    It 'returns false and logs an error when the action fails' {
        $adapter.Resume = { param($Id) throw "No BITS job with id $Id" }
        Invoke-AdapterAction -Adapter $adapter -Action Resume -Id 'job1' -WarningAction SilentlyContinue | Should -BeFalse
        Get-TestLog | Should -Match '\[Error\] \[Adapter Fake\] Resume failed: No BITS job with id job1'
    }

    It 'also catches an error that would normally only print a message' {
        $adapter.Pause = { param($Id) Write-Error "could not pause $Id" }
        Invoke-AdapterAction -Adapter $adapter -Action Pause -Id 'job1' -WarningAction SilentlyContinue | Should -BeFalse
        Get-TestLog | Should -Match 'Pause failed: could not pause'
    }

    It 'counts a program that ends with an error code as failed' {
        $adapter.Cancel = { param($Id) cmd.exe /c "exit 3 & rem $Id" }
        Invoke-AdapterAction -Adapter $adapter -Action Cancel -Id 'job1' -WarningAction SilentlyContinue | Should -BeFalse
        Get-TestLog | Should -Match 'Cancel failed'
    }

    It 'refuses an action the adapter does not support' {
        $adapter.Supports = @('Cancel')
        Invoke-AdapterAction -Adapter $adapter -Action Pause -Id 'job1' -WarningAction SilentlyContinue | Should -BeFalse
        $adapter.Calls | Should -HaveCount 0
        Get-TestLog | Should -Match '\[Warning\] \[Adapter Fake\] Pause refused'
    }

    It 'refuses an action that has no script block' {
        $adapter.Remove('Resume')
        Invoke-AdapterAction -Adapter $adapter -Action Resume -Id 'job1' -WarningAction SilentlyContinue | Should -BeFalse
        Get-TestLog | Should -Match 'Resume refused'
    }

    It 'refuses an unknown action' {
        { Invoke-AdapterAction -Adapter $adapter -Action Delete -Id 'job1' } | Should -Throw
    }
}
