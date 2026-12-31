[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    # A collector that doesn't touch CIM
    function Get-TestCollector {
        @{
            Session        = $null
            OwnsSession    = $false
            ExcludeAdapter = @()
            Downloads      = @{}
            Peak           = 0.0
            NetMbps        = 0.0
            DiskMBps       = 0.0
        }
    }

    # A fake adapter that returns the given items and remembers the actions it got
    function Get-TestAdapter {
        param([object[]]$Items = @(), [string]$Name = 'Fake')
        $calls = [System.Collections.Generic.List[string]]::new()
        $list = $Items
        @{
            Name        = $Name
            Supports    = @('Pause', 'Resume', 'Cancel')
            GetProgress = { $list }.GetNewClosure()
            Pause       = { param($Id) $calls.Add("Pause $Id"); $true }.GetNewClosure()
            Resume      = { param($Id) $calls.Add("Resume $Id"); $true }.GetNewClosure()
            Cancel      = { param($Id) $calls.Add("Cancel $Id"); $true }.GetNewClosure()
            Calls       = $calls
        }
    }

    # The example config, so the tests use the same shape as a real one
    function Get-TestConfig {
        param([bool]$DryRun = $false, [string]$LogFolder)
        $config = Get-Content -Path "$PSScriptRoot\..\config\settings.example.json" -Raw | ConvertFrom-Json
        $config.Agent.DryRun = $DryRun
        if ($LogFolder) { $config.Agent | Add-Member -NotePropertyName LogFolder -NotePropertyValue $LogFolder }
        $config
    }

    # A display that keeps the lines it gets and hands out the given commands once
    function Get-TestDisplay {
        param([string[]]$Commands = @())
        $lines = [System.Collections.Generic.List[string]]::new()
        $queue = [System.Collections.Generic.Queue[string]]::new()
        foreach ($c in $Commands) { $queue.Enqueue($c) }
        @{
            Name    = 'Test'
            Send    = { param($Line) $lines.Add($Line) }.GetNewClosure()
            Receive = { while ($queue.Count) { $queue.Dequeue() } }.GetNewClosure()
            Lines   = $lines
        }
    }

    function Get-TestItem {
        param(
            [string]$Id = 'job1',
            [string]$Status = 'Downloading',
            [long]$Done = 100,
            [object]$Total = 1000,
            [string]$Source = 'Fake'
        )
        $item = @{ Id = $Id; Source = $Source; Status = $Status; BytesDone = $Done; Speed = 0; IsDone = ($Status -eq 'Done') }
        if ($null -ne $Total) { $item.BytesTotal = [long]$Total }
        New-ProgressItem @item
    }
}

Describe 'New-AgentState' {
    BeforeEach {
        $collector = Get-TestCollector
        $adapter = Get-TestAdapter
    }

    It 'is idle without downloads' {
        $state = New-AgentState -Collector $collector -Items @() -Adapters @($adapter)
        $state.Status | Should -Be 'idle'
        $state.Focus | Should -BeNullOrEmpty
        @($state.Actions) | Should -HaveCount 0
    }

    It 'shows the only download' {
        $state = New-AgentState -Collector $collector -Items @(Get-TestItem) -Adapters @($adapter)
        $state.Status | Should -Be 'downloading'
        $state.Focus.Id | Should -Be 'job1'
        $state.Actions | Should -Be @('Pause', 'Cancel')
    }

    It 'picks the download with the most bytes left' {
        $items = @(
            Get-TestItem -Id 'small' -Done 900 -Total 1000
            Get-TestItem -Id 'big' -Done 100 -Total 5000
            Get-TestItem -Id 'unknown' -Done 50 -Total $null
        )
        (New-AgentState -Collector $collector -Items $items -Adapters @($adapter)).Focus.Id | Should -Be 'big'
    }

    It 'puts a <_> download without buttons last, because it can stay like that for weeks' -ForEach 'Paused', 'Waiting' {
        $game = Get-TestAdapter -Name 'Game'
        $game.Supports = @()
        $items = @(
            Get-TestItem -Id 'game' -Source 'Game' -Status $_ -Done 0 -Total 90000
            Get-TestItem -Id 'job1' -Total $null
        )
        (New-AgentState -Collector $collector -Items $items -Adapters @($game, $adapter)).Focus.Id | Should -Be 'job1'
        (New-AgentState -Collector $collector -Items $items[0] -Adapters @($game, $adapter)).Focus.Id | Should -Be 'game'
    }

    It 'keeps a paused download with buttons on the screen next to a smaller one that runs' {
        $items = @(Get-TestItem -Id 'paused' -Status Paused -Total 90000; Get-TestItem -Id 'small')
        (New-AgentState -Collector $collector -Items $items -Adapters @($adapter)).Focus.Id | Should -Be 'paused'
    }

    It 'shows a running download without buttons when it has the most left' {
        $game = Get-TestAdapter -Name 'Game'
        $game.Supports = @()
        $items = @(Get-TestItem -Id 'game' -Source 'Game' -Total 90000; Get-TestItem -Id 'job1')
        $state = New-AgentState -Collector $collector -Items $items -Adapters @($game, $adapter)
        $state.Focus.Id | Should -Be 'game'
        @($state.Actions) | Should -HaveCount 0
    }

    It 'prefers an unfinished download over a finished one' {
        $items = @(Get-TestItem -Id 'done' -Status Done -Done 1000; Get-TestItem -Id 'paused' -Status Paused)
        (New-AgentState -Collector $collector -Items $items -Adapters @($adapter)).Focus.Id | Should -Be 'paused'
    }

    It 'shows a failed download before a finished one' {
        $items = @(Get-TestItem -Id 'done' -Status Done -Done 1000; Get-TestItem -Id 'failed' -Status Failed)
        $state = New-AgentState -Collector $collector -Items $items -Adapters @($adapter)
        $state.Focus.Id | Should -Be 'failed'
        $state.Status | Should -Be 'failed'
        @($state.Actions) | Should -HaveCount 0
    }

    It 'shows the download that finished last when everything is finished' {
        $steam = Get-TestItem -Id 'game' -Source 'Steam' -Status Done -Done 1000
        $busy = Get-TestItem -Id 'update' -Source 'WindowsUpdate' -Total $null
        $ready = Get-TestItem -Id 'update' -Source 'WindowsUpdate' -Status Done -Total $null
        $rounds = @(
            @{ Items = @($steam); Expected = 'game' }
            @{ Items = @($steam, $busy); Expected = 'update' }
            @{ Items = @($steam, $ready); Expected = 'update' }
            @{ Items = @($steam, $ready); Expected = 'update' }
            # The same game downloads once more and finishes last now
            @{ Items = @((Get-TestItem -Id 'game' -Source 'Steam'), $ready); Expected = 'game' }
            @{ Items = @($steam, $ready); Expected = 'game' }
            # Steam can't be read for one round
            @{ Items = @($ready); Expected = 'update' }
            @{ Items = @($steam, $ready); Expected = 'game' }
        )
        foreach ($round in $rounds) {
            (New-AgentState -Collector $collector -Items $round.Items -Adapters @($adapter)).Focus.Id | Should -Be $round.Expected
        }
        $collector.Finished | Should -Be @('Steam|game', 'WindowsUpdate|update')
    }

    It 'does not go back to an older download when that one was gone for a moment' {
        $steam = Get-TestItem -Id 'game' -Source 'Steam' -Status Done -Done 1000
        $ready = Get-TestItem -Id 'update' -Source 'WindowsUpdate' -Status Done -Total $null
        foreach ($items in @($steam), @($steam, $ready), @($ready), @($steam, $ready)) {
            $state = New-AgentState -Collector $collector -Items $items -Adapters @($adapter)
        }
        $state.Focus.Id | Should -Be 'update'
    }

    It 'never forgets a finished download that is still there, also with more than 50' {
        $items = @(foreach ($i in 1..60) { Get-TestItem -Id "job$i" -Status Done -Done 1000 })
        $first = (New-AgentState -Collector $collector -Items $items -Adapters @($adapter)).Focus.Id
        foreach ($i in 1..3) {
            (New-AgentState -Collector $collector -Items $items -Adapters @($adapter)).Focus.Id | Should -Be $first
        }
    }

    It 'does not remember finished downloads forever' {
        foreach ($i in 1..60) {
            $null = New-AgentState -Collector $collector -Items (Get-TestItem -Id "job$i" -Status Done -Done 1000) -Adapters @($adapter)
        }
        # The one that is there, and the last 50 that are gone
        $collector.Finished | Should -HaveCount 51
        $collector.Finished[0] | Should -Be 'Fake|job60'
    }

    It 'offers Resume instead of Pause for a paused download' {
        $state = New-AgentState -Collector $collector -Items @(Get-TestItem -Status Paused) -Adapters @($adapter)
        $state.Actions | Should -Be @('Resume', 'Cancel')
    }

    It 'only offers actions the adapter supports' {
        $adapter.Supports = @('Cancel')
        $state = New-AgentState -Collector $collector -Items @(Get-TestItem) -Adapters @($adapter)
        $state.Actions | Should -Be @('Cancel')
    }

    Context 'time left' {
        BeforeAll {
            # One state per second. Each round is a list of items
            function Get-LastState {
                param([object[]]$Rounds)
                $start = [datetime]'2026-12-25T12:00:00'
                for ($i = 0; $i -lt $Rounds.Count; $i++) {
                    $state = New-AgentState -Collector $collector -Items @($Rounds[$i]) -Adapters @($adapter) -Time $start.AddSeconds($i)
                }
                $state
            }
        }

        It 'uses the speed of the download itself, not that of the PC' {
            $collector.NetMbps = 800
            $state = Get-LastState -Rounds @(
                (Get-TestItem -Done 0 -Total 4000000), (Get-TestItem -Done 1000000 -Total 4000000)
            )
            $state.TimeLeft | Should -Be ([timespan]::FromSeconds(3))
        }

        It 'does not change when something else on the PC downloads too' {
            $rounds = foreach ($i in 0..5) {
                , @((Get-TestItem -Id 'big' -Done ($i * 100) -Total 5000), (Get-TestItem -Id 'other' -Done ($i * 900) -Total 5000))
            }
            $state = Get-LastState -Rounds $rounds
            $state.Focus.Id | Should -Be 'big'
            $state.TimeLeft | Should -Be ([timespan]::FromSeconds(45))
        }

        It 'also works for a download of 100 GB' {
            $state = Get-LastState -Rounds @(
                (Get-TestItem -Done 0 -Total 100000000000), (Get-TestItem -Done 100000000 -Total 100000000000)
            )
            $state.TimeLeft | Should -Be ([timespan]::FromSeconds(999))
        }

        It 'is unknown in the first round and after a pause, until there are two reads again' {
            $rounds = @(
                (Get-TestItem -Done 100), (Get-TestItem -Done 200)
                (Get-TestItem -Done 200 -Status Paused), (Get-TestItem -Done 200)
            )
            (Get-LastState -Rounds $rounds[0..0]).TimeLeft | Should -BeNullOrEmpty
            $collector.Downloads.Clear()
            (Get-LastState -Rounds $rounds[0..1]).TimeLeft | Should -Be ([timespan]::FromSeconds(8))
            $collector.Downloads.Clear()
            (Get-LastState -Rounds $rounds[0..2]).TimeLeft | Should -BeNullOrEmpty
            $collector.Downloads.Clear()
            (Get-LastState -Rounds $rounds).TimeLeft | Should -BeNullOrEmpty
        }

        It 'uses the time left of the source when it gives one' {
            $item = Get-TestItem
            $item.TimeLeft = [timespan]::FromSeconds(77)
            (Get-LastState -Rounds @($item, $item)).TimeLeft | Should -Be ([timespan]::FromSeconds(77))
        }
    }
}

Describe 'Invoke-AgentRound' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $collector = Get-TestCollector
        Mock Update-Collector { }
    }

    It 'sends exactly one line per round' {
        $display = Get-TestDisplay
        $null = Invoke-AgentRound -Collector $collector -Adapters @(Get-TestAdapter -Items @(Get-TestItem)) -Display $display
        $display.Lines | Should -HaveCount 1
        ($display.Lines[0] | ConvertFrom-Json).id | Should -Be 'job1'
    }

    It 'keeps going when an adapter fails' {
        $broken = Get-TestAdapter -Name 'Broken'
        $broken.GetProgress = { throw 'adapter is broken' }
        $working = Get-TestAdapter -Items @(Get-TestItem)
        $display = Get-TestDisplay
        $state = Invoke-AgentRound -Collector $collector -Adapters @($broken, $working) -Display $display -WarningAction SilentlyContinue
        $state.Focus.Id | Should -Be 'job1'
        $display.Lines | Should -HaveCount 1
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match '\[Adapter Broken\] adapter is broken'
    }

    It 'keeps going when the display fails' {
        $display = Get-TestDisplay
        $display.Send = { throw 'display is gone' }
        { Invoke-AgentRound -Collector $collector -Adapters @(Get-TestAdapter) -Display $display -WarningAction SilentlyContinue } | Should -Not -Throw
    }

    It 'sends a PAUSE to the adapter of the focus download' {
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Id 'job7')
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display (Get-TestDisplay -Commands 'PAUSE job7')
        $adapter.Calls | Should -Be @('Pause job7')
    }

    It 'ignores a command that does not fit the download' {
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Status Paused)
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display (Get-TestDisplay -Commands 'PAUSE job1')
        $adapter.Calls | Should -HaveCount 0
    }

    It 'ignores a command when nothing downloads' {
        $adapter = Get-TestAdapter
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display (Get-TestDisplay -Commands 'CANCEL job1')
        $adapter.Calls | Should -HaveCount 0
    }

    It 'never sends a command to another download than the one on the display' {
        # The window showed job1, but job7 is the focus now
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Id 'job7')
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display (Get-TestDisplay -Commands 'CANCEL job1')
        $adapter.Calls | Should -HaveCount 0
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'Cancel ignored, the download is no longer on the display Id=job1'
    }

    It 'only logs the action in a dry run' {
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Id 'job7')
        $display = Get-TestDisplay -Commands 'PAUSE job7', 'CANCEL job7'
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -DryRun
        $adapter.Calls | Should -HaveCount 0
        ($display.Lines[0] | ConvertFrom-Json).dryRun | Should -BeTrue
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match 'Dry run, would Pause Id=job7'
        $log | Should -Match 'Dry run, would Cancel Id=job7'
    }

    It 'logs the done action outside a dry run' {
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Id 'job7')
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display (Get-TestDisplay -Commands 'PAUSE job7')
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match '\[Adapter Fake\] Pause done Id=job7'
    }
}

Describe 'Invoke-AgentRound when a part of the round fails' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $collector = Get-TestCollector
        $adapter = Get-TestAdapter -Items @(Get-TestItem -Id 'job7')
        $display = Get-TestDisplay -Commands 'CANCEL job7'
        Mock Update-Collector { }
    }

    It 'never runs a press from a failed round later' {
        $script:broken = $true
        Mock New-AgentState { if ($script:broken) { throw 'state is broken' }; [ordered]@{ Focus = Get-TestItem -Id 'job7'; Status = 'downloading'; Actions = @('Pause', 'Cancel') } }
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -WarningAction SilentlyContinue
        $script:broken = $false
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display
        $adapter.Calls | Should -HaveCount 0
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match '\[Error\] \[Agent\] state is broken'
        $log | Should -Match 'Cancel ignored'
    }

    It 'shows this PC without buttons when its state fails, still as a dry run' {
        Mock New-AgentState { throw 'state is broken' }
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -DryRun -WarningAction SilentlyContinue
        $line = $display.Lines[0] | ConvertFrom-Json
        $line.status | Should -Be 'offline'
        @($line.actions) | Should -HaveCount 0
        $line.dryRun | Should -BeTrue
    }

    It 'sends nothing but still reads the buttons when the line fails' {
        Mock ConvertTo-ProgressRecordLine { throw 'line is broken' }
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -WarningAction SilentlyContinue
        $display.Lines | Should -HaveCount 0
        # The state is fresh and the download is still the one on the screen
        $adapter.Calls | Should -Be @('Cancel job7')
    }
}

Describe 'Invoke-AgentRound with other PCs' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $collector = Get-TestCollector
        Mock Update-Collector { }
        $mine = Get-TestAdapter -Items @(Get-TestItem -Id 'job1')
        $theirs = Get-TestAdapter
        $state = New-AgentState -Collector $collector -Items @(Get-TestItem -Id 'job2') -Adapters @($theirs)
        $round = @{
            Collector = $collector
            Adapters  = @($mine)
            Computer  = @{ Name = 'Central-PC'; Group = 'Main' }
            Targets   = @(
                @{ Name = 'PC-A'; Group = 'VMs'; State = $state; Adapters = @($theirs) }
                @{ Name = 'PC-B'; Group = 'VMs'; State = $null; Adapters = @() }
            )
            Selection = @{ Name = 'Central-PC' }
        }
    }

    It 'sends all PCs, with the central one first and in the details' {
        $display = Get-TestDisplay
        $null = Invoke-AgentRound @round -Display $display
        $line = $display.Lines[0] | ConvertFrom-Json
        $line.pcs.name | Should -Be @('Central-PC', 'PC-A', 'PC-B')
        $line.pc | Should -Be 'Central-PC'
        $line.id | Should -Be 'job1'
    }

    It 'shows another PC from the next round after SHOW, and its buttons act on that PC' {
        $display = Get-TestDisplay -Commands 'SHOW PC-A', 'PAUSE job2'
        $null = Invoke-AgentRound @round -Display $display
        $null = Invoke-AgentRound @round -Display $display
        ($display.Lines[1] | ConvertFrom-Json).pc | Should -Be 'PC-A'
        ($display.Lines[1] | ConvertFrom-Json).id | Should -Be 'job2'
        $theirs.Calls | Should -Be @('Pause job2')
        $mine.Calls | Should -HaveCount 0
    }

    It 'does not pass a press on when the download is on another PC than the one on the screen' {
        $null = Invoke-AgentRound @round -Display (Get-TestDisplay -Commands 'CANCEL job2')
        $theirs.Calls | Should -HaveCount 0
        $mine.Calls | Should -HaveCount 0
    }

    It 'ignores and logs SHOW with an unknown name' {
        $null = Invoke-AgentRound @round -Display (Get-TestDisplay -Commands 'SHOW PC-X') -WarningAction SilentlyContinue
        $round.Selection.Name | Should -Be 'Central-PC'
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match "Show ignored, there is no PC named 'PC-X'"
    }

    It 'can show a PC that never answered, its buttons do nothing' {
        $display = Get-TestDisplay -Commands 'SHOW PC-B', 'PAUSE job1'
        $null = Invoke-AgentRound @round -Display $display
        $null = Invoke-AgentRound @round -Display $display
        ($display.Lines[1] | ConvertFrom-Json).status | Should -Be 'offline'
        $mine.Calls | Should -HaveCount 0
    }
}

Describe 'The rules in the agent' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:calls = [System.Collections.Generic.List[string]]::new()
        Mock Get-UserActivity { @{ Game = $null; Call = $null } }
        Mock Get-RuleDefinition {
            @{
                Name = 'KeepAwake'
                New  = {
                    @{
                        Name      = 'KeepAwake'
                        Condition = { param($State) $State.Status -eq 'downloading' }
                        Action    = { $script:calls.Add('Action') }
                        Revert    = { $script:calls.Add('Revert') }
                    }
                }
            }
        }
        $script:adapter = Get-TestAdapter -Name 'Bits' -Items @(Get-TestItem -Source 'Bits')
        $script:display = Get-TestDisplay
        Mock Read-ProgressRecordConfig { Get-TestConfig }
        Mock New-ComputerPoller { @{ Pool = $null; Targets = @() } }
        Mock Stop-ComputerPoller { $script:calls.Add('Close connections') }
        Mock New-Collector { Get-TestCollector }
        Mock Update-Collector { }
        Mock New-BitsAdapter { $script:adapter }
        Mock New-SteamAdapter { Get-TestAdapter -Name 'Steam' }
        Mock New-WindowsUpdateAdapter { Get-TestAdapter -Name 'WindowsUpdate' }
        Mock Start-VirtualDisplay { $script:display }
        Mock Start-Sleep { }
    }

    It 'sends the groups that are ready to the display' {
        Mock Update-GroupNotice { 'Office ready' }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        ($script:display.Lines[0] | ConvertFrom-Json).ready | Should -Be 'Office ready'
    }

    It 'runs a rule once, and undoes it before the connections are closed' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3
        $script:calls | Should -Be @('Action', 'Revert', 'Close connections')
    }

    It 'hears the Keep on button before the rules, so a press in the last second is not too late' {
        Mock Invoke-RuleRound { $script:calls.Add('Rules') }
        Mock Invoke-DisplayCommand { $script:calls.Add($Command) }
        $script:display = Get-TestDisplay -Commands 'PAUSE job1', 'KEEP Central-PC'
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        $script:calls | Should -Be @('KEEP Central-PC', 'Rules', 'PAUSE job1', 'Close connections')
    }

    It 'only logs the rules in a dry run' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3 -DryRun
        $script:calls | Should -Be @('Close connections')
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        [regex]::Matches($log, 'Dry run, would run Action') | Should -HaveCount 1
        [regex]::Matches($log, 'Dry run, would run Revert') | Should -HaveCount 1
    }

    It 'pauses the download of this PC during a game, and resumes it when the agent stops' {
        Mock Get-RuleDefinition { @{ Name = 'PauseOnGameOrCall'; New = { param($Settings, $Computer, $Target, $Pauses) $null = $Settings; if ($Computer.IsCentral) { New-PauseOnGameOrCallRule -Adapters $Target.Adapters -Pauses $Pauses -Owner 'me' } } } }
        Mock Get-UserActivity { @{ Game = 't6zm'; Call = $null } }
        $item = Get-TestItem -Source 'Bits'
        $item.Owner = 'me'
        $script:adapter = Get-TestAdapter -Name 'Bits' -Items @($item)
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        $script:adapter.Calls | Should -Be @('Pause job1', 'Resume job1')
        Should -Invoke Get-UserActivity -Times 1 -Exactly -ParameterFilter { $Settings.IgnoreSteamAppIds -contains 431960 }
    }

    It 'keeps the same memory of the games and calls in every round' {
        $script:memories = [System.Collections.Generic.List[object]]::new()
        Mock Get-UserActivity { $script:memories.Add($Memory) }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2
        $script:memories | Should -HaveCount 2
        [object]::ReferenceEquals($script:memories[0], $script:memories[1]) | Should -BeTrue
    }

    It 'does not look for games and calls when the rule is off' {
        Mock Read-ProgressRecordConfig { $config = Get-TestConfig; $config.Groups[0].Rules.PauseOnGameOrCall.Enabled = $false; $config }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2
        Should -Invoke Get-UserActivity -Times 0 -Exactly
    }

    It 'does nothing while a source can not be read' {
        Mock New-SteamAdapter { $a = Get-TestAdapter -Name 'Steam'; $a.GetProgress = { throw 'no Steam' }; $a }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2 -WarningAction SilentlyContinue
        $script:calls | Should -Be @('Close connections')
        # The display still shows the download
        ($script:display.Lines[0] | ConvertFrom-Json).id | Should -Be 'job1'
    }

    It 'keeps showing the downloads when <_> fails' -ForEach 'New-RuleEngine', 'Invoke-RuleRound', 'Stop-RuleEngine' {
        Mock $_ { throw 'rules broken' }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2 -WarningAction SilentlyContinue
        $script:display.Lines | Should -HaveCount 2
        $script:calls | Should -Contain 'Close connections'
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match '\[Error\] \[Rules\] rules broken'
    }
}

Describe 'Start-ProgressRecord' {
    BeforeEach {
        # Their own tests are above, and a test must not keep the PC awake
        Mock Get-RuleDefinition { }
        Mock Get-UserActivity { @{ Game = $null; Call = $null } }
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:display = Get-TestDisplay
        Mock Read-ProgressRecordConfig { Get-TestConfig }
        # Never connect to a real PC from a test
        Mock New-ComputerPoller { @{ Pool = $null; Targets = @() } }
        Mock Stop-ComputerPoller { }
        Mock New-Collector { Get-TestCollector }
        Mock Update-Collector { }
        Mock New-BitsAdapter { Get-TestAdapter -Name 'Bits' }
        Mock New-SteamAdapter { Get-TestAdapter -Name 'Steam' }
        Mock New-WindowsUpdateAdapter { Get-TestAdapter -Name 'WindowsUpdate' }
        Mock New-ConsoleDisplay { $script:display }
        Mock Start-VirtualDisplay { $script:display }
        Mock Start-Sleep { }
    }

    It 'runs the given number of rounds and logs start and stop' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3
        $script:display.Lines | Should -HaveCount 3
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match 'Agent started'
        $log | Should -Match 'Agent stopped Rounds=3'
    }

    It 'logs which PCs are in the config' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw |
            Should -Match 'Agent started Computers=Central-PC,PR-VM01 '
    }

    It 'reads the other PCs every round and closes them at the end' {
        Mock Invoke-PollerRound { }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3
        Should -Invoke New-ComputerPoller -Times 1 -Exactly -ParameterFilter { $Computers.Name -contains 'PR-VM01' }
        Should -Invoke Invoke-PollerRound -Times 3 -Exactly
        Should -Invoke Stop-ComputerPoller -Times 1 -Exactly
    }

    It 'keeps following this PC when <_> fails' -ForEach 'New-ComputerPoller', 'Invoke-PollerRound' {
        Mock $_ { throw 'poller broken' }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2 -WarningAction SilentlyContinue
        $script:display.Lines | Should -HaveCount 2
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw |
            Should -Match '\[Error\] \[Poller\] poller broken'
    }

    It 'logs and skips a round that fails, and goes on with the next one' {
        $script:tries = 0
        Mock ConvertTo-ProgressRecordLine { $script:tries++; if ($script:tries -eq 1) { throw 'line is broken' }; 'line' }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3 -WarningAction SilentlyContinue
        $script:display.Lines | Should -HaveCount 2
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match '\[Error\] \[Agent\] line is broken'
    }

    It 'keeps the chosen PC for the next rounds' {
        Mock New-ComputerPoller { @{ Pool = $null; Targets = @(@{ Name = 'PR-VM01'; Group = 'VMs'; State = $null; Adapters = @() }) } }
        Mock Invoke-PollerRound { }
        $script:display = Get-TestDisplay -Commands 'SHOW PR-VM01'
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 3
        @($script:display.Lines | ForEach-Object { ($_ | ConvertFrom-Json).pc }) | Should -Be @('Central-PC', 'PR-VM01', 'PR-VM01')
    }

    It 'only sleeps what is left of the interval' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 2
        Should -Invoke Start-Sleep -Times 1 -Exactly -ParameterFilter { $Milliseconds -gt 0 -and $Milliseconds -le 1000 }
    }

    It 'skips an adapter that breaks the contract' {
        Mock New-BitsAdapter { @{ Name = 'Bad' } }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 -WarningAction SilentlyContinue
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'Adapters=Steam,WindowsUpdate '
    }

    It 'follows BITS, Steam and Windows Update on this PC' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'Adapters=Bits,Steam,WindowsUpdate '
    }

    It 'opens the virtual display by default and the console display on request' {
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        Should -Invoke Start-VirtualDisplay -Times 1 -Exactly
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 -Display Console
        Should -Invoke New-ConsoleDisplay -Times 1 -Exactly
    }

    It 'stops when the display is closed and closes it' {
        $script:closed = $false
        $script:closeCalls = 0
        $script:display.IsClosed = { $script:display.Lines.Count -ge 2 }
        $script:display.Close = { $script:closeCalls++ }
        Start-ProgressRecord -ConfigPath 'settings.json'
        $script:display.Lines | Should -HaveCount 2
        $script:closeCalls | Should -Be 1
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'The display was closed'
    }

    It 'uses Agent.LogFolder for this run only' {
        $before = $script:ProgressRecordLogFolder
        $configFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:configFolder = $configFolder
        Mock Read-ProgressRecordConfig { Get-TestConfig -LogFolder $script:configFolder }
        Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
        Get-ChildItem -Path $configFolder -Filter *.log | Get-Content -Raw | Should -Match 'Agent stopped'
        $script:ProgressRecordLogFolder | Should -Be $before
    }

    It 'closes an adapter that has something open, also when the start fails (<Name>)' -ForEach @(
        @{ Name = 'normal stop'; Fails = $false }
        @{ Name = 'start fails'; Fails = $true }
    ) {
        $script:adapterClosed = 0
        Mock New-WindowsUpdateAdapter { $a = Get-TestAdapter -Name 'WindowsUpdate'; $a.Close = { $script:adapterClosed++ }; $a }
        if ($Fails) {
            Mock Start-VirtualDisplay { throw 'no window' }
            { Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 } | Should -Throw '*no window*'
        }
        else { Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 }
        $script:adapterClosed | Should -Be 1
    }

    It 'closes the CIM session when the start fails after the collector' {
        Mock New-Collector { $c = Get-TestCollector; $c.OwnsSession = $true; $c.Session = 'fake session'; $c }
        Mock Remove-CimSession { }
        Mock Start-VirtualDisplay { throw 'no window' }
        { Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 } | Should -Throw '*no window*'
        Should -Invoke Remove-CimSession -Times 1 -Exactly
    }

    Context 'dry run' {
        BeforeEach {
            $script:adapter = Get-TestAdapter -Name 'Bits' -Items @(Get-TestItem -Id 'job7' -Source 'Bits')
            Mock New-BitsAdapter { $script:adapter }
            $script:display = Get-TestDisplay -Commands 'PAUSE job7'
        }

        It 'acts for real when the config says no dry run' {
            Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
            $script:adapter.Calls | Should -Be @('Pause job7')
        }

        It 'takes DryRun from the config' {
            Mock Read-ProgressRecordConfig { Get-TestConfig -DryRun $true }
            Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1
            $script:adapter.Calls | Should -HaveCount 0
            Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'DryRun=True'
        }

        It 'turns on dry run with -DryRun' {
            Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 -DryRun
            $script:adapter.Calls | Should -HaveCount 0
            ($script:display.Lines[0] | ConvertFrom-Json).dryRun | Should -BeTrue
        }

        It 'turns off the dry run of the config with -DryRun:$false' {
            Mock Read-ProgressRecordConfig { Get-TestConfig -DryRun $true }
            Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 -DryRun:$false
            $script:adapter.Calls | Should -Be @('Pause job7')
        }

        It 'turns on dry run with -WhatIf' {
            Start-ProgressRecord -ConfigPath 'settings.json' -MaxRounds 1 -WhatIf
            $script:adapter.Calls | Should -HaveCount 0
            ($script:display.Lines[0] | ConvertFrom-Json).dryRun | Should -BeTrue
            Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match 'Dry run, would Pause'
        }
    }
}
