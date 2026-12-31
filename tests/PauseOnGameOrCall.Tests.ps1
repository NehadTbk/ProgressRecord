[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Only fake functions for the tests')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    function Get-TestLog {
        [string](Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw)
    }

    # Fake processes, the first one gets id 1
    function Get-TestProcess {
        param([string[]]$Name)
        $id = 0
        foreach ($n in $Name) { $id++; [pscustomobject]@{ Id = $id; ProcessName = $n } }
    }
}

Describe 'Get-RunningGame' {
    BeforeEach {
        $script:appId = 0
        Mock Get-ItemProperty { [pscustomobject]@{ RunningAppID = $script:appId } } -ParameterFilter { $Path -eq 'HKCU:\Software\Valve\Steam' }
        Mock Get-ItemProperty { [pscustomobject]@{ Name = 'Rogue Trader' } } -ParameterFilter { $Path -like '*\Apps\2186680' }
        Mock Get-ItemProperty { } -ParameterFilter { $Path -like '*\Apps\99' }
    }

    It 'finds a Steam game and gives its name' {
        $script:appId = 2186680
        Get-RunningGame -Processes (Get-TestProcess 'steam') -IgnoreSteamAppIds 431960 | Should -Be 'Rogue Trader'
    }

    It 'gives the app ID when Steam has no name for it' {
        $script:appId = 99
        Get-RunningGame -Processes (Get-TestProcess 'steam') | Should -Be 'Steam game 99'
    }

    It 'finds nothing when Steam runs <What>' -ForEach @(
        @{ What = 'without a game'; AppId = 0 }
        @{ What = 'an app that is ignored'; AppId = 431960 }
    ) {
        $script:appId = $AppId
        # Numbers from the config are Int64
        Get-RunningGame -Processes (Get-TestProcess 'steam') -IgnoreSteamAppIds ([long]431960), ([long]250820) | Should -BeNullOrEmpty
    }

    It 'does not believe the registry while Steam is closed' {
        $script:appId = 2186680
        Get-RunningGame -Processes (Get-TestProcess 'explorer') | Should -BeNullOrEmpty
    }

    It 'finds a game of the list by its process, also with .exe behind the name' {
        Get-RunningGame -Processes (Get-TestProcess 'explorer', 'League of Legends') -GameProcesses 't6zm', 'League of Legends' | Should -Be 'League of Legends'
        Get-RunningGame -Processes (Get-TestProcess 't6zm') -GameProcesses 't6zm.exe' | Should -Be 't6zm'
    }

    It 'does not see a launcher or a part of a name as the game' {
        Get-RunningGame -Processes (Get-TestProcess 'LeagueClient', 't6zm2') -GameProcesses 't6zm', 'League*' | Should -BeNullOrEmpty
    }

    It 'also works without a list' {
        Get-RunningGame -Processes (Get-TestProcess 'explorer') -GameProcesses $null -IgnoreSteamAppIds $null | Should -BeNullOrEmpty
    }
}

Describe 'Get-MicrophoneProgram' {
    BeforeEach {
        $processes = Get-TestProcess 'Discord', 'obs64', 'svchost', 'explorer'
    }

    It 'gives every program that uses a microphone once' {
        Mock Get-MicrophoneProcessId { [uint32]1; [uint32]1; [uint32]2 }
        Get-MicrophoneProgram -Processes $processes | Should -Be @('Discord', 'obs64')
    }

    It 'leaves out <What>' -ForEach @(
        @{ What = 'a program of the list'; Id = 2 }
        @{ What = 'Windows itself, that listens to a device'; Id = 3 }
        @{ What = 'a program that just closed'; Id = 50 }
    ) {
        $script:id = $Id
        Mock Get-MicrophoneProcessId { [uint32]$script:id }
        Get-MicrophoneProgram -Processes $processes -IgnoreProcesses 'obs64.exe' | Should -BeNullOrEmpty
    }

    It 'does not count id 0, that is no program' {
        Mock Get-MicrophoneProcessId { [uint32]0 }
        $idle = [pscustomobject]@{ Id = 0; ProcessName = 'Idle' }
        Get-MicrophoneProgram -Processes @($idle; $processes) | Should -BeNullOrEmpty
    }

    It 'gives nothing when no microphone is used' {
        Mock Get-MicrophoneProcessId { }
        Get-MicrophoneProgram -Processes $processes -IgnoreProcesses $null | Should -BeNullOrEmpty
    }

    It 'fails when a microphone can not be read, unless another one has a call' {
        Mock Get-MicrophoneProcessId { [uint32]$script:id; Write-Error 'no answer' }
        $script:id = 1
        Get-MicrophoneProgram -Processes $processes | Should -Be 'Discord'
        # Windows itself is no call
        $script:id = 3
        { Get-MicrophoneProgram -Processes $processes } | Should -Throw 'no answer'
    }
}

Describe 'Microphone.cs' {
    It 'compiles' {
        Add-Type -Path "$moduleFolder\Private\Activity\Microphone.cs"
        [ProgressRecord.Microphone].GetMethod('GetActiveProcessIds') | Should -Not -BeNullOrEmpty
    }
}

Describe 'Get-UserActivity' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $settings = @{ GameProcesses = @('t6zm'); IgnoreSteamAppIds = @(431960); IgnoreMicProcesses = @('obs64') }
        $memory = @{}
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        Mock Get-Process { }
        Mock Get-RunningGame { 't6zm' }
        Mock Get-MicrophoneProgram { 'Discord'; 'Teams' }
    }

    It 'gives the game and the programs of the call, with the settings of the rule' {
        $activity = Get-UserActivity -Settings $settings -Memory $memory -Now $start
        $activity.Game | Should -Be 't6zm'
        $activity.Call | Should -Be 'Discord, Teams'
        Should -Invoke Get-RunningGame -ParameterFilter { $GameProcesses -eq 't6zm' -and $IgnoreSteamAppIds -eq 431960 }
        Should -Invoke Get-MicrophoneProgram -ParameterFilter { $IgnoreProcesses -eq 'obs64' }
    }

    It 'gives $null for both when there is nothing' {
        Mock Get-RunningGame { }
        Mock Get-MicrophoneProgram { }
        $activity = Get-UserActivity -Settings $settings -Memory $memory -Now $start
        $activity.Game | Should -Be $null
        $activity.Call | Should -Be $null
    }

    It 'keeps the last answer for a minute when a check fails, and logs that once' {
        $null = Get-UserActivity -Settings $settings -Memory $memory -Now $start
        Mock Get-MicrophoneProgram { throw 'no audio service' }
        foreach ($second in 1..60) {
            $activity = Get-UserActivity -Settings $settings -Memory $memory -Now $start.AddSeconds($second) -WarningAction SilentlyContinue
            $activity.Call | Should -Be 'Discord, Teams'
        }
        $activity = Get-UserActivity -Settings $settings -Memory $memory -Now $start.AddSeconds(61)
        $activity.Call | Should -Be $null
        # The other check still works
        $activity.Game | Should -Be 't6zm'
        [regex]::Matches((Get-TestLog), 'Could not check for a call: no audio service') | Should -HaveCount 1
    }

    It 'is unknown when the first check fails, until one works' {
        Mock Get-MicrophoneProgram { throw 'no audio service' }
        (Get-UserActivity -Settings $settings -Memory $memory -Now $start -WarningAction SilentlyContinue).Unknown | Should -BeTrue
        (Get-UserActivity -Settings $settings -Memory $memory -Now $start.AddSeconds(1)).Unknown | Should -BeTrue
        Mock Get-MicrophoneProgram { }
        (Get-UserActivity -Settings $settings -Memory $memory -Now $start.AddSeconds(2)).Unknown | Should -BeFalse
        Mock Get-MicrophoneProgram { throw 'no audio service' }
        (Get-UserActivity -Settings $settings -Memory $memory -Now $start.AddSeconds(3) -WarningAction SilentlyContinue).Unknown | Should -BeFalse
    }

    It 'logs the same failure again after it worked in between' {
        foreach ($broken in $true, $false, $true) {
            $script:broken = $broken
            Mock Get-RunningGame { if ($script:broken) { throw 'no registry' } }
            $null = Get-UserActivity -Settings $settings -Memory $memory -Now $start -WarningAction SilentlyContinue
        }
        [regex]::Matches((Get-TestLog), 'Could not check for a game: no registry') | Should -HaveCount 2
    }
}

Describe 'New-PauseOnGameOrCallRule' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        $script:jobs = [ordered]@{}
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:broken = @()
        $script:focus = 'a'
        # A fake BITS: a pause or resume changes the job
        $bits = @{
            Name     = 'Bits'
            Supports = @('Pause', 'Resume', 'Cancel')
            Pause    = {
                param($Id)
                $script:calls.Add("Pause $Id")
                if ($Id -in $script:broken) { throw 'access denied' }
                $script:jobs[$Id].Status = 'Paused'
            }
            Resume   = {
                param($Id)
                $script:calls.Add("Resume $Id")
                if ($Id -in $script:broken) { throw 'access denied' }
                $script:jobs[$Id].Status = 'Downloading'
            }
        }
        $steam = @{ Name = 'Steam'; Supports = @() }
        $rules = @{ PauseOnGameOrCall = @{ Enabled = $true; GameProcesses = @(); IgnoreSteamAppIds = @() } }
        $script:owner = [Security.Principal.WindowsIdentity]::GetCurrent().Name

        function Add-TestJob {
            param([string]$Id, [string]$Status = 'Downloading', [string]$Source = 'Bits', [string]$Owner = $script:owner)
            $script:jobs[$Id] = [pscustomobject]@{ Id = $Id; Name = "file-$Id"; Source = $Source; Status = $Status; Owner = $Owner }
        }

        # One round of the real engine, this many seconds after the start
        function Step-Round {
            param([double]$Second, [string]$Game, [string]$Call, [string[]]$Unread = @(), [switch]$DryRun)
            $state = @{
                Status   = 'idle'
                Items    = @($script:jobs.Values | Where-Object { $_.Source -notin $Unread })
                Unread   = $Unread
                Activity = @{ Game = $Game; Call = $Call }
                Focus    = $script:jobs[$script:focus]
            }
            $script:state = $state
            Invoke-RuleRound -Engine $engine -Computers @(@{ Name = 'Central-PC'; State = $state }) -DryRun:$DryRun -Now $start.AddSeconds($Second) -WarningAction SilentlyContinue
        }

        $engine = New-RuleEngine -Computers @(@{ Name = 'Central-PC'; IsCentral = $true; Rules = $rules }) -Targets @(@{ Name = 'Central-PC'; Adapters = @($bits, $steam) })
    }

    It 'follows the contract' {
        $engine.Computers[0].Rules.Rule.Name | Should -Be 'PauseOnGameOrCall'
    }

    It 'pauses during a <What> and resumes 30 seconds after it' -ForEach @(
        @{ What = 'game'; Busy = @{ Game = 't6zm' }; Reason = 't6zm runs' }
        @{ What = 'call'; Busy = @{ Call = 'Discord' }; Reason = 'Discord uses the microphone' }
        @{ What = 'game with a call'; Busy = @{ Game = 't6zm'; Call = 'Discord' }; Reason = 't6zm runs and Discord uses the microphone' }
    ) {
        Add-TestJob 'a'
        Step-Round 0
        $script:calls | Should -HaveCount 0
        foreach ($second in 1..5) { Step-Round $second @Busy }
        $script:calls | Should -Be @('Pause a')
        foreach ($second in 6..34) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        Step-Round 35
        Step-Round 36
        $script:calls | Should -Be @('Pause a', 'Resume a')
        Get-TestLog | Should -Match "\[Rule PauseOnGameOrCall\] Paused file-a, $Reason"
        Get-TestLog | Should -Match '\[Rule PauseOnGameOrCall\] Resumed file-a'
    }

    It 'shows what it paused the download for during a <What>, until it runs again' -ForEach @(
        @{ What = 'game'; Busy = @{ Game = 't6zm' }; Text = 'Paused for t6zm' }
        @{ What = 'call'; Busy = @{ Call = 'Discord' }; Text = 'Paused for a call in Discord' }
        @{ What = 'game with a call'; Busy = @{ Game = 't6zm'; Call = 'Discord' }; Text = 'Paused for t6zm and a call in Discord' }
    ) {
        Add-TestJob 'a'
        Step-Round 1 @Busy
        $script:state.Notices | Should -HaveCount 0
        Step-Round 2 @Busy
        $script:state.Notices | Should -Be @($Text)
        Step-Round 20
        $script:state.Notices | Should -Be @($Text)
        foreach ($second in 32..34) { Step-Round $second }
        $script:jobs['a'].Status | Should -Be 'Downloading'
        $script:state.Notices | Should -HaveCount 0
    }

    It 'shows no reason for a download that it did not pause' {
        Add-TestJob 'a'
        Add-TestJob 'mine' -Status 'Paused'
        Add-TestJob 'game' -Source 'Steam'
        foreach ($script:focus in 'mine', 'game') {
            foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
            $script:state.Notices | Should -HaveCount 0
        }
    }

    It 'stays paused when the next match starts within 30 seconds' {
        Add-TestJob 'a'
        Step-Round 1 -Game 't6zm'
        foreach ($second in 2..25) { Step-Round $second }
        foreach ($second in 26..30) { Step-Round $second -Game 't6zm' }
        foreach ($second in 31..58) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        foreach ($second in 59..61) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a')
    }

    It 'also pauses a download that starts during the game, but not one that starts after it' {
        Step-Round 1 -Game 't6zm'
        Add-TestJob 'a'
        Step-Round 2 -Game 't6zm'
        Add-TestJob 'b' 'Waiting'
        Step-Round 4 -Game 't6zm'
        $script:calls | Should -Be @('Pause a', 'Pause b')
        Step-Round 6
        Add-TestJob 'c'
        Step-Round 8
        $script:calls | Should -HaveCount 2
        foreach ($second in 9..40) { Step-Round $second }
        $script:calls | Sort-Object | Should -Be @('Pause a', 'Pause b', 'Resume a', 'Resume b')
    }

    It 'does nothing and logs nothing during a game without downloads' {
        $before = Get-TestLog
        foreach ($second in 1..5) { Step-Round $second -Game 't6zm' }
        foreach ($second in 6..40) { Step-Round $second }
        Get-TestLog | Should -Be $before
    }

    It 'leaves <What> alone' -ForEach @(
        @{ What = 'a download that the user paused'; Job = @{ Status = 'Paused' } }
        @{ What = 'a failed download'; Job = @{ Status = 'Failed' } }
        @{ What = 'a finished download'; Job = @{ Status = 'Done' } }
        @{ What = 'a download of another user'; Job = @{ Owner = 'NT AUTHORITY\SYSTEM' } }
        @{ What = 'a download with an unknown owner'; Job = @{ Owner = '' } }
        @{ What = 'a Steam download'; Job = @{ Source = 'Steam' } }
    ) {
        Add-TestJob 'a' @Job
        Add-TestJob 'mine'
        foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
        foreach ($second in 4..40) { Step-Round $second }
        $script:calls | Should -Be @('Pause mine', 'Resume mine')
    }

    It 'does not pause again what the user resumed, until the next game' {
        Add-TestJob 'a'
        foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
        $script:jobs['a'].Status = 'Downloading'
        foreach ($second in 4..8) { Step-Round $second -Game 't6zm' }
        $script:calls | Should -Be @('Pause a')
        # Paused by the user now, so it also stays paused after the game
        $script:jobs['a'].Status = 'Paused'
        foreach ($second in 9..45) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        $script:jobs['a'].Status = 'Downloading'
        Step-Round 46
        Step-Round 47 -Call 'Discord'
        $script:calls | Should -Be @('Pause a', 'Pause a')
    }

    It 'forgets a download that is <What> during the game' -ForEach @(
        @{ What = 'cancelled'; Change = { $script:jobs.Remove('a') } }
        @{ What = 'failed'; Change = { $script:jobs['a'].Status = 'Failed' } }
    ) {
        Add-TestJob 'a'
        foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
        & $Change
        foreach ($second in 4..45) { Step-Round $second }
        $script:calls | Should -Be @('Pause a')
        Get-TestLog | Should -Not -Match '\[Error\]'
    }

    It 'still resumes a download when BITS could not be read for a moment' {
        Add-TestJob 'a'
        foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
        foreach ($second in 4..6) { Step-Round $second -Game 't6zm' -Unread 'Bits' }
        foreach ($second in 7..40) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a')
    }

    It 'also works while another source can not be read' {
        Add-TestJob 'a'
        Step-Round 1 -Game 't6zm' -Unread 'Steam'
        $script:calls | Should -Be @('Pause a')
    }

    It 'pauses the others when one fails, and leaves that one alone until the game is over' {
        Add-TestJob 'a'
        Add-TestJob 'b'
        $script:broken = @('a')
        foreach ($second in 1..125) { Step-Round $second -Game 't6zm' }
        $script:calls | Should -Be @('Pause a', 'Pause b')
        [regex]::Matches((Get-TestLog), 'Pause of file-a failed: access denied') | Should -HaveCount 1
        # It was never paused, so only the other one is resumed
        foreach ($second in 126..160) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Pause b', 'Resume b')
        # The next game tries it again
        Step-Round 161 -Game 't6zm'
        $script:calls[3, 4] | Sort-Object | Should -Be @('Pause a', 'Pause b')
    }

    It 'tries a resume that failed again after a minute' {
        Add-TestJob 'a'
        Step-Round 1 -Game 't6zm'
        $script:broken = @('a')
        foreach ($second in 2..32) { Step-Round $second }
        $script:broken = @()
        foreach ($second in 33..95) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a', 'Resume a')
        $script:jobs['a'].Status | Should -Be 'Downloading'
    }

    It 'resumes right away when the agent stops' {
        Add-TestJob 'a'
        foreach ($second in 1..3) { Step-Round $second -Game 't6zm' }
        Stop-RuleEngine -Engine $engine
        $script:calls | Should -Be @('Pause a', 'Resume a')
    }

    It 'only logs once in a dry run' {
        Add-TestJob 'a'
        foreach ($second in 1..5) { Step-Round $second -Game 't6zm' -DryRun }
        foreach ($second in 6..45) { Step-Round $second -DryRun }
        $script:calls | Should -HaveCount 0
        [regex]::Matches((Get-TestLog), 'Dry run, would run Action') | Should -HaveCount 1
        [regex]::Matches((Get-TestLog), 'Dry run, would run Revert') | Should -HaveCount 1
    }

    It 'does not wait for hours when the clock is set back' {
        Add-TestJob 'a'
        Step-Round 7200 -Game 't6zm'
        foreach ($second in 0..31) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a')
    }

    It 'tries a resume that failed again in time when the clock is set back' {
        Add-TestJob 'a'
        Step-Round 7200 -Game 't6zm'
        $script:broken = @('a')
        foreach ($second in 7201..7232) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a')
        $script:broken = @()
        foreach ($second in 0..61) { Step-Round $second }
        $script:calls | Should -Be @('Pause a', 'Resume a', 'Resume a')
    }

    It 'is ignored on another PC, and logs that once' {
        $engine = New-RuleEngine -Targets @(@{ Name = 'PC-A'; Adapters = @($bits) }) -WarningAction SilentlyContinue -Computers @(
            @{ Name = 'PC-A'; IsCentral = $false; Rules = $rules }
        )
        $engine.Computers[0].Rules | Should -HaveCount 0
        [regex]::Matches((Get-TestLog), '\[Rule PauseOnGameOrCall on PC-A\] Ignored, this rule only works on the central PC') | Should -HaveCount 1
    }
}
