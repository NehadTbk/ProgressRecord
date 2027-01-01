[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    $pc = 'PC-A'

    function Get-TestComputer {
        param([string[]]$Name = 'PC-A')
        @{ Name = 'Central-PC'; IsCentral = $true; IntervalSeconds = 1 }
        foreach ($n in $Name) { @{ Name = $n; IsCentral = $false; IntervalSeconds = 3 } }
    }

    # What Read-ComputerSample returns
    function Get-TestSample {
        param([double]$NetBytes = 12500000, [object]$Jobs = @(), [string[]]$Errors = @(), [datetime]$Time = (Get-Date))
        @{
            NetBytes = $NetBytes; DiskBytes = 1MB; Errors = $Errors
            Sources = @{ Bits = @{ Data = $Jobs; Time = $Time } }; SourcesAnswered = $true
            Answered = $true; Broken = $false
        }
    }

    function Get-TestJobInfo {
        param([long]$Bytes = 100, [string]$Id = 'job1')
        [pscustomobject]@{
            JobId = $Id; DisplayName = 'PR-test'; FileName = 'a.dat'; State = 'Transferring'
            BytesTransferred = $Bytes; BytesTotal = 1000; Owner = 'tester'
        }
    }

    # What Get-DeliveryOptimizationInfo returns
    function Get-TestUpdateInfo {
        param([long]$Bytes = 100)
        [pscustomobject]@{ Files = @([pscustomobject]@{ FileId = 'a'; Status = 'Downloading'; Size = 5000; Downloaded = $Bytes }) }
    }

    # The background work of a PC is ready, with this answer (or error)
    function Complete-TestJob {
        param([object]$Target, [object]$Answer, [string]$Failure)
        $Target.Job.Answer = $Answer
        $Target.Job.Failure = $Failure
        $Target.Job.Handle.IsCompleted = $true
    }

    # What Read-ComputerSample returns when nothing could be read
    function Get-FailedSample {
        $sample = Get-TestSample -Errors 'network speed: x', 'disk speed: x', 'BITS: x'
        $sample.Sources = @{}
        $sample.SourcesAnswered = $false
        $sample.Answered = $false
        $sample.Broken = $true
        $sample
    }

    function Get-TestLog {
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw
    }

    $connected = @{ CimSession = 'cim'; PSSession = 'pss' }
}

Describe 'Poller' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:started = [System.Collections.Generic.List[string]]::new()
        Mock New-PollerPool { 'fake pool' }
        Mock Get-ProgressRecordCredential { 'fake credential' }
        Mock Test-TrustedHost { $true }
        Mock Write-Warning { }
        # Nothing runs in the background: the test decides when the work is ready
        Mock Start-PollerJob {
            $script:started.Add($Command)
            $shell = [pscustomobject]@{ Stopped = 0 } | Add-Member ScriptMethod BeginStop { $this.Stopped++ } -PassThru
            @{ Command = $Command; Parameters = $Parameters; Shell = $shell; Handle = @{ IsCompleted = $false }; Answer = $null; Failure = '' }
        }
        Mock Receive-PollerJob { if ($Job.Failure) { throw $Job.Failure }; $Job.Answer }
    }

    Context 'New-ComputerPoller' {
        It 'starts connecting to every other PC, never to the central one' {
            $poller = New-ComputerPoller -Computers @(Get-TestComputer -Name 'PC-A', 'PC-B')
            $poller.Targets.Name | Should -Be @('PC-A', 'PC-B')
            $script:started | Should -Be @('Open-ComputerSession', 'Open-ComputerSession')
            Should -Invoke New-PollerPool -Times 1 -Exactly -ParameterFilter { $Size -eq 4 }
        }

        It 'opens no pool when there is only the central PC' {
            $poller = New-ComputerPoller -Computers @(@{ Name = 'Central-PC'; IsCentral = $true })
            $poller.Pool | Should -BeNullOrEmpty
            { Invoke-PollerRound -Poller $poller; Stop-ComputerPoller -Poller $poller } | Should -Not -Throw
            Should -Invoke New-PollerPool -Times 0 -Exactly
        }

        It 'gives every PC its own collector and adapter' {
            $poller = New-ComputerPoller -Computers @(Get-TestComputer -Name 'PC-A', 'PC-B')
            Add-CollectorSample -Collector $poller.Targets[0].Collector -NetBytes 12500000 -DiskBytes 0
            $poller.Targets[1].Collector.NetMbps | Should -Be 0
            $poller.Targets[0].Latest.Bits.Data = @(Get-TestJobInfo); $poller.Targets[0].Latest.Bits.Time = Get-Date
            @(& $poller.Targets[0].Adapters[0].GetProgress) | Should -HaveCount 1
            @(& $poller.Targets[1].Adapters[0].GetProgress) | Should -HaveCount 0
        }

        It 'passes the saved credential on, and never writes it to the log' {
            $poller = New-ComputerPoller -Computers @(Get-TestComputer)
            $poller.Targets[0].Job.Parameters.Credential | Should -Be 'fake credential'
            Get-TestLog | Should -Not -Match 'fake credential'
        }

        It 'warns when a PC has no saved credential and still tries' {
            Mock Get-ProgressRecordCredential { }
            $poller = New-ComputerPoller -Computers @(Get-TestComputer)
            Get-TestLog | Should -Match '\[Warning\] \[Computer PC-A\] No saved credential'
            $script:started | Should -HaveCount 1
            # An empty credential can't be passed on, connecting then always fails
            $poller.Targets[0].Job.Parameters.Keys | Should -Be @('ComputerName')
        }

        It 'warns when a PC is not in TrustedHosts' {
            Mock Test-TrustedHost { $false }
            $null = New-ComputerPoller -Computers @(Get-TestComputer)
            Get-TestLog | Should -Match '\[Warning\] \[Computer PC-A\] Not in TrustedHosts'
        }

        It 'closes the pool when it can not be built' {
            $script:disposed = $false
            Mock New-PollerPool { [pscustomobject]@{} | Add-Member ScriptMethod Dispose { $script:disposed = $true } -PassThru }
            Mock New-Collector { throw 'no collector' }
            { New-ComputerPoller -Computers @(Get-TestComputer) } | Should -Throw '*no collector*'
            $script:disposed | Should -BeTrue
        }

        It 'leaves out a PC with a broken credential file, not the others' {
            Mock Get-ProgressRecordCredential { if ($ComputerName -eq 'PC-A') { throw 'broken file' }; 'fake credential' }
            $poller = New-ComputerPoller -Computers @(Get-TestComputer -Name 'PC-A', 'PC-B')
            Get-TestLog | Should -Match '\[Error\] \[Computer PC-A\] broken file'
            $poller.Targets | Should -HaveCount 2
            $poller.Targets[0].Job | Should -BeNullOrEmpty
            $poller.Targets[1].Job | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Invoke-PollerRound' {
        BeforeEach {
            $poller = New-ComputerPoller -Computers @(Get-TestComputer -Name 'PC-A', 'PC-B')
            $a = $poller.Targets[0]
            $b = $poller.Targets[1]
        }

        It 'reads a PC in the same round as its connection is ready' {
            Complete-TestJob -Target $a -Answer $connected
            Invoke-PollerRound -Poller $poller
            $a.Job.Command | Should -Be 'Read-ComputerSample'
            $a.Job.Parameters.PSSession | Should -Be 'pss'
            $a.Job.Parameters.Sources.Name | Should -Be @('Bits', 'WindowsUpdate')
            $b.Job.Command | Should -Be 'Open-ComputerSession'
        }

        It 'gives a PC that has not answered no second question' {
            Complete-TestJob -Target $a -Answer $connected
            Invoke-PollerRound -Poller $poller
            $a.NextRead = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            Invoke-PollerRound -Poller $poller
            @($script:started | Where-Object { $_ -eq 'Read-ComputerSample' }) | Should -HaveCount 1
        }

        It 'puts an answer in the state of the right PC' {
            foreach ($t in $a, $b) { Complete-TestJob -Target $t -Answer $connected }
            Invoke-PollerRound -Poller $poller
            Complete-TestJob -Target $b -Answer (Get-TestSample -Jobs @(Get-TestJobInfo -Bytes 400))
            Invoke-PollerRound -Poller $poller
            $a.State | Should -BeNullOrEmpty
            $b.State.NetMbps | Should -Be 100
            $b.State.DiskMBps | Should -Be 1
            $b.State.Focus.BytesDone | Should -Be 400
            $b.State.Status | Should -Be 'downloading'
            $b.State.Actions | Should -Be @('Pause', 'Cancel')
        }

        It 'waits for the interval before it reads again' {
            Complete-TestJob -Target $a -Answer $connected
            Invoke-PollerRound -Poller $poller
            Complete-TestJob -Target $a -Answer (Get-TestSample)
            Invoke-PollerRound -Poller $poller
            $a.Job | Should -BeNullOrEmpty
            ($a.NextRead - (Get-Date)).TotalSeconds | Should -BeGreaterThan 1.5
            ($a.NextRead - (Get-Date)).TotalSeconds | Should -BeLessThan 3
            $a.NextRead = (Get-Date).AddSeconds(-1)
            Invoke-PollerRound -Poller $poller
            $a.Job.Command | Should -Be 'Read-ComputerSample'
        }

        It 'logs a late answer once' {
            $a.Status = 'online'
            Complete-TestJob -Target $a -Answer $connected
            Invoke-PollerRound -Poller $poller
            $a.JobStarted = (Get-Date).AddSeconds(-4)
            Invoke-PollerRound -Poller $poller
            Invoke-PollerRound -Poller $poller
            [regex]::Matches((Get-TestLog), 'No answer after 3 seconds while reading') | Should -HaveCount 1
        }

        It 'logs a PC it could not connect to and goes on with the others' {
            Complete-TestJob -Target $a -Failure 'PC is off'
            Complete-TestJob -Target $b -Answer $connected
            Invoke-PollerRound -Poller $poller
            Get-TestLog | Should -Match '\[Error\] \[Computer PC-A\] Could not connect: PC is off'
            $a.Job | Should -BeNullOrEmpty
            $b.Job.Command | Should -Be 'Read-ComputerSample'
        }
    }

    Context 'Online status and reconnecting' {
        BeforeEach {
            $poller = New-ComputerPoller -Computers @(Get-TestComputer -Name 'PC-A', 'PC-B')
            $a = $poller.Targets[0]
            $b = $poller.Targets[1]

            # PC-A is online with a running download, and its next read has started
            Complete-TestJob -Target $a -Answer @{ CimSession = 'cim 1'; PSSession = 'pss 1' }
            Invoke-PollerRound -Poller $poller
            Complete-TestJob -Target $a -Answer (Get-TestSample -Jobs @(Get-TestJobInfo))
            $a.NextRead = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller

            function Get-StartCount([string]$Command) { @($script:started | Where-Object { $_ -eq $Command }).Count }
        }

        It 'is online after the first answer, not already when connected' {
            $a.Status | Should -Be 'online'
            Complete-TestJob -Target $b -Answer $connected
            Invoke-PollerRound -Poller $poller
            $b.Status | Should -Be 'offline'
        }

        It 'is still online after 9 seconds without an answer' {
            $a.JobStarted = (Get-Date).AddSeconds(-9)
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'online'
            $a.Abandoned | Should -BeNullOrEmpty
        }

        It 'is lost after 10 seconds, stops the read and connects again' {
            $read = $a.Job
            $a.JobStarted = (Get-Date).AddSeconds(-11)
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'lost'
            $a.State.Status | Should -Be 'lost'
            $read.Shell.Stopped | Should -Be 1
            $a.Abandoned | Should -Be $read
            $a.Job.Command | Should -Be 'Open-ComputerSession'
            $b.Status | Should -Be 'offline'
        }

        It 'gives the first read after connecting 30 seconds' {
            Complete-TestJob -Target $b -Answer $connected
            Invoke-PollerRound -Poller $poller
            $read = $b.Job
            $b.JobStarted = (Get-Date).AddSeconds(-25)
            Invoke-PollerRound -Poller $poller
            $b.Job | Should -Be $read
            $b.JobStarted = (Get-Date).AddSeconds(-31)
            Invoke-PollerRound -Poller $poller
            $b.Abandoned | Should -Be $read
            Get-TestLog | Should -Match '\[Computer PC-B\] Could not connect: no answer for 30 seconds'
        }

        It 'closes the old connections only after the read that hangs has ended' {
            $a.JobStarted = (Get-Date).AddSeconds(-11)
            Invoke-PollerRound -Poller $poller
            Invoke-PollerRound -Poller $poller
            Get-StartCount 'Close-ComputerSession' | Should -Be 0
            $a.Abandoned.Failure = 'stopped'
            $a.Abandoned.Handle.IsCompleted = $true
            Invoke-PollerRound -Poller $poller
            $a.Abandoned.Command | Should -Be 'Close-ComputerSession'
            $a.Abandoned.Parameters.CimSession | Should -Be 'cim 1'
            $a.Abandoned.Parameters.PSSession | Should -Be 'pss 1'
        }

        It 'never leaves two things behind at the same time' {
            $first = $a.Job
            $a.JobStarted = (Get-Date).AddSeconds(-11)
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            $connect = $a.Job
            $a.JobStarted = (Get-Date).AddSeconds(-61)
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            Invoke-PollerRound -Poller $poller
            $a.Abandoned | Should -Be $first
            $a.Job | Should -Be $connect
            # It is asked to stop once, so it doesn't have to wait for the first one
            $connect.Shell.Stopped | Should -Be 1

            Complete-TestJob -Target $a -Failure 'The pipeline has been stopped.'
            Invoke-PollerRound -Poller $poller
            $a.Job | Should -Not -Be $connect
            $a.Job.Command | Should -Be 'Open-ComputerSession'
            Get-TestLog | Should -Not -Match 'pipeline has been stopped'
        }

        It 'closes a connection that came after it was given up' {
            $connect = $b.Job
            $b.JobStarted = (Get-Date).AddSeconds(-59)
            Invoke-PollerRound -Poller $poller
            $b.Job | Should -Be $connect
            $b.JobStarted = (Get-Date).AddSeconds(-61)
            Invoke-PollerRound -Poller $poller
            $b.Abandoned.Answer = @{ CimSession = 'late cim'; PSSession = 'late pss' }
            $b.Abandoned.Handle.IsCompleted = $true
            Invoke-PollerRound -Poller $poller
            $b.Abandoned.Command | Should -Be 'Close-ComputerSession'
            $b.Abandoned.Parameters.CimSession | Should -Be 'late cim'
        }

        It 'comes back online with the new connection' {
            Complete-TestJob -Target $a -Answer (Get-FailedSample)
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'lost'
            Complete-TestJob -Target $a -Answer @{ CimSession = 'cim 2'; PSSession = 'pss 2' }
            Invoke-PollerRound -Poller $poller
            $a.Job.Parameters.CimSession | Should -Be 'cim 2'
            $a.Status | Should -Be 'lost'
            Complete-TestJob -Target $a -Answer (Get-TestSample -Jobs @(Get-TestJobInfo -Bytes 600))
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'online'
            $a.State.Status | Should -Be 'downloading'
            $a.State.Focus.BytesDone | Should -Be 600
        }

        It 'stays online and connects again when only one connection is gone' {
            $half = Get-TestSample -Errors 'BITS: session closed'
            $half.Sources = @{}
            $half.SourcesAnswered = $false
            $half.Broken = $true
            Complete-TestJob -Target $a -Answer $half
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'online'
            $a.Job.Command | Should -Be 'Open-ComputerSession'
            $a.ToClose.Peek().CimSession | Should -Be 'cim 1'

            $a.JobStarted = (Get-Date).AddSeconds(-11)
            Invoke-PollerRound -Poller $poller
            $a.Status | Should -Be 'lost'
            $a.Job.Command | Should -Be 'Open-ComputerSession'
        }

        It 'stops connecting again when a new connection does not bring the speeds back' {
            $noSpeeds = Get-TestSample -Jobs @(Get-TestJobInfo) -Errors 'network speed: x', 'disk speed: x'
            $noSpeeds.Broken = $true
            # The first time it connects again, because the connection can be the reason
            Complete-TestJob -Target $a -Answer $noSpeeds
            $a.NextConnect = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            $a.Job.Command | Should -Be 'Open-ComputerSession'
            Complete-TestJob -Target $a -Answer $connected
            Invoke-PollerRound -Poller $poller

            foreach ($read in 1..3) {
                Complete-TestJob -Target $a -Answer $noSpeeds
                $a.NextConnect = [datetime]::MinValue
                $a.NextRead = [datetime]::MinValue
                Invoke-PollerRound -Poller $poller
                $a.Job.Command | Should -Be 'Read-ComputerSample'
            }
            $a.Status | Should -Be 'online'

            # Once the speeds work, a new failure counts again
            Complete-TestJob -Target $a -Answer (Get-TestSample)
            $a.NextRead = [datetime]::MinValue
            Invoke-PollerRound -Poller $poller
            Complete-TestJob -Target $a -Answer $noSpeeds
            Invoke-PollerRound -Poller $poller
            $a.Job.Command | Should -Be 'Open-ComputerSession'
        }

        It 'waits 30 seconds between two tries and logs the same problem once' {
            foreach ($try in 1..3) {
                Complete-TestJob -Target $b -Answer @{ Problem = 'NameNotFound'; Message = 'The name PC-B was not found' }
                Invoke-PollerRound -Poller $poller
                $b.Job | Should -BeNullOrEmpty
                ($b.NextConnect - (Get-Date)).TotalSeconds | Should -BeGreaterThan 20
                $b.NextConnect = [datetime]::MinValue
                Invoke-PollerRound -Poller $poller
                $b.Job.Command | Should -Be 'Open-ComputerSession'
            }
            [regex]::Matches((Get-TestLog), 'Could not connect: The name PC-B was not found') | Should -HaveCount 1
        }

        It 'waits 15 minutes after a refused login, or until the credential is saved again' {
            $refused = @{ Problem = 'LoginRefused'; Message = 'PC-B refused the login' }
            $file = Join-Path $TestDrive "$([guid]::NewGuid()).xml"
            $script:credentialFile = $file
            Mock Get-ProgressRecordCredentialPath { $script:credentialFile }

            Complete-TestJob -Target $b -Answer $refused
            Invoke-PollerRound -Poller $poller
            $b.CredentialTime = [System.IO.File]::GetLastWriteTimeUtc($file)
            ($b.NextConnect - (Get-Date)).TotalMinutes | Should -BeGreaterThan 14
            Invoke-PollerRound -Poller $poller
            $b.Job | Should -BeNullOrEmpty

            Set-Content -Path $file -Value 'saved again'
            Invoke-PollerRound -Poller $poller
            $b.Job.Command | Should -Be 'Open-ComputerSession'
            Complete-TestJob -Target $b -Answer $refused
            Invoke-PollerRound -Poller $poller
            $b.Job | Should -BeNullOrEmpty
            [regex]::Matches((Get-TestLog), 'PC-B refused the login') | Should -HaveCount 2
        }

        It 'tries a broken credential file again after 30 seconds and logs it once' {
            Complete-TestJob -Target $b -Failure 'x'
            Mock Get-ProgressRecordCredential { throw 'broken file' }
            foreach ($try in 1..2) {
                $b.NextConnect = [datetime]::MinValue
                Invoke-PollerRound -Poller $poller
                Invoke-PollerRound -Poller $poller
            }
            # Once at the start and once per try
            Should -Invoke Get-ProgressRecordCredential -Times 3 -Exactly -ParameterFilter { $ComputerName -eq 'PC-B' } -Scope It
            [regex]::Matches((Get-TestLog), 'broken file') | Should -HaveCount 1
        }
    }

    Context 'Update-PollerTarget' {
        BeforeEach {
            $target = (New-ComputerPoller -Computers @(Get-TestComputer)).Targets[0]
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Jobs @(Get-TestJobInfo))
        }

        It 'keeps the downloads when only BITS could not be read, and logs it once' {
            $bad = Get-TestSample -Errors 'BITS: no answer'
            $bad.Sources = @{}
            Update-PollerTarget -Target $target -Sample $bad
            Update-PollerTarget -Target $target -Sample $bad
            $target.State.Items | Should -HaveCount 1
            [regex]::Matches((Get-TestLog), 'Could not read BITS: no answer') | Should -HaveCount 1
        }

        It 'keeps the last state apart from the status when nothing could be read' {
            Update-PollerTarget -Target $target -Sample (Get-FailedSample)
            $target.Status | Should -Be 'lost'
            $target.Broken | Should -BeTrue
            $target.State.Items | Should -HaveCount 1
            $target.Collector.NetMbps | Should -Be 100
        }

        It 'works out the time left from the answers of the PC, and never counts one answer twice' {
            # Another id than the download from the BeforeEach
            $start = Get-Date
            foreach ($i in 0..2) {
                $sample = Get-TestSample -Jobs @(Get-TestJobInfo -Id 'job2' -Bytes (100 + $i * 100)) -Time $start.AddSeconds($i * 3)
                Update-PollerTarget -Target $target -Sample $sample
            }
            # 200 bytes in 6 seconds, and 700 of the 1000 bytes left
            $target.State.TimeLeft | Should -Be ([timespan]::FromSeconds(21))
            $bad = Get-TestSample -Errors 'BITS: no answer'
            $bad.Sources = @{}
            Update-PollerTarget -Target $target -Sample $bad
            $target.State.TimeLeft | Should -Be ([timespan]::FromSeconds(21))
            # An answer of Windows Update says nothing new about the BITS download
            $bad.Sources = @{ WindowsUpdate = @{ Data = Get-TestUpdateInfo -Bytes 0; Time = $start.AddSeconds(12); Slow = $true } }
            Update-PollerTarget -Target $target -Sample $bad
            $target.State.TimeLeft | Should -Be ([timespan]::FromSeconds(21))
        }

        It 'gives each source to its own adapter' {
            $sample = Get-TestSample -Jobs @(Get-TestJobInfo)
            $sample.Sources.WindowsUpdate = @{ Data = Get-TestUpdateInfo -Bytes 700; Time = Get-Date }
            Update-PollerTarget -Target $target -Sample $sample
            $target.State.Items.Source | Should -Be @('Bits', 'WindowsUpdate')
            $target.State.Items[1].BytesDone | Should -Be 700
        }

        It 'keeps the last download of Windows Update while there is no new answer' {
            $sample = Get-TestSample
            $sample.Sources.WindowsUpdate = @{ Data = Get-TestUpdateInfo -Bytes 700; Time = Get-Date }
            Update-PollerTarget -Target $target -Sample $sample
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            $target.State.Items | Should -HaveCount 1
            $target.State.Items[0].BytesDone | Should -Be 700
            Get-TestLog | Should -Not -Match 'Could not read'
        }

        It 'logs each source that fails, also when another one failed already' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'Windows Update: service is off')
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'Windows Update: service is off', 'BITS: no answer')
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'Windows Update: service is off')
            $log = Get-TestLog
            [regex]::Matches($log, 'Could not read Windows Update: service is off') | Should -HaveCount 1
            [regex]::Matches($log, 'Could not read BITS: no answer') | Should -HaveCount 1
            $log | Should -Match 'Reading works again: BITS'
            $log | Should -Not -Match 'works again: Windows Update'
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            Get-TestLog | Should -Match 'Reading works again: Windows Update'
        }

        It 'only says that a source works again after a real answer' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'Windows Update: service is off')
            # The PC was connected again, the first read there is still running
            $pending = Get-TestSample
            $pending.Pending = @('Windows Update')
            Update-PollerTarget -Target $target -Sample $pending
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'Windows Update: service is off')
            $log = Get-TestLog
            $log | Should -Not -Match 'works again'
            [regex]::Matches($log, 'Could not read Windows Update') | Should -HaveCount 1
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            Get-TestLog | Should -Match 'Reading works again: Windows Update'
        }

        It 'logs nothing for a source that is only not ready yet' {
            $pending = Get-TestSample
            $pending.Pending = @('Windows Update')
            Update-PollerTarget -Target $target -Sample $pending
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            Get-TestLog | Should -Not -Match 'Could not read|works again'
        }

        It 'logs when reading works again' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'disk speed: x')
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            Get-TestLog | Should -Match 'Reading works again: disk speed'
        }

        It 'logs once why a PC that is not online yet can not be read' {
            $target.Status = 'offline'
            Update-PollerTarget -Target $target -Sample (Get-FailedSample)
            Update-PollerTarget -Target $target -Sample (Get-FailedSample)
            [regex]::Matches((Get-TestLog), '\[Error\] \[Computer PC-A\] Could not read network speed: x; disk speed: x; BITS: x') | Should -HaveCount 1
            $target.Status | Should -Be 'offline'
        }

        It 'does not log the same reason again for a PC that was online' {
            Update-PollerTarget -Target $target -Sample (Get-FailedSample)
            Update-PollerTarget -Target $target -Sample (Get-FailedSample)
            [regex]::Matches((Get-TestLog), 'network speed: x') | Should -HaveCount 1
        }

        It 'tells the rules which sources could not be read (<Name>)' -ForEach @(
            @{ Name = 'all read'; Errors = @(); Expected = @() }
            @{ Name = 'BITS failed'; Errors = @('BITS: no answer'); Expected = @('Bits') }
            @{ Name = 'Windows Update failed'; Errors = @('Windows Update: service is off'); Expected = @('WindowsUpdate') }
            @{ Name = 'a speed failed'; Errors = @('disk speed: x'); Expected = @() }
        ) {
            $sample = Get-TestSample
            $sample.Sources.WindowsUpdate = @{ Data = Get-TestUpdateInfo; Time = Get-Date }
            Update-PollerTarget -Target $target -Sample $sample
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors $Errors)
            @($target.State.Unread) | Should -Be $Expected
        }

        It 'counts a source without a first answer as not read' {
            $target.State.Unread | Should -Be @('WindowsUpdate')
        }

        It 'drops the downloads when the PC has none any more' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            $target.State.Items | Should -HaveCount 0
            $target.State.Status | Should -Be 'idle'
        }
    }

    Context 'Stop-ComputerPoller' {
        BeforeEach {
            $script:calls = [System.Collections.Generic.List[string]]::new()
            $script:closed = [System.Collections.Generic.List[string]]::new()
            $script:closeHangs = $false
            $pool = [pscustomobject]@{}
            $pool | Add-Member ScriptMethod BeginClose { $script:calls.Add('BeginClose') }
            $pool | Add-Member ScriptMethod Dispose { $script:calls.Add('Dispose') }
            Mock Start-PollerJob {
                $script:closed.Add("$($Parameters.CimSession)+$($Parameters.PSSession)")
                @{ Command = $Command; Handle = @{ IsCompleted = -not $script:closeHangs }; Answer = $null; Failure = '' }
            }

            # Background work that stops when asked, or keeps hanging
            function Get-TestJob {
                param([string]$Command = 'Read-ComputerSample', [bool]$Ready, [bool]$Hangs, [object]$Answer, [object]$Sessions)
                $handle = @{ IsCompleted = $Ready }
                $shell = [pscustomobject]@{ Handle = $handle; Hangs = $Hangs }
                $shell | Add-Member ScriptMethod BeginStop { $script:calls.Add('BeginStop'); if (-not $this.Hangs) { $this.Handle.IsCompleted = $true } }
                @{ Command = $Command; Shell = $shell; Handle = $handle; Answer = $Answer; Failure = ''; Sessions = $Sessions }
            }
            function Get-TestTarget {
                param([object]$Job, [object]$Abandoned, [string]$Id = 'A')
                @{
                    Name = "PC-$Id"; Job = $Job; Abandoned = $Abandoned; CimSession = "cim $Id"; PSSession = "pss $Id"
                    ToClose = [System.Collections.Generic.Queue[object]]::new()
                }
            }
        }

        It 'closes the connections of a PC with nothing running' {
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(Get-TestTarget) }
            $script:closed | Should -Be @('cim A+pss A')
            $script:calls | Should -Be @('Dispose')
            Should -Invoke Receive-PollerJob -Times 1 -Exactly -ParameterFilter { $Job.Command -eq 'Close-ComputerSession' }
        }

        It 'still closes the pool when closing a connection fails' {
            Mock Receive-PollerJob { throw 'close failed' }
            { Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(Get-TestTarget) } } | Should -Not -Throw
            $script:calls | Should -Be @('Dispose')
        }

        It 'stops a read that is running and then closes the connections' {
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(Get-TestTarget -Job (Get-TestJob)) }
            $script:closed | Should -Be @('cim A+pss A')
            $script:calls | Should -Be @('BeginStop', 'Dispose')
        }

        It 'closes a connection that was ready but not picked up yet, and old ones' {
            $target = Get-TestTarget -Job (Get-TestJob -Command 'Open-ComputerSession' -Ready $true -Answer @{ CimSession = 'new cim'; PSSession = 'new pss' })
            $target.CimSession = $null
            $target.PSSession = $null
            $target.Abandoned = Get-TestJob -Ready $true -Sessions @{ CimSession = 'hung cim'; PSSession = 'hung pss' }
            $target.ToClose.Enqueue(@{ CimSession = 'old cim'; PSSession = 'old pss' })
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @($target) }
            $script:closed | Sort-Object | Should -Be @('hung cim+hung pss', 'new cim+new pss', 'old cim+old pss')
        }

        It 'does not keep waiting for <What>, and still closes the others' -ForEach @(
            @{ What = 'a read that hangs'; Key = 'Job'; Closed = @('cim B+pss B') }
            # That one hangs on its old connections, the new ones work
            @{ What = 'work that was left behind'; Key = 'Abandoned'; Closed = @('cim A+pss A', 'cim B+pss B') }
        ) {
            $hung = Get-TestTarget
            $hung[$Key] = Get-TestJob -Hangs $true
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            Stop-ComputerPoller -WaitMilliseconds 100 -Poller @{ Pool = $pool; Targets = @($hung, (Get-TestTarget -Id 'B')) }
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
            $script:calls | Should -Be @('BeginStop', 'BeginClose')
            $script:closed | Should -Be $Closed
        }

        It 'does not keep waiting for a connection that does not close' {
            $script:closeHangs = $true
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            Stop-ComputerPoller -WaitMilliseconds 100 -Poller @{ Pool = $pool; Targets = @(Get-TestTarget) }
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
            $script:calls | Should -Be @('BeginClose')
        }
    }
}

Describe 'Read-ComputerSample' {
    BeforeEach {
        Mock Get-NetworkBytesPerSecond { 500 }
        Mock Get-DiskWriteBytesPerSecond { 700 }
        $sources = @(
            @{ Name = 'Bits'; Title = 'BITS'; Code = 'read bits'; Slow = $false }
            @{ Name = 'WindowsUpdate'; Title = 'Windows Update'; Code = 'read updates'; Slow = $true }
        )
        $connection = @{ CimSession = 'cim'; PSSession = 'pss'; Sources = $sources }
        # The slow read is the only one with arguments
        Mock Invoke-Command { Get-TestJobInfo } -RemoveParameterType Session
        $script:background = [pscustomobject]@{ Ready = $true; Data = 'files'; Error = '' }
        Mock Invoke-Command { $script:background } -RemoveParameterType Session -ParameterFilter { $ArgumentList }
    }

    It 'returns the speeds and the sources' {
        $sample = Read-ComputerSample @connection
        $sample.NetBytes | Should -Be 500
        $sample.DiskBytes | Should -Be 700
        $sample.Sources.Bits.Data | Should -HaveCount 1
        $sample.Sources.Bits.Time | Should -BeOfType [datetime]
        $sample.Sources.WindowsUpdate.Data | Should -Be 'files'
        $sample.Sources.Bits.Slow | Should -BeFalse
        $sample.Sources.WindowsUpdate.Slow | Should -BeTrue
        $sample.Errors | Should -HaveCount 0
        $sample.FreeSpace.Count | Should -Be 0
        $sample.SpeedsRead | Should -BeTrue
        $sample.Pending | Should -Be @('free space', 'signed in')
        Should -Invoke Invoke-Command -Times 1 -Exactly -ParameterFilter { $ArgumentList -and $ArgumentList[0] -eq 'WindowsUpdate' -and $ArgumentList[1] -eq 'read updates' }
    }

    It 'reads who is signed in when that is asked, also when that is nobody' {
        $sample = Read-ComputerSample @connection -AskSignedIn
        # The fake answer of every command
        $sample.SignedIn | Should -HaveCount 1
        Mock Invoke-Command { } -RemoveParameterType Session
        $sample = Read-ComputerSample @connection -AskSignedIn
        $null -eq $sample.SignedIn | Should -BeFalse
        $sample.SignedIn | Should -HaveCount 0
        Mock Invoke-Command { throw 'no answer' } -RemoveParameterType Session
        $null -eq (Read-ComputerSample @connection -AskSignedIn).SignedIn | Should -BeTrue
    }

    It 'still returns the downloads when a speed fails' {
        Mock Get-NetworkBytesPerSecond { throw 'no counter' }
        $sample = Read-ComputerSample @connection
        $sample.NetBytes | Should -Be 0
        $sample.SpeedsRead | Should -BeFalse
        $sample.Sources.Bits.Data | Should -HaveCount 1
        $sample.Errors | Should -Be 'network speed: no counter'
    }

    It 'tells a PC without jobs apart from BITS that failed' {
        Mock Invoke-Command { } -RemoveParameterType Session
        $none = Read-ComputerSample @connection
        $none.Sources.Keys | Should -Contain 'Bits'
        $none.Sources.Bits.Data | Should -HaveCount 0
        Mock Invoke-Command { throw 'no answer' } -RemoveParameterType Session
        $failed = Read-ComputerSample @connection
        $failed.Sources.Keys | Should -Be 'WindowsUpdate'
        $failed.Errors | Should -Be 'BITS: no answer'
    }

    It 'is not an error when the slow read is not ready yet' {
        $script:background = [pscustomobject]@{ Ready = $false; Data = $null; Error = '' }
        $sample = Read-ComputerSample @connection
        $sample.Sources.Keys | Should -Be 'Bits'
        $sample.Errors | Should -HaveCount 0
        $sample.Pending | Should -Be @('free space', 'signed in', 'Windows Update')
    }

    It 'reads the free space of the asked drives only' {
        Mock Get-DriveFreeSpace { @{ 'C:' = 5GB } }
        $sample = Read-ComputerSample @connection -Drives 'C:'
        $sample.FreeSpace['C:'] | Should -Be 5GB
        $sample.Pending | Should -Be 'signed in'
        Should -Invoke Get-DriveFreeSpace -Times 1 -Exactly -ParameterFilter { $Drives -eq 'C:' -and $CimSession -eq 'cim' }
    }

    It 'still returns the rest when the free space can not be read' {
        Mock Get-DriveFreeSpace { throw 'no disk' }
        $sample = Read-ComputerSample @connection -Drives 'C:', 'D:'
        $sample.FreeSpace.Keys | Sort-Object | Should -Be @('C:', 'D:')
        $sample.FreeSpace['C:'] | Should -Be $null
        $sample.Errors | Should -Be 'free space: C: no disk, D: no disk'
        $sample.Sources.Bits.Data | Should -HaveCount 1
        $sample.Broken | Should -BeFalse
    }

    It 'keeps the free space of the other drives when one can not be read' {
        Mock Get-DriveFreeSpace { @{ 'C:' = 5GB } }
        Mock Get-DriveFreeSpace { throw 'no disk' } -ParameterFilter { $Drives -contains 'D:' }
        $sample = Read-ComputerSample @connection -Drives 'C:', 'D:'
        $sample.FreeSpace['C:'] | Should -Be 5GB
        $sample.FreeSpace['D:'] | Should -Be $null
        $sample.Errors | Should -Be 'free space: D: no disk'
    }

    It 'passes on why the slow read failed, and still counts as answered' {
        $script:background = [pscustomobject]@{ Ready = $false; Data = $null; Error = 'service is off' }
        Mock Get-NetworkBytesPerSecond { throw 'x' }
        Mock Get-DiskWriteBytesPerSecond { throw 'x' }
        Mock Invoke-Command { throw 'no answer' } -RemoveParameterType Session
        $sample = Read-ComputerSample @connection
        $sample.Errors | Should -Contain 'Windows Update: service is off'
        $sample.SourcesAnswered | Should -BeTrue
        $sample.Answered | Should -BeTrue
    }

    It 'is <Expected> when <What>' -ForEach @(
        @{ What = 'all went well'; Speeds = $true; Jobs = $true; State = 'Opened'; Expected = 'answered' }
        @{ What = 'only BITS fails on that PC'; Speeds = $true; Jobs = $false; State = 'Opened'; Expected = 'answered' }
        @{ What = 'the PSSession is gone'; Speeds = $true; Jobs = $false; State = 'Broken'; Expected = 'answered, broken' }
        @{ What = 'the CimSession is gone'; Speeds = $false; Jobs = $true; State = 'Opened'; Expected = 'answered, broken' }
        @{ What = 'nothing works'; Speeds = $false; Jobs = $false; State = 'Broken'; Expected = 'broken' }
    ) {
        if (-not $Speeds) {
            Mock Get-NetworkBytesPerSecond { throw 'x' }
            Mock Get-DiskWriteBytesPerSecond { throw 'x' }
        }
        if (-not $Jobs) {
            Mock Invoke-Command { throw 'x' } -RemoveParameterType Session
            if ($State -ne 'Opened') { Mock Invoke-Command { throw 'x' } -RemoveParameterType Session -ParameterFilter { $ArgumentList } }
        }
        $connection.PSSession = [pscustomobject]@{ State = $State }
        $sample = Read-ComputerSample @connection
        $words = @(if ($sample.Answered) { 'answered' }; if ($sample.Broken) { 'broken' }) -join ', '
        $words | Should -Be $Expected
    }
}

Describe 'Get-BackgroundAnswer' {
    BeforeEach {
        $name = [string][guid]::NewGuid()
        # Asks again until the answer is there, like the reads of the poller do
        function Wait-TestAnswer {
            param([string]$Code, [scriptblock]$Until = { $answer.Ready })
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            do {
                Start-Sleep -Milliseconds 20
                $answer = Get-BackgroundAnswer -Name $name -Code $Code
            } until ((& $Until) -or $stopwatch.Elapsed.TotalSeconds -gt 20)
            $answer
        }
    }
    AfterEach {
        $all = Get-Variable -Name ProgressRecordBackground -Scope Global -ValueOnly
        $all[$name].Shell.Dispose()
        $all[$name].Runspace.Dispose()
        $all.Remove($name)
    }

    It 'starts with no answer and gives it in a later call' {
        $first = Get-BackgroundAnswer -Name $name -Code "'the answer'"
        $first.Ready | Should -BeFalse
        $first.Error | Should -BeNullOrEmpty
        (Wait-TestAnswer -Code "'the answer'").Data | Should -Be 'the answer'
    }

    It 'does not wait for a slow read and never starts it twice' {
        $slow = '$global:count++; Start-Sleep -Seconds 1; $global:count'
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        foreach ($i in 1..5) { (Get-BackgroundAnswer -Name $name -Code $slow).Ready | Should -BeFalse }
        $stopwatch.ElapsedMilliseconds | Should -BeLessThan 900
        (Wait-TestAnswer -Code $slow).Data | Should -Be 1
    }

    It 'keeps the error until a read works again' {
        $bad = 'Get-CommandThatIsMissing'
        $answer = Wait-TestAnswer -Code $bad -Until { $answer.Error }
        $answer.Ready | Should -BeFalse
        $answer.Error | Should -Match 'Get-CommandThatIsMissing'
        (Get-BackgroundAnswer -Name $name -Code '1').Error | Should -Match 'Get-CommandThatIsMissing'
        (Wait-TestAnswer -Code '1').Error | Should -BeNullOrEmpty
    }
}

Describe 'Get-DownloadSource' {
    It 'has everything a source for the other PCs needs' {
        $sources = @(Get-DownloadSource)
        $sources.Name | Should -Be @('Bits', 'Steam', 'WindowsUpdate')
        foreach ($source in $sources | Where-Object { $_.Remote }) {
            $source.Title | Should -Not -BeNullOrEmpty
            { [scriptblock]::Create($source.Code) } | Should -Not -Throw
            $adapter = & $source.Remote @{ Data = $null; Time = $null } ([System.Collections.Generic.Queue[object]]::new()) $pc
            $adapter.Name | Should -Be $source.Name
            $adapter.Computer | Should -Be $pc
            Test-AdapterContract -Adapter $adapter | Should -BeTrue
            & $adapter.GetProgress | Should -BeNullOrEmpty
        }
    }

    It 'follows Steam only on this PC' {
        (Get-DownloadSource | Where-Object Name -EQ 'Steam').Remote | Should -BeNullOrEmpty
    }
}

Describe 'The real pool' {
    BeforeAll {
        $pool = New-PollerPool -Size 2
        function Wait-TestJob {
            param([object]$Job)
            [void]$Job.Handle.AsyncWaitHandle.WaitOne(20000)
        }
    }
    AfterAll { $pool.Dispose() }

    It 'knows <_>' -ForEach 'Open-ComputerSession', 'Close-ComputerSession', 'Read-ComputerSample', 'Get-NetworkBytesPerSecond', 'Get-DiskWriteBytesPerSecond', 'Get-BackgroundAnswer', 'Get-DeliveryOptimizationInfo', 'Invoke-ComputerAction', 'Invoke-BitsJobAction', 'Invoke-KeepAwakeTask', 'Get-CimInstance' {
        $job = Start-PollerJob -Pool $pool -Command 'Get-Command' -Parameters @{ Name = $_; ErrorAction = 'Stop' }
        Wait-TestJob -Job $job
        (Receive-PollerJob -Job $job).Name | Should -Be $_
    }

    It 'connects without a saved credential, with the Windows login of the agent' {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        Mock Write-Warning { }
        Mock Get-ProgressRecordCredential { }
        # The function in the pool, but with the names of the two cmdlets changed to stand-ins
        Mock New-PollerPool { $script:standInPool }
        $initial = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
        $initial.Providers.Remove('FileSystem', $null)
        $code = [string]${function:Open-ComputerSession} -replace 'New-CimSession @connection', "'cim'" -replace 'New-PSSession @connection', "'pss'"
        $initial.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new('Open-ComputerSession', $code))
        $script:standInPool = [runspacefactory]::CreateRunspacePool(1, 1, $initial, $Host)
        $script:standInPool.Open()
        try {
            $job = (New-ComputerPoller -Computers @(Get-TestComputer)).Targets[0].Job
            Wait-TestJob -Job $job
            $answer = Receive-PollerJob -Job $job
            $answer.Problem | Should -BeNullOrEmpty
            $answer.PSSession | Should -Be 'pss'
        }
        finally { $script:standInPool.Dispose() }
    }

    It 'closes both connections when connecting is stopped just before they are returned' {
        # Two streams as stand-ins, they show whether they were closed
        $cim = [System.IO.MemoryStream]::new()
        $pss = [System.IO.MemoryStream]::new()
        $reached = [System.Threading.ManualResetEventSlim]::new()
        $initial = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
        foreach ($entry in @{ cim = $cim; pss = $pss; reached = $reached }.GetEnumerator()) {
            $initial.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new("test_$($entry.Key)", $entry.Value, ''))
        }
        $code = [string]${function:Open-ComputerSession} -replace 'New-CimSession @connection', '$test_cim' -replace
            'New-PSSession @connection', '$test_pss; $test_reached.Set(); Start-Sleep -Seconds 20'
        $functions = @{
            'Open-ComputerSession'  = $code
            'Close-ComputerSession' = 'param($CimSession, $PSSession) $CimSession.Dispose(); $PSSession.Dispose()'
        }
        foreach ($name in $functions.Keys) {
            $initial.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($name, $functions[$name]))
        }
        $standIn = [runspacefactory]::CreateRunspacePool(1, 1, $initial, $Host)
        $standIn.Open()
        try {
            $job = Start-PollerJob -Pool $standIn -Command 'Open-ComputerSession' -Parameters @{ ComputerName = $pc }
            $reached.Wait(10000) | Should -BeTrue
            $job.Shell.Stop()
            { Receive-PollerJob -Job $job } | Should -Throw
            $cim.CanRead | Should -BeFalse
            $pss.CanRead | Should -BeFalse
        }
        finally { $standIn.Dispose() }
    }

    It 'opens runspaces without checking the drives' {
        $job = Start-PollerJob -Pool $pool -Command 'Get-PSProvider' -Parameters @{}
        Wait-TestJob -Job $job
        $names = $job.Shell.EndInvoke($job.Handle).Name
        $names | Should -Not -Contain 'FileSystem'
    }

    It 'never closes a runspace that is free, the connections opened in it would close too' {
        $pool.GetMaxRunspaces() | Should -Be 2
        $pool.GetMinRunspaces() | Should -Be $pool.GetMaxRunspaces()
    }

    It 'passes on the real error of a failed job' {
        $job = Start-PollerJob -Pool $pool -Command 'Get-Command' -Parameters @{ Name = 'No-SuchCommand'; ErrorAction = 'Stop' }
        Wait-TestJob -Job $job
        { Receive-PollerJob -Job $job } | Should -Throw '*No-SuchCommand*'
    }
}

Describe 'Test-TrustedHost' {
    It 'is <Expected> for "<List>"' -ForEach @(
        @{ List = 'PC-A'; Expected = $true }
        @{ List = 'other, pc-a'; Expected = $true }
        @{ List = 'PC-*'; Expected = $true }
        @{ List = '*'; Expected = $true }
        @{ List = '<local>'; Expected = $true }
        @{ List = 'PC-AB,other'; Expected = $false }
        @{ List = ''; Expected = $false }
    ) {
        $script:list = $List
        Mock Get-ItemProperty { [pscustomobject]@{ trusted_hosts = $script:list } }
        Test-TrustedHost -ComputerName $pc | Should -Be $Expected
    }

    It 'is false when there is no list at all' {
        Mock Get-ItemProperty { }
        Test-TrustedHost -ComputerName $pc | Should -BeFalse
    }
}
