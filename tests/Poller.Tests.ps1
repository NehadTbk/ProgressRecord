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
        param([double]$NetBytes = 12500000, [object]$Jobs = @(), [string[]]$Errors = @())
        @{ NetBytes = $NetBytes; DiskBytes = 1MB; Jobs = $Jobs; Time = Get-Date; Errors = $Errors }
    }

    function Get-TestJobInfo {
        param([long]$Bytes = 100, [string]$Id = 'job1')
        [pscustomobject]@{
            JobId = $Id; DisplayName = 'PR-test'; FileName = 'a.dat'; State = 'Transferring'
            BytesTransferred = $Bytes; BytesTotal = 1000; Owner = 'tester'
        }
    }

    # The background work of a PC is ready, with this answer (or error)
    function Complete-TestJob {
        param([object]$Target, [object]$Answer, [string]$Failure)
        $Target.Job.Answer = $Answer
        $Target.Job.Failure = $Failure
        $Target.Job.Handle.IsCompleted = $true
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
            @{ Command = $Command; Parameters = $Parameters; Handle = @{ IsCompleted = $false }; Answer = $null; Failure = '' }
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
            $poller.Targets[0].Latest.Jobs = @(Get-TestJobInfo); $poller.Targets[0].Latest.Time = Get-Date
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
            $null = New-ComputerPoller -Computers @(Get-TestComputer)
            Get-TestLog | Should -Match '\[Warning\] \[Computer PC-A\] No saved credential'
            $script:started | Should -HaveCount 1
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
            Invoke-PollerRound -Poller $poller -DryRun
            $a.State | Should -BeNullOrEmpty
            $b.State.NetMbps | Should -Be 100
            $b.State.DiskMBps | Should -Be 1
            $b.State.Focus.BytesDone | Should -Be 400
            $b.State.Status | Should -Be 'downloading'
            $b.State.Actions | Should -HaveCount 0
            $b.State.DryRun | Should -BeTrue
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
            $a.JobStarted = (Get-Date).AddSeconds(-4)
            Invoke-PollerRound -Poller $poller
            Invoke-PollerRound -Poller $poller
            [regex]::Matches((Get-TestLog), 'No answer after 3 seconds while connecting') | Should -HaveCount 1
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

    Context 'Update-PollerTarget' {
        BeforeEach {
            $target = (New-ComputerPoller -Computers @(Get-TestComputer)).Targets[0]
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Jobs @(Get-TestJobInfo))
        }

        It 'keeps the downloads when only BITS could not be read, and logs it once' {
            $bad = Get-TestSample -Errors 'BITS: no answer'
            $bad.Jobs = $null
            Update-PollerTarget -Target $target -Sample $bad
            Update-PollerTarget -Target $target -Sample $bad
            $target.State.Items | Should -HaveCount 1
            [regex]::Matches((Get-TestLog), 'Could not read BITS: no answer') | Should -HaveCount 1
        }

        It 'logs when reading works again' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample -Errors 'disk speed: x')
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            Get-TestLog | Should -Match 'Reading works again'
        }

        It 'drops the downloads when the PC has none any more' {
            Update-PollerTarget -Target $target -Sample (Get-TestSample)
            $target.State.Items | Should -HaveCount 0
            $target.State.Status | Should -Be 'idle'
        }
    }

    Context 'Stop-ComputerPoller' {
        BeforeEach {
            Mock Remove-CimSession { } -RemoveParameterType CimSession
            Mock Remove-PSSession { } -RemoveParameterType Session
            $script:calls = [System.Collections.Generic.List[string]]::new()
            $pool = [pscustomobject]@{}
            $pool | Add-Member ScriptMethod BeginClose { $script:calls.Add('BeginClose') }
            $pool | Add-Member ScriptMethod Dispose { $script:calls.Add('Dispose') }

            # Background work that stops when asked, or keeps hanging
            function Get-TestJob {
                param([string]$Command = 'Read-ComputerSample', [bool]$Ready, [bool]$Hangs, [object]$Answer)
                $handle = @{ IsCompleted = $Ready }
                $shell = [pscustomobject]@{ Handle = $handle; Hangs = $Hangs }
                $shell | Add-Member ScriptMethod BeginStop { $script:calls.Add('BeginStop'); if (-not $this.Hangs) { $this.Handle.IsCompleted = $true } }
                @{ Command = $Command; Shell = $shell; Handle = $handle; Answer = $Answer; Failure = '' }
            }
        }

        It 'closes the connections of a PC with nothing running' {
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(@{ Job = $null; CimSession = 'cim'; PSSession = 'pss' }) }
            Should -Invoke Remove-CimSession -Times 1 -Exactly -ParameterFilter { $CimSession -eq 'cim' }
            Should -Invoke Remove-PSSession -Times 1 -Exactly -ParameterFilter { $Session -eq 'pss' }
            $script:calls | Should -Be @('Dispose')
        }

        It 'stops a read that is running and then closes the connections' {
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(@{ Job = Get-TestJob; CimSession = 'cim'; PSSession = 'pss' }) }
            Should -Invoke Remove-CimSession -Times 1 -Exactly
            Should -Invoke Remove-PSSession -Times 1 -Exactly
            $script:calls | Should -Be @('BeginStop', 'Dispose')
        }

        It 'closes a connection that was ready but not picked up yet' {
            $job = Get-TestJob -Command 'Open-ComputerSession' -Ready $true -Answer @{ CimSession = 'new cim'; PSSession = 'new pss' }
            Stop-ComputerPoller -Poller @{ Pool = $pool; Targets = @(@{ Job = $job; CimSession = $null; PSSession = $null }) }
            Should -Invoke Remove-CimSession -Times 1 -Exactly -ParameterFilter { $CimSession -eq 'new cim' }
            Should -Invoke Remove-PSSession -Times 1 -Exactly -ParameterFilter { $Session -eq 'new pss' }
        }

        It 'does not keep waiting for a PC that hangs, and still closes the others' {
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            Stop-ComputerPoller -WaitMilliseconds 100 -Poller @{ Pool = $pool; Targets = @(
                    @{ Job = Get-TestJob -Hangs $true; CimSession = 'cim A'; PSSession = 'pss A' }
                    @{ Job = $null; CimSession = 'cim B'; PSSession = 'pss B' }
                )
            }
            $watch.Elapsed.TotalSeconds | Should -BeLessThan 5
            $script:calls | Should -Be @('BeginStop', 'BeginClose')
            Should -Invoke Remove-PSSession -Times 1 -Exactly -ParameterFilter { $Session -eq 'pss B' }
        }
    }
}

Describe 'Read-ComputerSample' {
    BeforeEach {
        Mock Get-NetworkBytesPerSecond { 500 }
        Mock Get-DiskWriteBytesPerSecond { 700 }
        Mock Invoke-Command { Get-TestJobInfo } -RemoveParameterType Session
    }

    It 'returns the speeds and the jobs' {
        $sample = Read-ComputerSample -CimSession 'cim' -PSSession 'pss'
        $sample.NetBytes | Should -Be 500
        $sample.DiskBytes | Should -Be 700
        $sample.Jobs | Should -HaveCount 1
        $sample.Time | Should -BeOfType [datetime]
        $sample.Errors | Should -HaveCount 0
    }

    It 'still returns the jobs when a speed fails' {
        Mock Get-NetworkBytesPerSecond { throw 'no counter' }
        $sample = Read-ComputerSample -CimSession 'cim' -PSSession 'pss'
        $sample.NetBytes | Should -Be 0
        $sample.Jobs | Should -HaveCount 1
        $sample.Errors | Should -Be 'network speed: no counter'
    }

    It 'tells a PC without jobs apart from BITS that failed' {
        Mock Invoke-Command { } -RemoveParameterType Session
        $none = Read-ComputerSample -CimSession 'cim' -PSSession 'pss'
        $null -eq $none.Jobs | Should -BeFalse
        Mock Invoke-Command { throw 'no answer' } -RemoveParameterType Session
        $failed = Read-ComputerSample -CimSession 'cim' -PSSession 'pss'
        $null -eq $failed.Jobs | Should -BeTrue
        $failed.Errors | Should -Be 'BITS: no answer'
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

    It 'knows <_>' -ForEach 'Open-ComputerSession', 'Read-ComputerSample', 'Get-NetworkBytesPerSecond', 'Get-DiskWriteBytesPerSecond', 'Get-BitsJobInfo', 'Get-CimInstance' {
        $job = Start-PollerJob -Pool $pool -Command 'Get-Command' -Parameters @{ Name = $_; ErrorAction = 'Stop' }
        Wait-TestJob -Job $job
        (Receive-PollerJob -Job $job).Name | Should -Be $_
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
