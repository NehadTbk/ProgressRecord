[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Only fake functions for the tests')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingComputerNameHardcoded', '',
    Justification = 'PC-A does not exist, it is only a name for the tests')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    function Get-TestLog {
        [string](Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw)
    }

    # How often this text is in the log
    function Get-LogCount([string]$Text) { [regex]::Matches((Get-TestLog), [regex]::Escape($Text)).Count }
}

Describe 'Free space of the drives' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        $collector = @{ Session = 'cim'; FreeSpace = @{}; Pauses = @{ Paused = @{}; LeftAlone = @{} } }
        $items = @(
            [pscustomobject]@{ Status = 'Downloading'; Drive = 'C:' }
            [pscustomobject]@{ Status = 'Paused'; Drive = 'C:' }
            [pscustomobject]@{ Status = 'Waiting'; Drive = 'E:' }
            [pscustomobject]@{ Status = 'Done'; Drive = 'D:' }
            [pscustomobject]@{ Status = 'Downloading'; Drive = $null }
        )
    }

    It 'asks only for the drives of unfinished downloads' {
        Get-DriveToCheck -Collector $collector -Items $items -Now $start | Should -Be @('C:', 'E:')
        Get-DriveToCheck -Collector $collector -Items @() -Now $start | Should -BeNullOrEmpty
    }

    It 'asks for the drive of a paused download only when a rule paused it' {
        $items = @([pscustomobject]@{ Id = 'a'; Source = 'Steam'; Status = 'Paused'; Drive = 'D:' }, [pscustomobject]@{ Id = 'b'; Source = 'Bits'; Status = 'Paused'; Drive = 'C:' })
        Get-DriveToCheck -Collector $collector -Items $items -Now $start | Should -BeNullOrEmpty
        $collector.Pauses.Paused['Bits|b'] = @{ Id = 'b' }
        Get-DriveToCheck -Collector $collector -Items $items -Now $start | Should -Be 'C:'
    }

    It 'asks again after 30 seconds, or when the clock was set back' {
        $collector.FreeSpace['C:'] = @{ Bytes = 1; Time = $start }
        Get-DriveToCheck -Collector $collector -Items $items[0] -Now $start.AddSeconds(29) | Should -BeNullOrEmpty
        Get-DriveToCheck -Collector $collector -Items $items[0] -Now $start.AddSeconds(30) | Should -Be 'C:'
        Get-DriveToCheck -Collector $collector -Items $items[0] -Now $start.AddSeconds(-5) | Should -Be 'C:'
    }

    It 'reads one drive at a time, and gives $null for one that is not there' {
        Mock Get-CimInstance { if ($Filter -eq "DeviceID='C:'") { [pscustomobject]@{ FreeSpace = [uint64]5GB } } } -RemoveParameterType CimSession
        $free = Get-DriveFreeSpace -CimSession 'cim' -Drives 'C:', 'E:'
        $free['C:'] | Should -Be 5GB
        $free.Contains('E:') | Should -BeTrue
        $free['E:'] | Should -Be $null
        Should -Invoke Get-CimInstance -Times 2 -Exactly
    }

    It 'keeps what it read, and logs a drive that fails once' {
        Mock Get-DriveFreeSpace { if ($Drives -eq 'E:') { throw 'not ready' }; @{ 'C:' = 7GB } }
        foreach ($second in 0, 10, 30, 60) {
            Update-FreeSpace -Collector $collector -Items $items -Now $start.AddSeconds($second) -WarningAction SilentlyContinue
        }
        $collector.FreeSpace['C:'].Bytes | Should -Be 7GB
        $collector.FreeSpace['E:'].Bytes | Should -Be $null
        Should -Invoke Get-DriveFreeSpace -Times 3 -Exactly -ParameterFilter { $Drives -eq 'E:' }
        Get-LogCount 'Could not read E: not ready' | Should -Be 1
    }
}

Describe 'New-LowDiskSpaceRule' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        $script:owner = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $script:jobs = [ordered]@{}
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:refused = @()
        $script:free = @{ 'C:' = 50; 'E:' = 50 }
        $script:queue = [System.Collections.Generic.Queue[object]]::new()

        # A fake BITS: a pause or resume changes the job
        function Invoke-TestAction([string]$Action, [string]$Id) {
            $script:calls.Add("$Action $Id")
            if ($Id -in $script:refused) { throw 'Access is denied' }
            $script:jobs[$Id].Status = if ($Action -eq 'Pause') { 'Paused' } else { 'Downloading' }
        }
        $bits = @{
            Name     = 'Bits'
            Supports = @('Pause', 'Resume', 'Cancel')
            Pause    = { param($Id) Invoke-TestAction 'Pause' $Id }
            Resume   = { param($Id) Invoke-TestAction 'Resume' $Id }
        }

        function Add-TestJob {
            param([string]$Id, [string]$Status = 'Downloading', [string[]]$Drive = 'C:', [string]$Source = 'Bits', [string]$Owner = $script:owner)
            $script:jobs[$Id] = [pscustomobject]@{ Id = $Id; Name = "file-$Id"; Source = $Source; Status = $Status; Owner = $Owner; Drive = $Drive }
        }

        # One round of the real engine, this many seconds after the start. Gives the state back
        function Step-Round {
            param([double]$Second, [string]$Game, [string[]]$Unread = @(), [switch]$DryRun, [string]$Status = 'idle')
            $state = @{
                Status    = $Status
                Items     = @($script:jobs.Values | Where-Object { $_.Source -notin $Unread })
                Unread    = $Unread
                Activity  = @{ Game = $Game; Call = $null }
                FreeSpace = @{}
            }
            foreach ($drive in $script:free.Keys) {
                $state.FreeSpace[$drive] = @{ Bytes = $(if ($null -ne $script:free[$drive]) { [long]($script:free[$drive] * 1GB) }) }
            }
            Invoke-RuleRound -Engine $engine -Computers @(@{ Name = $engine.Computers[0].Name; State = $state }) -DryRun:$DryRun -Now $start.AddSeconds($Second) -WarningAction SilentlyContinue
            $script:state = $state
        }

        $rules = @{
            LowDiskSpace      = @{ Enabled = $true; MinFreeGB = 10 }
            PauseOnGameOrCall = @{ Enabled = $true; GameProcesses = @(); IgnoreSteamAppIds = @() }
        }
        $engine = New-RuleEngine -Computers @(@{ Name = 'Central-PC'; IsCentral = $true; Rules = $rules }) -Targets @(@{ Name = 'Central-PC'; Adapters = @($bits, @{ Name = 'Steam'; Supports = @() }) })
    }

    It 'follows the contract' {
        $engine.Computers[0].Rules.Rule.Name | Should -Be @('LowDiskSpace', 'PauseOnGameOrCall')
    }

    It 'does nothing with enough space' {
        Add-TestJob 'a'
        $before = Get-TestLog
        foreach ($second in 1..3) { Step-Round $second }
        $script:calls | Should -HaveCount 0
        $script:state.Notices | Should -HaveCount 0
        Get-TestLog | Should -Be $before
    }

    It 'pauses and warns below the limit, and resumes at 2 GB more than that' {
        Add-TestJob 'a'
        Step-Round 0
        $script:free['C:'] = 4.23
        foreach ($second in 1..5) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        $script:state.Notices | Should -Be 'Low disk space on C: 4.2 GB free'
        foreach ($gb in 9.9, 10, 11.9) {
            $script:free['C:'] = $gb
            $second++
            Step-Round $second
        }
        $script:calls | Should -Be @('Pause a')
        $script:state.Notices | Should -Be 'Low disk space on C: 11.9 GB free'
        $script:free['C:'] = 12
        foreach ($second in 10..14) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a')
        $script:state.Notices | Should -HaveCount 0
        Get-LogCount '[Warning] [Rule LowDiskSpace] Low disk space on C: 4.2 GB free, the limit is 10.0 GB' | Should -Be 1
        Get-LogCount '[Rule LowDiskSpace] Paused file-a, low disk space on C: 4.2 GB free' | Should -Be 1
        Get-LogCount '[Rule LowDiskSpace] Resumed file-a' | Should -Be 1
        Get-LogCount 'Enough disk space on C: again, 12.0 GB free' | Should -Be 1
    }

    It 'only pauses the downloads to the drive that is low' {
        Add-TestJob 'a' -Drive 'C:'
        Add-TestJob 'b' -Drive 'E:'
        $script:free['E:'] = 1
        foreach ($second in 1..3) { Step-Round $second }
        $script:calls | Should -Be @('Pause b')
        $script:free['C:'] = 2
        foreach ($second in 4..6) { Step-Round $second }
        $script:state.Notices | Should -Be 'Low disk space on C: 2.0 GB free, E: 1.0 GB free'
        # One drive has space again, the other one stays
        $script:free['E:'] = 60
        foreach ($second in 7..10) { Step-Round $second }
        $script:calls | Should -Be @('Pause b', 'Pause a', 'Resume b')
    }

    It 'pauses a download to two drives when one of them is low' {
        Add-TestJob 'a' -Drive 'C:', 'E:'
        Add-TestJob 'b' -Drive 'C:'
        $script:free['E:'] = 1
        foreach ($second in 1..3) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        $script:state.Notices | Should -Be 'Low disk space on E: 1.0 GB free'
    }

    It 'only warns for <What>' -ForEach @(
        @{ What = 'Steam'; Job = @{ Source = 'Steam' } }
        @{ What = 'a download of another user on this PC'; Job = @{ Owner = 'NT AUTHORITY\SYSTEM' } }
    ) {
        Add-TestJob 'a' @Job
        $script:free['C:'] = 3
        foreach ($second in 1..3) { Step-Round $second }
        $script:calls | Should -HaveCount 0
        $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        Get-TestLog | Should -Not -Match 'Action done'
    }

    It 'does not warn for <What>' -ForEach @(
        @{ What = 'a download that the user paused'; Job = @{ Status = 'Paused' } }
        @{ What = 'a finished download'; Job = @{ Status = 'Done' } }
        @{ What = 'a download without a drive'; Job = @{ Drive = '' } }
    ) {
        Add-TestJob 'a' @Job
        $script:free['C:'] = 3
        Step-Round 1
        $script:calls | Should -HaveCount 0
        $script:state.Notices | Should -HaveCount 0
    }

    It 'stops the warning when the download is cancelled' {
        Add-TestJob 'a'
        $script:free['C:'] = 3
        foreach ($second in 1..3) { Step-Round $second }
        $script:jobs.Remove('a')
        Step-Round 4
        $script:state.Notices | Should -HaveCount 0
        $script:calls | Should -Be @('Pause a')
        # A new download between the limit and the margin just runs
        Add-TestJob 'b'
        $script:free['C:'] = 11
        foreach ($second in 5..7) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
    }

    It 'leaves a download alone that the user resumed, until there was enough space' {
        Add-TestJob 'a'
        $script:free['C:'] = 3
        foreach ($second in 1..3) { Step-Round $second }
        $script:jobs['a'].Status = 'Downloading'
        foreach ($second in 4..90) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        $script:free['C:'] = 20
        Step-Round 91
        $script:free['C:'] = 3
        foreach ($second in 92..94) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Pause a')
    }

    It 'only warns when the pause is refused, and logs that once' {
        Add-TestJob 'a'
        $script:refused = @('a')
        $script:free['C:'] = 3
        foreach ($second in 1..90) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        Get-LogCount '[Error] [Rule LowDiskSpace] Pause of file-a failed: Access is denied' | Should -Be 1
        $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
    }

    It 'keeps the last answer while <What>' -ForEach @(
        @{ What = 'the space can not be read'; Break = { $script:free['C:'] = $null }; Unread = @() }
        @{ What = 'BITS can not be read'; Break = { }; Unread = @('Bits') }
    ) {
        Add-TestJob 'a'
        $script:free['C:'] = 3
        foreach ($second in 1..3) { Step-Round $second }
        & $Break
        foreach ($second in 4..10) { Step-Round $second -Unread $Unread }
        $script:calls | Should -Be @('Pause a')
        $script:free['C:'] = 3
        foreach ($second in 11..13) { Step-Round $second }
        $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        $script:calls | Should -Be @('Pause a')
        Get-LogCount 'Low disk space on C: 3.0 GB free, the limit' | Should -Be 1
    }

    It 'warns in a dry run, and changes nothing' {
        Add-TestJob 'a'
        $script:free['C:'] = 3
        foreach ($second in 1..5) { Step-Round $second -DryRun }
        $script:calls | Should -HaveCount 0
        $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        Get-LogCount 'Dry run, would run Action' | Should -Be 1
    }

    Context 'together with a game' {
        BeforeEach {
            Add-TestJob 'a'
        }

        It 'resumes only when <What>' -ForEach @(
            @{ What = 'the game is over too'; SpaceAt = 10; GameUntil = 40; ResumeAt = 71 }
            @{ What = 'there is space too'; SpaceAt = 90; GameUntil = 40; ResumeAt = 90 }
        ) {
            $script:free['C:'] = 3
            $resumed = 0
            foreach ($second in 1..100) {
                if ($second -eq $SpaceAt) { $script:free['C:'] = 30 }
                Step-Round $second -Game $(if ($second -ge 5 -and $second -le $GameUntil) { 't6zm' })
                if (-not $resumed -and $script:calls.Contains('Resume a')) { $resumed = $second }
            }
            $script:calls | Should -Be @('Pause a', 'Resume a')
            $resumed | Should -BeGreaterOrEqual ($ResumeAt - 1)
            $resumed | Should -BeLessOrEqual ($ResumeAt + 1)
        }

        It 'also works when the game was first' {
            foreach ($second in 1..100) {
                if ($second -eq 10) { $script:free['C:'] = 3 }
                Step-Round $second -Game $(if ($second -le 40) { 't6zm' })
            }
            $script:calls | Should -Be @('Pause a')
            $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        }

        It 'does what the user wants for both reasons' {
            $script:free['C:'] = 3
            foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
            $script:jobs['a'].Status = 'Downloading'
            foreach ($second in 4..80) { Step-Round $second -Game $(if ($second -le 40) { 't6zm' }) }
            $script:calls | Should -Be @('Pause a')
        }

        It 'resumes once when the agent stops' {
            $script:free['C:'] = 3
            foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
            Stop-RuleEngine -Engine $engine
            $script:calls | Should -Be @('Pause a', 'Resume a')
        }
    }

    Context 'another PC' {
        BeforeEach {
            $rules.PauseOnGameOrCall.Enabled = $false
            $remote = New-BitsAdapter -Latest @{ Data = $null; Time = $null } -ActionQueue $script:queue -ComputerName 'PC-A'
            $engine = New-RuleEngine -Computers @(@{ Name = 'PC-A'; IsCentral = $false; Rules = $rules }) -Targets @(@{ Name = 'PC-A'; Adapters = @($remote); ActionQueue = $script:queue })
            Add-TestJob 'a' -Owner 'PC-A\someone'
            $script:free['C:'] = 3
        }

        It 'sends one pause, and a resume that also goes out when the agent stops' {
            # The answer takes a few seconds
            foreach ($second in 1..5) { Step-Round $second }
            $script:queue | Should -HaveCount 1
            $action = $script:queue.Dequeue()
            $action.Action | Should -Be 'Pause'
            $action.Id | Should -Be 'a'
            $action.Source | Should -Be 'Rule LowDiskSpace on PC-A'
            $action.OnStop | Should -BeFalse
            $script:jobs['a'].Status = 'Paused'
            foreach ($second in 6..80) { Step-Round $second }
            $script:queue | Should -HaveCount 0
            $script:free['C:'] = 30
            foreach ($second in 81..85) { Step-Round $second }
            $script:queue | Should -HaveCount 1
            $action = $script:queue.Dequeue()
            $action.Action | Should -Be 'Resume'
            $action.OnStop | Should -BeTrue
            Get-LogCount '[Rule LowDiskSpace on PC-A] Pausing file-a, low disk space on C: 3.0 GB free' | Should -Be 1
            Get-LogCount '[Rule LowDiskSpace on PC-A] Resuming file-a' | Should -Be 1
            # Running again because of the rule, so that is not a choice of the user
            $script:jobs['a'].Status = 'Downloading'
            Step-Round 86
            $script:free['C:'] = 3
            Step-Round 87
            Step-Round 88
            $script:queue.Action | Should -Be 'Pause'
        }

        It 'sends it again after a minute when nothing happened' {
            foreach ($second in 1..125) { Step-Round $second }
            $script:queue.Action | Should -Be @('Pause', 'Pause', 'Pause')
            $script:queue.Clear()
            $script:jobs['a'].Status = 'Paused'
            Step-Round 126
            $script:free['C:'] = 30
            foreach ($second in 127..190) { Step-Round $second }
            $script:queue.Action | Should -Be @('Resume', 'Resume')
        }

        It 'only warns after that PC refused it' {
            Step-Round 1
            $action = $script:queue.Dequeue()
            # What Invoke-PollerRound does with an error
            $action.Failed['Pause'] = 'Access is denied'
            foreach ($second in 2..130) { Step-Round $second }
            $script:queue | Should -HaveCount 0
            $script:state.Notices | Should -Be 'Low disk space on C: 3.0 GB free'
        }

        It 'does nothing while that PC does not answer, and goes on after it' {
            Step-Round 1
            $script:queue.Clear()
            $script:jobs['a'].Status = 'Paused'
            Step-Round 2
            foreach ($second in 3..10) { Step-Round $second -Status 'lost' }
            $script:state.Notices | Should -HaveCount 0
            $script:free['C:'] = 30
            foreach ($second in 11..13) { Step-Round $second }
            $script:queue.Action | Should -Be 'Resume'
        }
    }
}

Describe 'The free space in the agent' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        Mock Update-Collector { }
        $item = New-ProgressItem -Id 'a' -Source 'Bits' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false -Drive 'C:'
        $adapter = @{ Name = 'Bits'; Supports = @(); GetProgress = { $item }.GetNewClosure() }
        $collector = New-Collector -NoSession
        $display = @{ Name = 'Test'; Send = { }; Receive = { } }
        $computer = @{ Name = 'Central-PC'; Group = 'Main'; IsCentral = $true; Rules = @{ LowDiskSpace = @{ Enabled = $true; MinFreeGB = 10 } } }
        Mock Get-DriveFreeSpace { @{ 'C:' = 4GB } }
    }

    It 'reads it for this PC and gives the notice' {
        $engine = New-RuleEngine -Computers @($computer) -Targets @(@{ Name = 'Central-PC'; Adapters = @($adapter) })
        $state = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -Computer $computer -RuleEngine $engine -WarningAction SilentlyContinue
        $state.FreeSpace['C:'].Bytes | Should -Be 4GB
        $state.Notices | Should -Be 'Low disk space on C: 4.0 GB free'
    }

    It 'keeps reading while the rule holds the download, and resumes it' {
        $item.Drive = 'C:'
        $item.Owner = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $adapter.Supports = @('Pause', 'Resume')
        $adapter.Pause = { $item.Status = 'Paused' }.GetNewClosure()
        $adapter.Resume = { $item.Status = 'Downloading' }.GetNewClosure()
        $engine = New-RuleEngine -Computers @($computer) -Targets @(@{ Name = 'Central-PC'; Adapters = @($adapter); Collector = $collector })
        $round = @{ Collector = $collector; Adapters = @($adapter); Display = $display; Computer = $computer; RuleEngine = $engine; WarningAction = 'SilentlyContinue' }
        $null = Invoke-AgentRound @round
        $item.Status | Should -Be 'Paused'
        Mock Get-DriveFreeSpace { @{ 'C:' = 40GB } }
        $collector.FreeSpace['C:'].Time = [datetime]::UtcNow.AddSeconds(-31)
        # The rounds of this test are not a second apart
        $engine.Computers[0].Rules[0].RepeatAt = [datetime]::MinValue
        $null = Invoke-AgentRound @round
        $item.Status | Should -Be 'Downloading'
    }

    It 'does not read it when the rule is off' {
        $computer.Rules.LowDiskSpace.Enabled = $false
        $engine = New-RuleEngine -Computers @($computer)
        $null = Invoke-AgentRound -Collector $collector -Adapters @($adapter) -Display $display -Computer $computer -RuleEngine $engine
        Should -Invoke Get-DriveFreeSpace -Times 0 -Exactly
    }
}
