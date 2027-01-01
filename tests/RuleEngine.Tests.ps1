[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
    Justification = 'Used in the script blocks of the fake rules')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    # A rule that is true while State.Want is true, and that remembers what it did in Calls
    function Get-TestDefinition {
        param([string]$Name = 'KeepAwake', [hashtable]$Extra = @{}, [string[]]$Without = @())
        $calls = $script:calls
        @{
            Name = $Name
            New  = {
                param($Settings, $Computer)
                # GetNewClosure only takes along the variables of this scope
                $log = $calls
                $who = "$Name $($Computer.Name)"
                $rule = @{
                    Name      = $Name
                    Condition = { param($State) $State.Want }
                    Action    = { $log.Add("Action $who") }.GetNewClosure()
                    Revert    = { $log.Add("Revert $who") }.GetNewClosure()
                }
                foreach ($key in $Extra.Keys) { $rule[$key] = $Extra[$key] }
                foreach ($key in $Without) { $rule.Remove($key) }
                $rule
            }.GetNewClosure()
        }
    }

    function Get-TestComputer {
        param([string]$Name = 'Central-PC', [bool]$IsCentral = $true, [hashtable]$Rules = @{ KeepAwake = @{ Enabled = $true } })
        @{ Name = $Name; Group = 'Group'; IsCentral = $IsCentral; Rules = $Rules }
    }

    # What the agent gives to a round: the name and the state of a PC
    function Get-TestRead {
        param([string]$Name = 'Central-PC', [bool]$Want = $true, [string]$Status = 'idle', [string[]]$Unread = @())
        @{ Name = $Name; State = @{ Want = $Want; Status = $Status; Unread = $Unread } }
    }

    function Get-TestLog {
        [string](Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw)
    }

    # Runs one round, this many seconds after the start
    function Step-Round {
        param([int]$Second, [object[]]$Computers = @(Get-TestRead), [switch]$DryRun)
        Invoke-RuleRound -Engine $engine -Computers $Computers -DryRun:$DryRun -Now $start.AddSeconds($Second) -WarningAction SilentlyContinue
    }
}

Describe 'Rule engine' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:definitions = @(Get-TestDefinition)
        Mock Get-RuleDefinition { $script:definitions }
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
    }

    Context 'New-RuleEngine' {
        It 'makes only the rules that are enabled, with the settings of the group of each PC' {
            $script:seen = @{}
            $script:definitions = @(
                @{ Name = 'LowDiskSpace'; New = { param($Settings, $Computer) $script:seen[$Computer.Name] = $Settings.MinFreeGB; @{ Name = 'LowDiskSpace'; Condition = { $false }; Action = { } } } }
                Get-TestDefinition
            )
            $computers = @(
                Get-TestComputer -Rules @{ LowDiskSpace = @{ Enabled = $true; MinFreeGB = 10 }; KeepAwake = @{ Enabled = $false } }
                Get-TestComputer -Name 'PC-A' -IsCentral $false -Rules @{ LowDiskSpace = @{ Enabled = $true; MinFreeGB = 25 }; KeepAwake = @{ Enabled = $true } }
            )
            $engine = New-RuleEngine -Computers $computers
            $engine.Computers[0].Rules.Rule.Name | Should -Be @('LowDiskSpace')
            $engine.Computers[1].Rules.Rule.Name | Should -Be @('LowDiskSpace', 'KeepAwake')
            $script:seen['Central-PC'] | Should -Be 10
            $script:seen['PC-A'] | Should -Be 25
            Get-TestLog | Should -Match 'Rules on PC-A: LowDiskSpace, KeepAwake'
        }

        It 'skips a rule that <What>, and still makes the others' -ForEach @(
            @{ What = 'can not be made'; New = { throw 'no settings' }; Log = '\[Rule Broken\] no settings' }
            @{ What = 'breaks the contract'; New = { @{ Name = 'Broken' } }; Log = '\[Rule Broken\] Skipped, it does not follow the rule contract' }
        ) {
            $script:definitions = @(@{ Name = 'Broken'; New = $New }; Get-TestDefinition)
            $rules = @{ Broken = @{ Enabled = $true }; KeepAwake = @{ Enabled = $true } }
            $engine = New-RuleEngine -Computers @(Get-TestComputer -Rules $rules) -WarningAction SilentlyContinue
            $engine.Computers[0].Rules.Rule.Name | Should -Be @('KeepAwake')
            Get-TestLog | Should -Match $Log
        }

        It 'makes the rules of the example config' {
            $config = Get-Content -Path "$PSScriptRoot\..\config\settings.example.json" -Raw | ConvertFrom-Json
            $engine = New-RuleEngine -Computers @(Get-ProgressRecordComputer -Config $config)
            $engine.Computers.Name | Should -Be @('Central-PC', 'PR-VM01')
            $engine.Computers.Rules | Should -HaveCount 2
        }
    }

    Context 'Invoke-RuleRound' {
        BeforeEach {
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
        }

        It 'puts the notices of the rules in the state, also when the condition is false' {
            $script:definitions = @(
                Get-TestDefinition -Extra @{ Notice = { 'one' } }
                Get-TestDefinition -Name 'LowDiskSpace' -Extra @{ Notice = { } }
                Get-TestDefinition -Name 'PauseOnGameOrCall' -Extra @{ Notice = { 'two' } }
            )
            $on = @{ Enabled = $true }
            $engine = New-RuleEngine -Computers @(Get-TestComputer -Rules @{ KeepAwake = $on; LowDiskSpace = $on; PauseOnGameOrCall = $on })
            $read = Get-TestRead -Want $false
            Step-Round 0 $read
            $read.State.Notices | Should -Be @('one', 'two')
            # An old notice of a PC that doesn't answer would look like a new one
            $read.State.Status = 'offline'
            Step-Round 1 $read
            $read.State.Notices | Should -HaveCount 0
        }

        It 'runs the action once when the condition becomes true, and Revert once when it stops' {
            Step-Round 0 (Get-TestRead -Want $false)
            $calls | Should -HaveCount 0
            1..3 | ForEach-Object { Step-Round $_ }
            $calls | Should -Be @('Action KeepAwake Central-PC')
            4..6 | ForEach-Object { Step-Round $_ (Get-TestRead -Want $false) }
            $calls | Should -Be @('Action KeepAwake Central-PC', 'Revert KeepAwake Central-PC')
            Step-Round 7
            $calls | Should -HaveCount 3
        }

        It 'does nothing when a rule without Revert stops' {
            $script:definitions = @(Get-TestDefinition -Without 'Revert')
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 0
            Step-Round 1 (Get-TestRead -Want $false)
            $calls | Should -Be @('Action KeepAwake Central-PC')
            $engine.Computers[0].Rules[0].Undo | Should -BeFalse
        }

        It 'keeps the rules of two PCs apart, and names the other PC in the log' {
            $engine = New-RuleEngine -Computers @((Get-TestComputer), (Get-TestComputer -Name 'PC-A' -IsCentral $false))
            Step-Round 0 @((Get-TestRead -Want $false), (Get-TestRead -Name 'PC-A'))
            $calls | Should -Be @('Action KeepAwake PC-A')
            Get-TestLog | Should -Match '\[Rule KeepAwake on PC-A\] Action done'
        }

        It 'does nothing <When>' -ForEach @(
            @{ When = 'for a PC that never answered'; Read = { @{ Name = 'Central-PC'; State = $null } } }
            @{ When = 'for a PC that is offline'; Read = { Get-TestRead -Status 'offline' } }
            @{ When = 'for a PC that is lost'; Read = { Get-TestRead -Status 'lost' } }
            @{ When = 'when a download source could not be read'; Read = { Get-TestRead -Unread 'Bits' } }
            @{ When = 'for a PC that is not in the list'; Read = { Get-TestRead -Name 'PC-X' } }
        ) {
            Step-Round 0 (& $Read)
            $calls | Should -HaveCount 0
        }

        It 'does not undo anything either while a PC is <_>, only when it answers again' -ForEach 'offline', 'lost' {
            Step-Round 0
            Step-Round 1 (Get-TestRead -Want $false -Status $_)
            $calls | Should -Be @('Action KeepAwake Central-PC')
            Step-Round 2 (Get-TestRead -Want $false)
            $calls | Should -Be @('Action KeepAwake Central-PC', 'Revert KeepAwake Central-PC')
        }

        It 'tries a failed action again after a minute, and still undoes it' {
            $script:definitions = @(Get-TestDefinition -Extra @{ Action = { $script:calls.Add('Try'); throw 'no access' } })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            foreach ($second in 0, 1, 25, 50, 59) { Step-Round $second }
            $calls | Should -Be @('Try')
            Step-Round 60
            $calls | Should -Be @('Try', 'Try')
            Step-Round 61 (Get-TestRead -Want $false)
            $calls | Should -Be @('Try', 'Try', 'Revert KeepAwake Central-PC')
            [regex]::Matches((Get-TestLog), 'Action failed: no access') | Should -HaveCount 1
            # A next time it is news again
            Step-Round 62
            [regex]::Matches((Get-TestLog), 'Action failed: no access') | Should -HaveCount 2
        }

        It 'tries a failed Revert again after a minute, until it works' {
            $script:fail = $true
            $script:definitions = @(Get-TestDefinition -Extra @{ Revert = { $script:calls.Add('Undo'); if ($script:fail) { throw 'busy' } } })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 0
            foreach ($second in 1, 2, 30, 60) { Step-Round $second (Get-TestRead -Want $false) }
            $calls | Should -Be @('Action KeepAwake Central-PC', 'Undo')
            $script:fail = $false
            foreach ($second in 61, 62) { Step-Round $second (Get-TestRead -Want $false) }
            $calls | Should -Be @('Action KeepAwake Central-PC', 'Undo', 'Undo')
        }

        It 'logs a condition that <What> once, and the other rules still run' -ForEach @(
            @{ What = 'fails'; Condition = { throw 'no speed' }; Log = 'Condition failed: no speed' }
            @{ What = 'returns nothing'; Condition = { }; Log = 'it must return \$true or \$false' }
            @{ What = 'returns a list'; Condition = { $false, $false }; Log = 'it must return \$true or \$false' }
        ) {
            $script:definitions = @((Get-TestDefinition -Name 'Broken' -Extra @{ Condition = $Condition }), (Get-TestDefinition))
            $rules = @{ Broken = @{ Enabled = $true }; KeepAwake = @{ Enabled = $true } }
            $engine = New-RuleEngine -Computers @(Get-TestComputer -Rules $rules)
            0..2 | ForEach-Object { Step-Round $_ }
            $calls | Should -Be @('Action KeepAwake Central-PC')
            [regex]::Matches((Get-TestLog), $Log) | Should -HaveCount 1
        }

        It 'logs the action and Revert once in a dry run, and does neither' {
            0..70 | ForEach-Object { Step-Round $_ -DryRun }
            71..73 | ForEach-Object { Step-Round $_ (Get-TestRead -Want $false) -DryRun }
            $calls | Should -HaveCount 0
            $log = Get-TestLog
            [regex]::Matches($log, '\[Rule KeepAwake\] Dry run, would run Action') | Should -HaveCount 1
            [regex]::Matches($log, '\[Rule KeepAwake\] Dry run, would run Revert') | Should -HaveCount 1
        }
    }

    Context 'other PCs, repeating and unread sources' {
        It 'gives a condition every PC, also one that did not answer' {
            $script:definitions = @(Get-TestDefinition -Extra @{ Condition = { param($State, $Computers, $Now) $script:all = $Computers; $script:time = $Now; $false } })
            $engine = New-RuleEngine -Computers @((Get-TestComputer), (Get-TestComputer -Name 'PC-A' -IsCentral $false -Rules @{}), (Get-TestComputer -Name 'PC-B' -IsCentral $false -Rules @{}))
            Step-Round 0 @((Get-TestRead), (Get-TestRead -Name 'PC-A' -Unread 'Bits'), @{ Name = 'PC-B'; State = $null })
            $script:all.Name | Should -Be @('Central-PC', 'PC-A', 'PC-B')
            $script:all.Ready | Should -Be @($true, $false, $false)
            $script:all[1].State.Want | Should -BeTrue
            $script:all[2].State | Should -BeNullOrEmpty
            $script:time | Should -Be $engine.LastRound
        }

        It 'gives the rule of another PC its target' {
            $script:definitions = @(@{ Name = 'KeepAwake'; New = { param($Settings, $Computer, $Target) $script:calls.Add("$($Computer.Name) $($Target.Id)") } })
            $null = New-RuleEngine -Computers @((Get-TestComputer), (Get-TestComputer -Name 'PC-A' -IsCentral $false)) -Targets @(@{ Name = 'PC-A'; Id = 7 })
            $calls | Should -Be @('Central-PC ', 'PC-A 7')
        }

        It 'runs a rule with ActWhenUnread also while a source can not be read, not while the PC is lost' {
            $script:definitions = @(Get-TestDefinition -Extra @{ ActWhenUnread = $true })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 0 (Get-TestRead -Status 'lost')
            $calls | Should -HaveCount 0
            Step-Round 1 (Get-TestRead -Unread 'Bits')
            $calls | Should -HaveCount 1
        }

        It 'repeats an action with RepeatSeconds, and logs it once' {
            $script:definitions = @(Get-TestDefinition -Extra @{ RepeatSeconds = 20 })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            0..45 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 3
            [regex]::Matches((Get-TestLog), 'Action done') | Should -HaveCount 1
            46..70 | ForEach-Object { Step-Round $_ (Get-TestRead -Want $false) }
            $calls | Should -HaveCount 4
            $calls[-1] | Should -Be 'Revert KeepAwake Central-PC'
        }

        It 'repeats right away when the PC was <_>, it can have restarted' -ForEach 'offline', 'lost' {
            $script:definitions = @(Get-TestDefinition -Extra @{ RepeatSeconds = 300 })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 0
            Step-Round 1 (Get-TestRead -Status $_)
            $calls | Should -HaveCount 1
            2..5 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 2
        }

        It 'tries a repeat that failed again after a minute, and says when it works' {
            $script:fail = $false
            $script:definitions = @(Get-TestDefinition -Extra @{ RepeatSeconds = 300; Action = { $script:calls.Add('Try'); if ($script:fail) { throw 'busy' } } })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 0
            $script:fail = $true
            foreach ($second in 20, 40, 60, 80, 100, 120, 140, 160, 180, 200, 220, 240, 260, 280, 300, 320, 340) { Step-Round $second }
            $calls | Should -HaveCount 2
            $script:fail = $false
            Step-Round 360
            $calls | Should -HaveCount 3
            $log = Get-TestLog
            [regex]::Matches($log, 'Action failed: busy') | Should -HaveCount 1
            [regex]::Matches($log, 'Action done') | Should -HaveCount 2
        }

        It 'does not repeat in a dry run' {
            $script:definitions = @(Get-TestDefinition -Extra @{ RepeatSeconds = 5 })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            0..20 | ForEach-Object { Step-Round $_ -DryRun }
            [regex]::Matches((Get-TestLog), 'would run Action') | Should -HaveCount 1
        }
    }

    Context 'countdown' {
        BeforeEach {
            # Int64, like a number from the config
            $script:definitions = @(Get-TestDefinition -Extra @{ Countdown = [long]10 })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
        }

        It 'runs the action once when it ends' {
            0..9 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 0
            10..12 | ForEach-Object { Step-Round $_ }
            $calls | Should -Be @('Action KeepAwake Central-PC')
            [regex]::Matches((Get-TestLog), 'Countdown of 10 seconds started') | Should -HaveCount 1
        }

        It 'goes on after a source that could not be read for a moment, but never acts meanwhile' {
            0..8 | ForEach-Object { Step-Round $_ }
            $read = Get-TestRead -Unread 'Bits'
            Step-Round 9 $read
            # The button to stop it must not go away meanwhile
            $read.State.Countdown | Should -Be 1
            10..12 | ForEach-Object { Step-Round $_ $read }
            $read.State.Countdown | Should -Be 0
            $calls | Should -HaveCount 0
            Step-Round 13
            $calls | Should -Be @('Action KeepAwake Central-PC')
        }

        It 'stops after 10 seconds in which a source could not be read' {
            0..2 | ForEach-Object { Step-Round $_ }
            3..14 | ForEach-Object { Step-Round $_ (Get-TestRead -Unread 'Bits') }
            Get-TestLog | Should -Match 'Countdown stopped, the downloads of this PC can not be read now'
            15..24 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 0
            Step-Round 25
            $calls | Should -HaveCount 1
        }

        It 'gives the seconds left and its text to the display, and runs CountdownStart once' {
            $script:definitions = @(Get-TestDefinition -Extra @{ Countdown = 10; CountdownText = 'Shutting down'; CountdownStart = { param($State, $Seconds) $script:started += "$Seconds;" } })
            $script:started = ''
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            $read = Get-TestRead
            0..3 | ForEach-Object { Step-Round $_ $read }
            $read.State.Countdown | Should -Be 7
            $read.State.Notices | Should -Be 'Shutting down in 7 seconds'
            $script:started | Should -Be '10;'
            4..10 | ForEach-Object { Step-Round $_ $read }
            $read.State.Countdown | Should -Be $null
            # Nobody gets a message in a dry run
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            Step-Round 11 $read -DryRun
            $read.State.Countdown | Should -Be 10
            $script:started | Should -Be '10;'
        }

        It 'stops <When>, and starts from the beginning after that' -ForEach @(
            @{ When = 'when the condition is no longer true'; Read = { Get-TestRead -Want $false }; Log = 'Countdown stopped, the condition is no longer true' }
            @{ When = 'when the PC is lost'; Read = { Get-TestRead -Status 'lost' }; Log = 'Countdown stopped, the downloads of this PC can not be read now' }
        ) {
            0..8 | ForEach-Object { Step-Round $_ }
            Step-Round 9 (& $Read)
            10..19 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 0
            Get-TestLog | Should -Match $Log
            Step-Round 20
            $calls | Should -HaveCount 1
        }

        It 'starts again <When>' -ForEach @(
            @{ When = 'after this PC was asleep'; Second = 3600 }
            @{ When = 'when the clock is set back'; Second = -3600 }
        ) {
            Step-Round 0
            Step-Round $Second
            Step-Round ($Second + 9)
            $calls | Should -HaveCount 0
            Step-Round ($Second + 10)
            $calls | Should -HaveCount 1
        }

        It 'goes on when Windows corrects its clock a little' {
            foreach ($second in 0, 5, 3, 9, 10) { Step-Round $second }
            $calls | Should -HaveCount 1
        }

        It 'counts down again before it tries a failed action again, and logs that once' {
            $script:definitions = @(Get-TestDefinition -Extra @{ Countdown = 10; Action = { $script:calls.Add('Try'); throw 'no access' } })
            $engine = New-RuleEngine -Computers @(Get-TestComputer)
            0..79 | ForEach-Object { Step-Round $_ }
            $calls | Should -HaveCount 1
            Step-Round 80
            $calls | Should -HaveCount 2
            [regex]::Matches((Get-TestLog), 'Countdown of 10 seconds started') | Should -HaveCount 1
        }

        It 'also counts down in a dry run' {
            0..12 | ForEach-Object { Step-Round $_ -DryRun }
            $calls | Should -HaveCount 0
            [regex]::Matches((Get-TestLog), 'would run Action') | Should -HaveCount 1
        }
    }

    Context 'Stop-RuleEngine' {
        BeforeEach {
            $engine = New-RuleEngine -Computers @((Get-TestComputer), (Get-TestComputer -Name 'PC-A' -IsCentral $false))
        }

        It 'undoes what is still active, once' {
            Step-Round 0 @((Get-TestRead), (Get-TestRead -Name 'PC-A' -Want $false))
            Stop-RuleEngine -Engine $engine
            Stop-RuleEngine -Engine $engine
            $calls | Should -Be @('Action KeepAwake Central-PC', 'Revert KeepAwake Central-PC')
        }

        It 'only logs it for another PC that does not answer' {
            Step-Round 0 @((Get-TestRead -Want $false), (Get-TestRead -Name 'PC-A'))
            Step-Round 1 @((Get-TestRead -Want $false), (Get-TestRead -Name 'PC-A' -Status 'lost'))
            Stop-RuleEngine -Engine $engine -WarningAction SilentlyContinue
            $calls | Should -Be @('Action KeepAwake PC-A')
            Get-TestLog | Should -Match "\[Warning\] \[Rule KeepAwake on PC-A\] Revert skipped, the PC doesn't answer"
        }

        It 'goes on with the next rule when a Revert fails' {
            $engine.Computers[0].Rules[0].Rule.Revert = { throw 'busy' }
            Step-Round 0 @((Get-TestRead), (Get-TestRead -Name 'PC-A'))
            Stop-RuleEngine -Engine $engine -WarningAction SilentlyContinue
            $calls | Should -Contain 'Revert KeepAwake PC-A'
        }

        It 'changes nothing in a dry run' {
            Step-Round 0 -DryRun
            Stop-RuleEngine -Engine $engine -DryRun
            $calls | Should -HaveCount 0
            Get-TestLog | Should -Match 'Dry run, would run Revert'
        }
    }

    It 'knows only rules that have settings in the config' {
        # Without the mock
        $names = @(& (Get-Item function:Get-RuleDefinition).ScriptBlock | ForEach-Object { $_.Name })
        $schema = Get-Content -Path "$PSScriptRoot\..\src\ProgressRecord\Config\settings.schema.json" -Raw | ConvertFrom-Json
        $known = $schema.'$defs'.group.properties.Rules.properties.PSObject.Properties.Name
        $known | Should -HaveCount 4
        $names | Where-Object { $_ -notin $known } | Should -BeNullOrEmpty
    }
}

Describe 'Read-AdapterProgress' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $good = @{ Name = 'Good'; Supports = @(); GetProgress = { 'item' } }
    }

    It 'tells a source that failed apart from one without downloads' {
        $empty = @{ Name = 'Empty'; Supports = @(); GetProgress = { } }
        $broken = @{ Name = 'Broken'; Supports = @(); GetProgress = { 'half'; throw 'no access' } }
        $pc = 'PC-A'
        $read = Read-AdapterProgress -Adapters @($good, $empty, $broken) -ComputerName $pc -WarningAction SilentlyContinue
        $read.Items | Should -Be @('item')
        $read.Unread | Should -Be @('Broken')
        Get-TestLog | Should -Match '\[Adapter Broken on PC-A\] no access'
    }

    It 'asks an adapter that reads in the background whether its answer is good (<_>)' -ForEach $true, $false {
        $script:good = $_
        $slow = @{ Name = 'Slow'; Supports = @(); GetProgress = { 'old item' }; IsRead = { $script:good } }
        $read = Read-AdapterProgress -Adapters @($slow)
        $read.Items | Should -Be @('old item')
        $read.Unread.Count | Should -Be ([int](-not $_))
    }

    It 'works without adapters' {
        $read = Read-AdapterProgress -Adapters @()
        $read.Items | Should -HaveCount 0
        $read.Unread | Should -HaveCount 0
    }
}
