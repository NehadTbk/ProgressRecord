[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    function Get-TestJobInfo {
        param([string]$Id = 'job1', [string]$State = 'Transferring')
        [pscustomobject]@{
            JobId = $Id; DisplayName = 'PR-test'; FileName = 'a.dat'; State = $State
            BytesTransferred = 100; BytesTotal = 1000; Owner = 'tester'
        }
    }

    # What Read-ComputerSample returns
    function Get-TestSample {
        param([object[]]$Jobs = @(Get-TestJobInfo))
        @{ NetBytes = 1000.0; DiskBytes = 1000.0; Sources = @{ Bits = @{ Data = $Jobs; Time = Get-Date } }; SourcesAnswered = $true; Errors = @(); Answered = $true; Broken = $false }
    }

    function Complete-TestJob {
        param([object]$Target, [object]$Answer, [string]$Failure)
        $Target.Job.Answer = $Answer
        $Target.Job.Failure = $Failure
        $Target.Job.Handle.IsCompleted = $true
    }

    function Get-TestLog {
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw
    }

    # A button press on the screen of this PC
    function Send-TestCommand {
        param([object]$Target, [string]$Command = 'PAUSE job1', [switch]$DryRun, [object]$RuleEngine)
        Invoke-DisplayCommand -Command $Command -Computers $poller.Targets -Selection @{ Name = $Target.Name } -Source 'Display Test' -DryRun:$DryRun -RuleEngine $RuleEngine
    }
}

Describe 'Actions on other PCs' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        Mock New-PollerPool { [pscustomobject]@{} | Add-Member ScriptMethod BeginClose { } -PassThru | Add-Member ScriptMethod Dispose { } -PassThru }
        Mock Get-ProgressRecordCredential { 'fake credential' }
        Mock Test-TrustedHost { $true }
        Mock Write-Warning { }
        # Never BITS on the PC that runs the tests
        Mock Get-BitsTransfer { throw 'BITS on this PC' }
        # Nothing runs in the background: the test decides when the work is ready
        Mock Start-PollerJob {
            $shell = [pscustomobject]@{ Stopped = 0 } | Add-Member ScriptMethod BeginStop { $this.Stopped++ } -PassThru
            @{ Command = $Command; Parameters = $Parameters; Shell = $shell; Handle = @{ IsCompleted = $Command -eq 'Close-ComputerSession' }; Answer = $null; Failure = '' }
        }
        Mock Receive-PollerJob { if ($Job.Failure) { throw $Job.Failure }; $Job.Answer }

        # Two PCs, online, each with its own download and nothing running
        $poller = New-ComputerPoller -Computers @('PC-A', 'PC-B' | ForEach-Object { @{ Name = $_; IsCentral = $false; IntervalSeconds = 3 } })
        $a, $b = $poller.Targets
        foreach ($t in $a, $b) { Complete-TestJob -Target $t -Answer @{ CimSession = "cim $($t.Name)"; PSSession = "pss $($t.Name)" } }
        Invoke-PollerRound -Poller $poller
        Complete-TestJob -Target $a -Answer (Get-TestSample)
        Complete-TestJob -Target $b -Answer (Get-TestSample -Jobs @(Get-TestJobInfo -Id 'job2'))
        Invoke-PollerRound -Poller $poller
    }

    It 'sends <Action> to the right PC only' -ForEach @(
        @{ Action = 'Pause'; State = 'Transferring' }
        @{ Action = 'Resume'; State = 'Suspended' }
        @{ Action = 'Cancel'; State = 'Transferring' }
    ) {
        Update-PollerTarget -Target $b -Sample (Get-TestSample -Jobs @(Get-TestJobInfo -Id 'job2' -State $State))
        Send-TestCommand -Target $b -Command "$($Action.ToUpperInvariant()) job2"
        Get-TestLog | Should -Match "\[Adapter Bits on PC-B\] $Action sent Id=job2"
        Invoke-PollerRound -Poller $poller
        $b.Job.Command | Should -Be 'Invoke-ComputerAction'
        $b.Job.Parameters.PSSession | Should -Be 'pss PC-B'
        $b.Job.Parameters.Id | Should -Be 'job2'
        $b.Job.Parameters.Action | Should -Be $Action
        $a.Job.Command | Should -Not -Be 'Invoke-ComputerAction'
    }

    It 'tells the rule that <What>' -ForEach @(
        @{ What = 'it worked'; Answer = @{ Done = $true; Error = ''; Broken = $false }; Worked = 'Done' }
        @{ What = 'it may have worked when the connection broke'; Answer = @{ Done = $false; Error = 'x'; Broken = $true }; Worked = 'Maybe' }
        @{ What = 'it was refused'; Answer = @{ Done = $false; Error = 'x'; Broken = $false }; Worked = 'Failed' }
    ) {
        $heard = @{}
        $a.ActionQueue.Enqueue(@{ Action = 'Shutdown'; Id = ''; Source = 'Rule'; Time = Get-Date; Started = $false; WaitSeconds = 10; OnEnd = { param($Worked) $heard.Worked = $Worked }.GetNewClosure() })
        Invoke-PollerRound -Poller $poller
        $a.Job.Parameters.Action | Should -Be 'Shutdown'
        Complete-TestJob -Target $a -Answer $Answer
        Invoke-PollerRound -Poller $poller
        $heard.Worked | Should -Be $Worked
    }

    It 'tells the rule that a shutdown could not be sent in time' {
        $heard = @{}
        $a.ActionQueue.Enqueue(@{ Action = 'Shutdown'; Id = ''; Source = 'Rule'; Time = (Get-Date).AddSeconds(-11); Started = $false; WaitSeconds = 10; OnEnd = { param($Worked) $heard.Worked = $Worked }.GetNewClosure() })
        Invoke-PollerRound -Poller $poller
        $heard.Worked | Should -Be 'Failed'
        $a.ActionQueue | Should -HaveCount 0
    }

    It 'does not send an action of a rule when the last read shows that it must not happen' {
        $heard = @{}
        $a.NextRead = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue.Enqueue(@{
                Action = 'Shutdown'; Id = ''; Source = 'Rule'; Time = Get-Date; Started = $false; WaitSeconds = 10
                OnEnd = { param($Worked) $heard.Worked = $Worked }.GetNewClosure(); Blocker = { if ($a.Items.Id -eq 'new') { 'a new download started' } }
            })
        Complete-TestJob -Target $a -Answer (Get-TestSample -Jobs @(Get-TestJobInfo -Id 'new'))
        Invoke-PollerRound -Poller $poller
        $a.Job.Command | Should -Not -Be 'Invoke-ComputerAction'
        $a.ActionQueue | Should -HaveCount 0
        $heard.Worked | Should -Be 'Failed'
        Get-TestLog | Should -Match 'Shutdown dropped, a new download started'
    }

    It 'sends how long a message must stay on the screen' {
        $a.ActionQueue.Enqueue(@{ Action = 'Message'; Message = 'hi'; Seconds = 600; Id = ''; Source = 'Rule'; Time = Get-Date; Started = $false })
        Invoke-PollerRound -Poller $poller
        $a.Job.Parameters.Seconds | Should -Be 600
    }

    It 'tells the rules about a cancel only when the PC did it (<Error>)' -ForEach @(
        @{ Error = ''; Known = $true }
        @{ Error = 'Access is denied'; Known = $false }
    ) {
        $done = @{ Cancelled = @{} }
        $engine = @{ Computers = @(@{ Name = 'PC-A'; Done = $done; Rules = @() }) }
        Send-TestCommand -Target $a -Command 'CANCEL job1' -RuleEngine $engine
        Invoke-PollerRound -Poller $poller
        $done.Cancelled.Count | Should -Be 0
        Complete-TestJob -Target $a -Answer @{ Done = -not $Error; Error = $Error; Broken = $false }
        Invoke-PollerRound -Poller $poller
        $done.Cancelled.ContainsKey('Bits|job1') | Should -Be $Known
    }

    It 'asks who is signed in only when the rule needs it and nothing downloads' {
        foreach ($t in $a, $b) { $t.NextRead = [datetime]::MinValue }
        $a.WatchUsers = $true
        Invoke-PollerRound -Poller $poller
        $a.Job.Parameters.AskSignedIn | Should -BeFalse
        Complete-TestJob -Target $a -Answer (Get-TestSample -Jobs @())
        $a.NextRead = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.Job.Parameters.AskSignedIn | Should -BeTrue
        $b.Job.Parameters.AskSignedIn | Should -BeFalse
    }

    It 'waits for a read that runs and goes before the next one' {
        $a.NextRead = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $read = $a.Job
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        $a.Job | Should -Be $read
        Complete-TestJob -Target $a -Answer (Get-TestSample)
        $a.NextRead = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.Job.Command | Should -Be 'Invoke-ComputerAction'
    }

    It 'logs that it is done and reads the PC again in the same round' {
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        Get-TestLog | Should -Not -Match 'Pause done'
        Complete-TestJob -Target $a -Answer @{ Done = $true; Error = ''; Broken = $false }
        Invoke-PollerRound -Poller $poller
        Get-TestLog | Should -Match '\[Info\] \[Adapter Bits on PC-A\] Pause done Id=job1'
        $a.Job.Command | Should -Be 'Read-ComputerSample'
        $a.ActionQueue | Should -HaveCount 0
        # Until that read is ready, the same button does nothing
        Send-TestCommand -Target $a
        $a.ActionQueue | Should -HaveCount 0
    }

    It 'logs why it failed and does not try again' {
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        Complete-TestJob -Target $a -Answer @{ Done = $false; Error = 'No BITS job with id job1'; Broken = $false }
        Invoke-PollerRound -Poller $poller
        Get-TestLog | Should -Match '\[Error\] \[Adapter Bits on PC-A\] Pause failed: No BITS job with id job1'
        $a.Job.Command | Should -Be 'Read-ComputerSample'
        $a.Status | Should -Be 'online'
    }

    It 'connects again when the connection broke during an action' {
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        Complete-TestJob -Target $a -Answer @{ Done = $false; Error = 'session closed'; Broken = $true }
        $a.NextConnect = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.Job.Command | Should -Be 'Open-ComputerSession'
        # It may have worked just before that
        Get-TestLog | Should -Match 'Pause got no answer, it may have worked'
        Get-TestLog | Should -Not -Match 'Pause failed'
    }

    It 'ignores a second press of the same button, not of another one' {
        Send-TestCommand -Target $a
        Send-TestCommand -Target $a
        Send-TestCommand -Target $a -Command 'CANCEL job1'
        $a.ActionQueue.Action | Should -Be @('Pause', 'Cancel')
        Invoke-PollerRound -Poller $poller
        # Also while the first one runs
        Send-TestCommand -Target $a
        $a.ActionQueue.Action | Should -Be @('Pause', 'Cancel')
        Get-TestLog | Should -Match 'Pause ignored, it was already sent'
    }

    It 'sends nothing in a dry run' {
        Send-TestCommand -Target $a -DryRun
        $a.ActionQueue | Should -HaveCount 0
        Get-TestLog | Should -Match '\[Adapter Bits on PC-A\] Dry run, would Pause'
    }

    It 'ignores the id of a download on another PC' {
        Send-TestCommand -Target $a -Command 'PAUSE job2'
        $a.ActionQueue | Should -HaveCount 0
        $b.ActionQueue | Should -HaveCount 0
        Get-TestLog | Should -Match 'Pause ignored, the download is no longer on the display'
    }

    It 'refuses a button press for a PC that does not answer' {
        Update-ComputerStatus -Target $a -Answered $false -Reason 'x'
        Send-TestCommand -Target $a
        $a.ActionQueue | Should -HaveCount 0
        Get-TestLog | Should -Match "Pause ignored, the PC of this download doesn't answer"
    }

    It 'ignores a button press for a PC that never answered' {
        $a.State = $null
        { Send-TestCommand -Target $a } | Should -Not -Throw
        $a.ActionQueue | Should -HaveCount 0
    }

    It 'stops an action after 10 seconds, drops the others and never sends them later' {
        Send-TestCommand -Target $a
        Send-TestCommand -Target $a -Command 'CANCEL job1'
        # Also right after connecting, when a read would get 30 seconds
        $a.FirstRead = $true
        Invoke-PollerRound -Poller $poller
        $action = $a.Job
        $a.JobStarted = (Get-Date).AddSeconds(-11)
        $a.NextConnect = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.Status | Should -Be 'lost'
        $action.Shell.Stopped | Should -Be 1
        $a.Abandoned | Should -Be $action
        $a.ActionQueue | Should -HaveCount 0
        $log = Get-TestLog
        $log | Should -Match 'Pause got no answer, it may have worked'
        $log | Should -Match "Cancel dropped, the PC doesn't answer"
        $log | Should -Not -Match 'Could not connect'

        # The PC comes back
        Complete-TestJob -Target $a -Answer @{ CimSession = 'cim 2'; PSSession = 'pss 2' }
        Invoke-PollerRound -Poller $poller
        Complete-TestJob -Target $a -Answer (Get-TestSample)
        $a.NextRead = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        $a.Status | Should -Be 'online'
        Should -Invoke Start-PollerJob -Times 1 -Exactly -Scope It -ParameterFilter { $Command -eq 'Invoke-ComputerAction' }
    }

    It 'logs nothing twice when a stopped action still answers' {
        $a.Abandoned = @{ Command = 'Read-ComputerSample'; Handle = @{ IsCompleted = $false } }
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        $a.JobStarted = (Get-Date).AddSeconds(-11)
        Invoke-PollerRound -Poller $poller
        Complete-TestJob -Target $a -Failure 'The pipeline has been stopped.'
        $a.NextConnect = [datetime]::MinValue
        Invoke-PollerRound -Poller $poller
        Get-TestLog | Should -Not -Match 'pipeline has been stopped'
        $a.Job.Command | Should -Be 'Open-ComputerSession'
    }

    It 'waits with an action until a broken connection is open again' {
        $a.Broken = $true
        $a.NextConnect = [datetime]::MinValue
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        $a.Job.Command | Should -Be 'Open-ComputerSession'
        Complete-TestJob -Target $a -Answer @{ CimSession = 'cim 2'; PSSession = 'pss 2' }
        Invoke-PollerRound -Poller $poller
        $a.Job.Command | Should -Be 'Invoke-ComputerAction'
        $a.Job.Parameters.PSSession | Should -Be 'pss 2'
    }

    It 'drops a press that could not be sent within 10 seconds' {
        # Online, but one of its connections is gone and it is too soon to connect again
        $a.Broken = $true
        $a.NextConnect = (Get-Date).AddSeconds(20)
        Send-TestCommand -Target $a
        $a.ActionQueue.Peek().Time = (Get-Date).AddSeconds(-9)
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue | Should -HaveCount 1
        $a.ActionQueue.Peek().Time = (Get-Date).AddSeconds(-11)
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue | Should -HaveCount 0
        $a.Status | Should -Be 'online'
        Get-TestLog | Should -Match '\[Warning\] \[Adapter Bits on PC-A\] Pause dropped, it could not be sent within 10 seconds'
    }

    It 'lets a running action finish when the agent stops, and logs what happened to each one' {
        Send-TestCommand -Target $a
        Send-TestCommand -Target $a -Command 'CANCEL job1'
        Invoke-PollerRound -Poller $poller
        $action = $a.Job
        Complete-TestJob -Target $a -Answer @{ Done = $true; Error = ''; Broken = $false }
        Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100
        $action.Shell.Stopped | Should -Be 0
        Get-TestLog | Should -Match 'Pause done'
        Get-TestLog | Should -Match 'Cancel dropped, the agent stops'
    }

    It 'sends the action of a rule, without an id and quiet when asked (<Quiet>)' -ForEach @{ Quiet = $true }, @{ Quiet = $false } {
        $a.ActionQueue.Enqueue(@{ Action = 'KeepAwake'; Id = ''; Source = 'Rule KeepAwake on PC-A'; Time = Get-Date; Started = $false; Quiet = $Quiet })
        Invoke-PollerRound -Poller $poller
        $a.Job.Parameters.Action | Should -Be 'KeepAwake'
        Complete-TestJob -Target $a -Answer @{ Done = $true; Error = ''; Broken = $false }
        Invoke-PollerRound -Poller $poller
        [bool]([string](Get-TestLog) -match '\[Rule KeepAwake on PC-A\] KeepAwake done\r?\n') | Should -Be (-not $Quiet)
        # The buttons of the download still work
        $a.State.Actions | Should -Contain 'Pause'
    }

    It 'gives the action of a rule more time to be sent' {
        $a.Broken = $true
        $a.NextConnect = (Get-Date).AddMinutes(5)
        $a.ActionQueue.Enqueue(@{ Action = 'LetSleep'; Id = ''; Source = 'Rule KeepAwake on PC-A'; Time = (Get-Date).AddSeconds(-55); Started = $false; WaitSeconds = 60 })
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue | Should -HaveCount 1
        $a.ActionQueue.Peek().Time = (Get-Date).AddSeconds(-61)
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue | Should -HaveCount 0
        Get-TestLog | Should -Match 'LetSleep dropped, it could not be sent within 60 seconds'
    }

    It 'drops an old press that waits behind the action of a rule, and keeps the order of the rest' {
        $a.Broken = $true
        $a.NextConnect = (Get-Date).AddMinutes(5)
        $queue = $a.ActionQueue
        foreach ($name in 'KeepAwake', 'Cancel', 'Pause', 'LetSleep') {
            $isRule = $name -in 'KeepAwake', 'LetSleep'
            $queue.Enqueue(@{ Action = $name; Id = $(if (-not $isRule) { 'job1' }); Source = 'Test'; Started = $false
                    Time = (Get-Date).AddSeconds($(if ($name -eq 'Pause') { -2 } else { -20 })); WaitSeconds = $(if ($isRule) { 60 }) })
        }
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue.Action | Should -Be @('KeepAwake', 'Pause', 'LetSleep')
        [object]::ReferenceEquals($a.ActionQueue, $queue) | Should -BeTrue
        Get-TestLog | Should -Match 'Cancel dropped, it could not be sent within 10 seconds'
    }

    It 'logs the same error of a rule once, and says when it works again' {
        $failed = @{}
        foreach ($answer in 'busy', 'busy', '', '') {
            $a.ActionQueue.Enqueue(@{ Action = 'KeepAwake'; Id = ''; Source = 'Rule KeepAwake on PC-A'; Time = Get-Date; Started = $false; Failed = $failed; Quiet = $true })
            # The read that follows an action
            if ($a.Job) { Complete-TestJob -Target $a -Answer (Get-TestSample) }
            Invoke-PollerRound -Poller $poller
            $a.Job.Command | Should -Be 'Invoke-ComputerAction'
            Complete-TestJob -Target $a -Answer @{ Done = -not $answer; Error = $answer; Broken = $false }
            Invoke-PollerRound -Poller $poller
        }
        [regex]::Matches((Get-TestLog), 'KeepAwake failed: busy') | Should -HaveCount 1
        [regex]::Matches((Get-TestLog), 'KeepAwake done') | Should -HaveCount 1
    }

    Context 'the last action of a rule when the agent stops' {
        BeforeEach {
            foreach ($t in $a, $b) { $t.ActionQueue.Enqueue(@{ Action = 'LetSleep'; Id = ''; Source = "Rule KeepAwake on $($t.Name)"; Time = Get-Date; Started = $false; OnStop = $true }) }
            $script:order = [System.Collections.Generic.List[string]]::new()
            $script:hangs = ''
            Mock Start-PollerJob {
                $script:order.Add("$Command $($Parameters.PSSession)")
                @{ Command = $Command; Handle = @{ IsCompleted = $Command -eq 'Close-ComputerSession' -or $Parameters.PSSession -ne $script:hangs }; Answer = @{ Done = $true }; Failure = '' }
            }
        }

        It 'sends it before the connections are closed, and drops the button presses' {
            Send-TestCommand -Target $a
            Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100
            $script:order | Should -Be @('Invoke-ComputerAction pss PC-A', 'Invoke-ComputerAction pss PC-B', 'Close-ComputerSession pss PC-A', 'Close-ComputerSession pss PC-B')
            Get-TestLog | Should -Match '\[Info\] \[Rule KeepAwake on PC-A\] LetSleep done'
            Get-TestLog | Should -Match 'Pause dropped, the agent stops'
        }

        It 'still closes the connections when it can not be started' {
            Mock Start-PollerJob { throw 'no runspace' } -ParameterFilter { $Command -eq 'Invoke-ComputerAction' }
            Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100
            $script:order | Should -Be @('Close-ComputerSession pss PC-A', 'Close-ComputerSession pss PC-B')
            Get-TestLog | Should -Match 'LetSleep failed: no runspace'
        }

        It 'does not wait longer for a PC that hangs, and does not close that connection' {
            $script:hangs = 'pss PC-A'
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100 -ActionMilliseconds 200
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
            $script:order | Should -Not -Contain 'Close-ComputerSession pss PC-A'
            $script:order | Should -Contain 'Close-ComputerSession pss PC-B'
            Get-TestLog | Should -Match '\[Warning\] \[Rule KeepAwake on PC-A\] LetSleep got no answer before the agent stopped'
        }
    }

    It 'lets a pause that still runs finish before the resume that waits' {
        $a.ActionQueue.Enqueue(@{ Action = 'Pause'; Id = 'job1'; Source = 'Rule'; Time = Get-Date; Started = $false })
        Invoke-PollerRound -Poller $poller
        $a.ActionQueue.Enqueue(@{ Action = 'Resume'; Id = 'job1'; Source = 'Rule'; Time = Get-Date; Started = $false; OnStop = $true })
        # Ready after the short wait for the reads
        $ready = [System.Diagnostics.Stopwatch]::StartNew()
        $a.Job.Handle = [pscustomobject]@{} | Add-Member ScriptProperty IsCompleted { $ready.ElapsedMilliseconds -gt 500 }.GetNewClosure() -PassThru
        $a.Job.Answer = @{ Done = $true }
        $script:sent = [System.Collections.Generic.List[string]]::new()
        Mock Start-PollerJob {
            $script:sent.Add("$Command $($Parameters.Action)")
            @{ Command = $Command; Handle = @{ IsCompleted = $true }; Answer = @{ Done = $true }; Failure = '' }
        }
        Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100
        $script:sent[0] | Should -Be 'Invoke-ComputerAction Resume'
        Get-TestLog | Should -Match 'Resume done'
    }

    It 'does not stop an action that still runs when the agent stops' {
        Send-TestCommand -Target $a
        Invoke-PollerRound -Poller $poller
        $action = $a.Job
        Stop-ComputerPoller -Poller $poller -WaitMilliseconds 100
        $action.Shell.Stopped | Should -Be 0
        Get-TestLog | Should -Match 'Pause got no answer before the agent stopped'
    }
}

Describe 'Invoke-ComputerAction' {
    It 'runs the action on the other PC with only its id' {
        Mock Invoke-Command { $true } -RemoveParameterType Session
        $answer = Invoke-ComputerAction -PSSession 'pss' -Id 'job1' -Action Pause
        $answer.Done | Should -BeTrue
        $answer.Broken | Should -BeFalse
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter { $Session -eq 'pss' -and "$ArgumentList" -eq 'job1 Pause' }
    }

    It 'sends code that acts on the job with that id, also of another user' {
        Mock Invoke-Command { & $ScriptBlock @ArgumentList } -RemoveParameterType Session
        Mock Get-BitsTransfer { [pscustomobject]@{ JobId = 'job0' }; [pscustomobject]@{ JobId = 'job1' } }
        Mock Remove-BitsTransfer { } -RemoveParameterType BitsJob
        (Invoke-ComputerAction -PSSession 'pss' -Id 'job1' -Action Cancel).Done | Should -BeTrue
        Should -Invoke Get-BitsTransfer -Times 1 -Exactly -ParameterFilter { $AllUsers }
        Should -Invoke Remove-BitsTransfer -Times 1 -Exactly -ParameterFilter { $BitsJob.JobId -eq 'job1' }
    }

    It '<Action> runs the task function there with <Expected>' -ForEach @(
        @{ Action = 'KeepAwake'; Expected = 'Start' }
        @{ Action = 'LetSleep'; Expected = 'Stop' }
    ) {
        Mock Invoke-Command { } -RemoveParameterType Session
        (Invoke-ComputerAction -PSSession 'pss' -Action $Action).Done | Should -BeTrue
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter { "$ArgumentList" -eq $Expected -and "$ScriptBlock" -match 'ProgressRecord KeepAwake' }
    }

    It 'with <Now> signed in, ForceShutdown after a message to tom and eva becomes <Expected>' -ForEach @(
        @{ Now = 'eva, tom'; Expected = 'ForceShutdown' }
        @{ Now = 'tom'; Expected = 'ForceShutdown' }
        @{ Now = ''; Expected = 'ForceShutdown' }
        @{ Now = 'ann, tom'; Expected = 'Shutdown' }
    ) {
        # The code that goes to the other PC has the text of these two in it, never the real ones here
        $names = $Now
        function Get-SignedInUser { $names -split ', ' | Where-Object { $_ } }
        function Invoke-PcShutdown { param([string]$Action) $script:asked = $Action }
        Mock Invoke-Command { & $ScriptBlock @ArgumentList } -RemoveParameterType Session
        $script:asked = ''
        (Invoke-ComputerAction -PSSession 'pss' -Action ForceShutdown -Users 'tom', 'eva').Error | Should -Be ''
        $script:asked | Should -Be $Expected
    }

    It 'does not put a PC to sleep where <Now> is signed in after a message to <Users>' -ForEach @(
        @{ Now = 'ann'; Users = @(); Expected = 'ann is signed in now' }
        @{ Now = 'ann, tom'; Users = @('tom'); Expected = 'ann is signed in now' }
        @{ Now = 'tom'; Users = @('tom'); Expected = '' }
        @{ Now = ''; Users = @(); Expected = '' }
    ) {
        $names = $Now
        function Get-SignedInUser { $names -split ', ' | Where-Object { $_ } }
        function Invoke-PcShutdown { param([string]$Action) $script:asked = $Action }
        Mock Invoke-Command { & $ScriptBlock @ArgumentList } -RemoveParameterType Session
        $script:asked = ''
        (Invoke-ComputerAction -PSSession ([pscustomobject]@{ State = 'Opened' }) -Action Sleep -Users $Users).Error | Should -Be $Expected
        $script:asked | Should -Be $(if ($Expected) { '' } else { 'Sleep' })
    }

    It 'keeps the message on the screen for the given time' {
        function Send-PcMessage { param([string]$Text, [int]$Seconds) $script:shown = "$Text $Seconds" }
        Mock Invoke-Command { & $ScriptBlock @ArgumentList } -RemoveParameterType Session
        (Invoke-ComputerAction -PSSession 'pss' -Action Message -Message 'hi there' -Seconds 600).Error | Should -Be ''
        $script:shown | Should -Be 'hi there 600'
    }

    It 'returns the error, and is broken only when the session is <State>' -ForEach @(
        @{ State = 'Opened'; Broken = $false }
        @{ State = 'Broken'; Broken = $true }
    ) {
        Mock Invoke-Command { throw 'No BITS job with id job1' } -RemoveParameterType Session
        $answer = Invoke-ComputerAction -PSSession ([pscustomobject]@{ State = $State }) -Id 'job1' -Action Resume
        $answer.Done | Should -BeFalse
        $answer.Error | Should -Be 'No BITS job with id job1'
        $answer.Broken | Should -Be $Broken
    }
}

Describe 'Who is signed in on a PC' {
    BeforeEach {
        # Never a real message on the PC that runs the tests
        $script:desktops = @([pscustomobject]@{ ProcessId = 10; SessionId = 1 }, [pscustomobject]@{ ProcessId = 20; SessionId = 2 })
        $script:owners = @{ 10 = @{ Domain = 'PC-A'; User = 'alex' }; 20 = @{ Domain = 'WORK'; User = 'alex' } }
        Mock Get-CimInstance { $script:desktops }
        Mock Get-CimInstance { $script:still } -ParameterFilter { $Filter -match 'ProcessId=20' }
        Mock Invoke-CimMethod { [pscustomobject]$script:owners[$InputObject.ProcessId] } -RemoveParameterType InputObject
    }

    It 'tells two users with the same name apart' {
        Get-SignedInUser | Should -Be @('PC-A\alex', 'WORK\alex')
    }

    It 'is an error when the user of a desktop can not be read, but not when that just ended' {
        $script:owners[20] = @{ Domain = $null; User = $null; ReturnValue = 2 }
        $script:still = $script:desktops[1]
        { Get-SignedInUser } | Should -Throw '*whose desktop process 20 is*'
        $script:still = $null
        Get-SignedInUser | Should -Be 'PC-A\alex'
    }

    It 'can not show a message when nobody is signed in' {
        $script:desktops = @()
        { Send-PcMessage -Text 'hi' } | Should -Throw 'Nobody is signed in*'
    }
}