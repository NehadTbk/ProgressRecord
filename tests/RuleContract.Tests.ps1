[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $ruleFolder = "$PSScriptRoot\..\src\ProgressRecord\Private\Rules"
    . "$ruleFolder\Test-RuleContract.ps1"
    . "$ruleFolder\Invoke-RuleAction.ps1"
    . "$PSScriptRoot\..\src\ProgressRecord\Private\Logging\Write-ProgressRecordLog.ps1"
    . "$PSScriptRoot\..\src\ProgressRecord\Private\Logging\Clear-ProgressRecordLog.ps1"

    # Keep the log of these tests out of the real log folder
    $script:ProgressRecordLogFolder = Join-Path $TestDrive 'logs'

    # A full rule that follows the contract. The action and revert write into the
    # state, so a test can see whether they ran.
    function Get-ValidRule {
        @{
            Name      = 'Example'
            Condition = { param($State) $State.AllDone }
            Action    = { param($State) $State.ActionRan = $true }
            Revert    = { param($State) $State.RevertRan = $true }
        }
    }
}

Describe 'Test-RuleContract' {
    Context 'valid rules' {
        It 'accepts a rule with every part' {
            Test-RuleContract -Rule (Get-ValidRule) | Should -BeTrue
        }

        It 'accepts a rule without Revert' {
            $rule = Get-ValidRule
            $rule.Remove('Revert')
            Test-RuleContract -Rule $rule | Should -BeTrue
        }
    }

    Context 'invalid rules' {
        It 'refuses something that is not a hashtable' {
            Test-RuleContract -Rule 'Shutdown' -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses $null' {
            Test-RuleContract -Rule $null -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses a rule without a name' {
            $rule = Get-ValidRule
            $rule.Remove('Name')
            Test-RuleContract -Rule $rule -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Name is missing'
        }

        It 'refuses a rule without a condition' {
            $rule = Get-ValidRule
            $rule.Remove('Condition')
            Test-RuleContract -Rule $rule -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Condition must be a script block'
        }

        It 'refuses a condition that is not a script block' {
            $rule = Get-ValidRule
            $rule.Condition = '$State.AllDone'
            Test-RuleContract -Rule $rule -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses a rule without an action' {
            $rule = Get-ValidRule
            $rule.Remove('Action')
            Test-RuleContract -Rule $rule -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Action must be a script block'
        }

        It 'refuses a Notice that is not a script block' {
            $rule = Get-ValidRule
            $rule.Notice = 'text'
            Test-RuleContract -Rule $rule -WarningAction SilentlyContinue | Should -BeFalse
            $rule.Notice = { 'text' }
            Test-RuleContract -Rule $rule | Should -BeTrue
        }

        It 'refuses a Revert that is not a script block' {
            $rule = Get-ValidRule
            $rule.Revert = $null
            Test-RuleContract -Rule $rule -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Revert must be a script block'
        }

        It 'reports every problem at once' {
            Test-RuleContract -Rule @{} -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings.Count | Should -Be 3
        }
    }
}

Describe 'Test-RuleContract with seconds' -ForEach 'Countdown', 'RepeatSeconds' {
    BeforeAll { $part = $_ }

    It '<Result> <Value>' -ForEach @(
        @{ Result = 'accepts'; Value = 60; Valid = $true }
        @{ Result = 'accepts'; Value = [long]0; Valid = $true }
        @{ Result = 'refuses'; Value = -1; Valid = $false }
        @{ Result = 'refuses'; Value = 1.5; Valid = $false }
        @{ Result = 'refuses'; Value = 86401; Valid = $false }
        @{ Result = 'refuses'; Value = '60'; Valid = $false }
    ) {
        $rule = Get-ValidRule
        $rule[$part] = $Value
        Test-RuleContract -Rule $rule -WarningAction SilentlyContinue | Should -Be $Valid
    }
}

Describe 'Test-RuleContract with ActWhenUnread' {
    It 'is <Valid> for <Value>' -ForEach @(
        @{ Value = $true; Valid = $true }
        @{ Value = 'yes'; Valid = $false }
    ) {
        $rule = Get-ValidRule
        $rule.ActWhenUnread = $Value
        Test-RuleContract -Rule $rule -WarningAction SilentlyContinue | Should -Be $Valid
    }
}

Describe 'Invoke-RuleAction' {
    BeforeEach {
        $state = @{ AllDone = $true }
    }

    It 'runs the action and passes the state to it' {
        Invoke-RuleAction -Rule (Get-ValidRule) -State $state | Should -BeTrue
        $state.ActionRan | Should -BeTrue
        $state.RevertRan | Should -BeNullOrEmpty
    }

    It 'runs Revert instead of the action with -Revert' {
        Invoke-RuleAction -Rule (Get-ValidRule) -State $state -Revert | Should -BeTrue
        $state.RevertRan | Should -BeTrue
        $state.ActionRan | Should -BeNullOrEmpty
    }

    It 'skips -Revert for a rule without Revert' {
        $rule = Get-ValidRule
        $rule.Remove('Revert')
        Invoke-RuleAction -Rule $rule -State $state -Revert | Should -BeFalse
    }

    It 'names the other PC in the log' {
        $rule = Get-ValidRule
        $rule.Computer = 'PC-A'
        $null = Invoke-RuleAction -Rule $rule -State $state
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match '\[Rule Example on PC-A\] Action done'
    }

    It 'changes nothing with -WhatIf' {
        Invoke-RuleAction -Rule (Get-ValidRule) -State $state -WhatIf | Should -BeFalse
        $state.ActionRan | Should -BeNullOrEmpty
    }

    It 'returns only $true, not what the action outputs' {
        $rule = Get-ValidRule
        $rule.Action = { 'some output'; 42 }
        $result = Invoke-RuleAction -Rule $rule -State $state
        $result | Should -HaveCount 1
        $result | Should -BeTrue
    }

    It 'catches an action that throws' {
        $rule = Get-ValidRule
        $rule.Action = { throw 'disk not found' }
        { Invoke-RuleAction -Rule $rule -State $state -WarningAction SilentlyContinue } | Should -Not -Throw
        Invoke-RuleAction -Rule $rule -State $state -WarningVariable warnings -WarningAction SilentlyContinue |
            Should -BeFalse
        $warnings -join "`n" | Should -Match 'ERROR \[Rule Example\] Action failed: disk not found'
    }

    It 'counts an error that only prints a message as a failure' {
        $rule = Get-ValidRule
        $rule.Action = { Write-Error 'could not pause'; $State.ActionRan = $true }
        Invoke-RuleAction -Rule $rule -State $state -WarningAction SilentlyContinue | Should -BeFalse
        $state.ActionRan | Should -BeNullOrEmpty
    }

    It 'logs the same error once when it gets the memory of the last try' {
        $rule = Get-ValidRule
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $failed = @{}
        foreach ($text in 'busy', 'busy', 'no access') {
            $rule.Action = [scriptblock]::Create("throw '$text'")
            Invoke-RuleAction -Rule $rule -State $state -Failed $failed -WarningAction SilentlyContinue | Should -BeFalse
        }
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        [regex]::Matches($log, 'Action failed: busy') | Should -HaveCount 1
        [regex]::Matches($log, 'Action failed: no access') | Should -HaveCount 1
        $rule.Action = { }
        $null = Invoke-RuleAction -Rule $rule -State $state -Failed $failed
        $failed.Count | Should -Be 0
    }

    It 'counts a program that ends with an error code as a failure' {
        $rule = Get-ValidRule
        $rule.Action = { cmd.exe /c exit 3; $State.ActionRan = $true }
        Invoke-RuleAction -Rule $rule -State $state -WarningAction SilentlyContinue | Should -BeFalse
        $state.ActionRan | Should -BeNullOrEmpty
    }

    It 'still returns $false when warnings are set to stop' {
        $rule = Get-ValidRule
        $rule.Action = { throw 'disk not found' }
        { Invoke-RuleAction -Rule $rule -State $state -WarningAction Stop 3>$null } | Should -Not -Throw
        Invoke-RuleAction -Rule $rule -State $state -WarningAction Stop 3>$null | Should -BeFalse
    }
}
