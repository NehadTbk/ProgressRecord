[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Only a fake function for the tests')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    function Get-TestItem {
        param([string]$Status = 'Downloading', [long]$Bytes = 100, [string]$Id = 'job1', [string]$Source = 'Bits')
        [pscustomobject]@{ Id = $Id; Source = $Source; Status = $Status; BytesDone = $Bytes }
    }

    # A PC with its downloads, as a condition gets it
    function Get-TestPC {
        param([object[]]$Items = @(), [string]$Name = 'Central-PC', [string[]]$Unread = @(), [string]$Status = 'downloading')
        @{ Name = $Name; IsCentral = $Name -eq 'Central-PC'; Ready = $true; State = @{ Items = $Items; Unread = $Unread; Status = $Status } }
    }
}

Describe 'Test-DownloadActive' {
    BeforeEach {
        $memory = @{}
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        $clock = @{ Minute = 0.0 }
        # The answer, this many minutes after the start. Looks every 15 seconds until then,
        # with -Jump only at the end
        function Test-Minute([double]$Minute, [object[]]$Computers, [switch]$Jump) {
            while (-not $Jump -and $clock.Minute + 0.25 -lt $Minute) {
                $clock.Minute += 0.25
                $null = Test-DownloadActive -Computers $Computers -Memory $memory -Now $start.AddMinutes($clock.Minute)
            }
            $clock.Minute = $Minute
            Test-DownloadActive -Computers $Computers -Memory $memory -Now $start.AddMinutes($Minute)
        }
    }

    It 'is <Expected> for a download that is <Status>' -ForEach @(
        @{ Status = 'Downloading'; Expected = $true }
        @{ Status = 'Waiting'; Expected = $true }
        @{ Status = 'Paused'; Expected = $false }
        @{ Status = 'Done'; Expected = $false }
        @{ Status = 'Failed'; Expected = $false }
    ) {
        Test-Minute 0 (Get-TestPC (Get-TestItem -Status $Status)) | Should -Be $Expected
    }

    It 'is false without downloads, and for a PC that never answered' {
        Test-Minute 0 @((Get-TestPC), @{ Name = 'PC-A'; State = $null }) | Should -BeFalse
    }

    It 'lets go after 15 minutes without new bytes, and counts again with new ones' {
        Test-Minute 0 (Get-TestPC (Get-TestItem)) | Should -BeTrue
        Test-Minute 14.9 (Get-TestPC (Get-TestItem)) | Should -BeTrue
        Test-Minute 15 (Get-TestPC (Get-TestItem)) | Should -BeFalse
        Test-Minute 50 (Get-TestPC (Get-TestItem)) | Should -BeFalse
        Test-Minute 51 (Get-TestPC (Get-TestItem -Bytes 200)) | Should -BeTrue
        Test-Minute 65 (Get-TestPC (Get-TestItem -Bytes 200)) | Should -BeTrue
    }

    It 'does not count the time in which nobody looked' {
        $pc = Get-TestPC (Get-TestItem)
        Test-Minute 0 $pc | Should -BeTrue
        Test-Minute 10 $pc | Should -BeTrue
        # The PC slept, or the clock was set forward
        Test-Minute 200 $pc -Jump | Should -BeTrue
        Test-Minute 204 $pc | Should -BeTrue
        Test-Minute 206 $pc | Should -BeFalse
    }

    It 'stays true while one of two downloads still moves' {
        foreach ($minute in 0..30) {
            $items = @(Get-TestItem -Id 'stuck'; Get-TestItem -Id 'runs' -Bytes $minute)
            Test-Minute $minute (Get-TestPC $items) | Should -BeTrue
        }
    }

    It 'keeps the same id on two PCs apart' {
        $null = Test-Minute 0 @((Get-TestPC (Get-TestItem)), (Get-TestPC (Get-TestItem -Bytes 5) -Name 'PC-A'))
        $memory.Count | Should -Be 2
        Test-Minute 15 @((Get-TestPC (Get-TestItem)), (Get-TestPC (Get-TestItem -Bytes 5) -Name 'PC-A')) | Should -BeFalse
    }

    It 'remembers a download while its source can not be read, for 15 minutes at most' {
        $null = Test-Minute 0 (Get-TestPC (Get-TestItem))
        Test-Minute 10 (Get-TestPC -Unread 'Bits') | Should -BeTrue
        Test-Minute 15 (Get-TestPC -Unread 'Bits') | Should -BeFalse
    }

    It 'forgets a download that is <What>' -ForEach @(
        @{ What = 'gone'; Pc = { Get-TestPC } }
        @{ What = 'gone while another source can not be read'; Pc = { Get-TestPC -Unread 'Steam' } }
        @{ What = 'paused while its source can not be read'; Pc = { Get-TestPC (Get-TestItem -Status 'Paused') -Unread 'Bits' } }
    ) {
        $null = Test-Minute 0 (Get-TestPC (Get-TestItem))
        Test-Minute 1 (& $Pc) | Should -BeFalse
        $memory.Count | Should -Be 0
    }

    It 'does not stay true for hours when the clock is set back' {
        $null = Test-Minute 0 (Get-TestPC (Get-TestItem))
        Test-Minute -120 (Get-TestPC (Get-TestItem)) -Jump | Should -BeTrue
        Test-Minute -105 (Get-TestPC (Get-TestItem)) | Should -BeFalse
    }
}

Describe 'New-KeepAwakeRule' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $now = [datetime]::UtcNow
        $busy = Get-TestPC (Get-TestItem)
        $idle = Get-TestPC
    }

    Context 'this PC' {
        BeforeEach {
            $script:asked = [System.Collections.Generic.List[bool]]::new()
            # The rule keeps the function itself, so a Mock would not be used
            function Set-AgentKeepAwake { param([bool]$Enabled) $script:asked.Add($Enabled) }
            $rule = New-KeepAwakeRule
        }

        It 'follows the contract' {
            Test-RuleContract -Rule $rule | Should -BeTrue
            $rule.Name | Should -Be 'KeepAwake'
        }

        It 'looks at every PC' {
            & $rule.Condition $idle.State @($idle, (Get-TestPC -Name 'PC-A')) $now | Should -BeFalse
            & $rule.Condition $idle.State @($idle, (Get-TestPC (Get-TestItem) -Name 'PC-A')) $now | Should -BeTrue
        }

        It 'asks Windows to stay awake, and takes it back' {
            & $rule.Action $busy.State
            & $rule.Revert $idle.State
            $script:asked | Should -Be @($true, $false)
        }
    }

    Context 'another PC' {
        BeforeEach {
            $queue = [System.Collections.Generic.Queue[object]]::new()
            $pc = 'PC-A'
            $rule = New-KeepAwakeRule -ActionQueue $queue -ComputerName $pc
        }

        It 'follows the contract' {
            Test-RuleContract -Rule $rule | Should -BeTrue
        }

        It 'only looks at its own PC' {
            & $rule.Condition $idle.State @($busy, (Get-TestPC -Name 'PC-A')) $now | Should -BeFalse
            & $rule.Condition $busy.State @($idle, $busy) $now | Should -BeTrue
        }

        It 'puts its actions in the queue, quiet from the second time' {
            & $rule.Action $busy.State
            & $rule.Action $busy.State
            & $rule.Revert $idle.State
            & $rule.Action $busy.State
            $queue.Action | Should -Be @('KeepAwake', 'KeepAwake', 'LetSleep', 'KeepAwake')
            @($queue | ForEach-Object { [bool]$_.Quiet }) | Should -Be @($false, $true, $false, $false)
            @($queue | ForEach-Object { [bool]$_.OnStop }) | Should -Be @($false, $false, $true, $false)
        }

        It 'can not be made without a connection' {
            { New-KeepAwakeRule -ComputerName $pc } | Should -Throw '*no connection to PC-A*'
        }
    }

    It 'is made for this PC and for the others' {
        $queue = [System.Collections.Generic.Queue[object]]::new()
        $rules = @{ KeepAwake = @{ Enabled = $true } }
        $engine = New-RuleEngine -Targets @(@{ Name = 'PC-A'; ActionQueue = $queue }) -Computers @(
            @{ Name = 'Central-PC'; IsCentral = $true; Rules = $rules }
            @{ Name = 'PC-A'; IsCentral = $false; Rules = $rules }
        )
        $engine.Computers.Rules.Rule.Name | Should -Be @('KeepAwake', 'KeepAwake')
        $reads = @((Get-TestPC -Status 'idle'), (Get-TestPC (Get-TestItem) -Name 'PC-A'))
        Invoke-RuleRound -Engine $engine -Computers $reads -DryRun
        $queue | Should -HaveCount 0
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match '\[Rule KeepAwake\] Dry run, would run Action'
        $log | Should -Match '\[Rule KeepAwake on PC-A\] Dry run, would run Action'
    }
}

Describe 'Set-AgentKeepAwake' {
    It 'is accepted by Windows' {
        { Set-AgentKeepAwake -Enabled $true } | Should -Not -Throw
        { Set-AgentKeepAwake -Enabled $false } | Should -Not -Throw
    }
}

Describe 'Invoke-KeepAwakeTask' {
    BeforeEach {
        $script:task = $null
        # Never a real task on the PC that runs the tests
        Mock Get-ScheduledTask { $script:task }
        Mock New-ScheduledTaskAction { [pscustomobject]@{ Arguments = $Argument } }
        Mock New-ScheduledTaskPrincipal { "principal $UserId" }
        Mock New-ScheduledTaskSettingsSet { "settings $MultipleInstances" }
        Mock Register-ScheduledTask { $script:task = [pscustomobject]@{ Actions = @($Action) } } -RemoveParameterType Action, Principal, Settings
        Mock Start-ScheduledTask { }
        Mock Stop-ScheduledTask { }
        Mock Unregister-ScheduledTask { }
    }

    It 'makes the task once, as SYSTEM, and starts it every time' {
        Invoke-KeepAwakeTask -Action Start
        Invoke-KeepAwakeTask -Action Start
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Principal -eq 'principal SYSTEM' -and $Settings -eq 'settings Parallel' }
        Should -Invoke Start-ScheduledTask -Times 2 -Exactly -ParameterFilter { $TaskName -eq 'ProgressRecord KeepAwake' }
    }

    It 'makes it again when another version left a different one' {
        $script:task = [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = 'old' }) }
        Invoke-KeepAwakeTask -Action Start
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly
    }

    It 'has code that runs for 15 minutes and survives the quotes of the task' {
        Invoke-KeepAwakeTask -Action Start
        $script:task.Actions[0].Arguments -match '-Command "(?<Code>[^"]+)"$' | Should -BeTrue
        $code = $Matches.Code
        $code | Should -Match 'Start-Sleep -Seconds 900'
        # Really run it, without the 15 minutes
        $output = powershell.exe -NoProfile -NonInteractive -Command ($code.Replace('Start-Sleep -Seconds 900', '').Replace('[void]', '') + '; "ready"')
        $LASTEXITCODE | Should -Be 0
        $output | Should -HaveCount 3
        $output[0] | Should -Not -Be '0'
        $output[-1] | Should -Be 'ready'
    }

    It 'stops the runs and removes the task' {
        $script:task = [pscustomobject]@{ Actions = @() }
        Invoke-KeepAwakeTask -Action Stop
        Should -Invoke Stop-ScheduledTask -Times 1 -Exactly
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
        Should -Invoke Start-ScheduledTask -Times 0 -Exactly
    }

    It 'does nothing when there is no task to stop' {
        Invoke-KeepAwakeTask -Action Stop
        Should -Invoke Stop-ScheduledTask -Times 0 -Exactly
        Should -Invoke Unregister-ScheduledTask -Times 0 -Exactly
    }
}
