[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $srcFolder = "$PSScriptRoot\..\src\ProgressRecord\Private"
    . "$srcFolder\Logging\Write-ProgressRecordLog.ps1"
    . "$srcFolder\Logging\Clear-ProgressRecordLog.ps1"
    . "$srcFolder\Helpers\Test-IsAdministrator.ps1"
    . "$srcFolder\Adapters\Test-AdapterContract.ps1"
    . "$srcFolder\Adapters\New-ProgressItem.ps1"
    . "$srcFolder\Remote\Get-BitsJobInfo.ps1"
    . "$srcFolder\Adapters\Bits\ConvertTo-BitsProgressItem.ps1"
    . "$srcFolder\Remote\Invoke-BitsJobAction.ps1"
    . "$srcFolder\Adapters\Bits\New-BitsAdapter.ps1"

    $unknownSize = [uint64]::MaxValue

    # A fake BITS job, shaped like what Get-BitsTransfer returns
    function Get-FakeBitsJob {
        param(
            [string]$Id = '11111111-1111-1111-1111-111111111111',
            [string]$State = 'Transferring',
            [uint64]$Bytes = 0,
            [uint64]$Total = 1000,
            [string]$DisplayName = 'PR-test',
            [string]$LocalName = 'C:\Temp\PR-test-1GB.dat'
        )
        [pscustomobject]@{
            JobId            = [guid]$Id
            DisplayName      = $DisplayName
            JobState         = $State
            BytesTransferred = $Bytes
            BytesTotal       = $Total
            OwnerAccount     = 'CARAXES\nehad'
            FileList         = @([pscustomobject]@{ LocalName = $LocalName })
        }
    }

    # A job as Get-BitsJobInfo returns it
    function Get-FakeJobInfo {
        param(
            [string]$Id = 'job1',
            [string]$State = 'Transferring',
            [long]$Bytes = 0,
            [object]$Total = 1000,
            [string]$DisplayName = 'PR-test'
        )
        [pscustomobject]@{
            JobId            = $Id
            DisplayName      = $DisplayName
            FileName         = 'PR-test-1GB.dat'
            State            = $State
            BytesTransferred = $Bytes
            BytesTotal       = $Total
            Owner            = 'CARAXES\nehad'
            Drive            = 'C:'
        }
    }
}

Describe 'Get-BitsJobInfo' {
    It 'returns plain values, not the job object' {
        Mock Get-BitsTransfer { Get-FakeBitsJob -Bytes 250 }
        $info = Get-BitsJobInfo
        $info.JobId | Should -BeOfType [string]
        $info.State | Should -Be 'Transferring'
        $info.BytesTransferred | Should -Be 250
        $info.BytesTotal | Should -Be 1000
        $info.FileName | Should -Be 'PR-test-1GB.dat'
        $info.Drive | Should -BeExactly 'C:'
    }

    It 'gives no drive for a folder on the network' {
        Mock Get-BitsTransfer { Get-FakeBitsJob -LocalName '\\nas\share\a.dat' }
        (Get-BitsJobInfo).Drive | Should -BeNullOrEmpty
    }

    It 'gives every drive that the files of one job go to' {
        $job = Get-FakeBitsJob
        $job.FileList = @('C:\a.dat', 'd:\b.dat', '\\server\share\c.dat', 'C:\d.dat' | ForEach-Object { [pscustomobject]@{ LocalName = $_ } })
        Mock Get-BitsTransfer { $job }
        (Get-BitsJobInfo).Drive | Should -Be @('C:', 'D:')
        (New-ProgressItem -Id 'a' -Source 'Bits' -Status Downloading -BytesDone 1 -Speed 1 -IsDone $false -Drive (Get-BitsJobInfo).Drive).Drive | Should -Be @('C:', 'D:')
    }

    It 'turns the largest UInt64 into an unknown size' {
        Mock Get-BitsTransfer { Get-FakeBitsJob -Total $unknownSize }
        (Get-BitsJobInfo).BytesTotal | Should -BeNullOrEmpty
    }

    It 'reads every user only with -AllUsers' {
        Mock Get-BitsTransfer { }
        Get-BitsJobInfo -AllUsers
        Should -Invoke Get-BitsTransfer -Times 1 -Exactly -ParameterFilter { $AllUsers }
        Get-BitsJobInfo
        Should -Invoke Get-BitsTransfer -Times 1 -Exactly -ParameterFilter { -not $AllUsers }
    }
}

Describe 'ConvertTo-BitsProgressItem' {
    BeforeEach {
        $history = @{}
        $now = [datetime]'2026-12-19T10:00:00'
    }

    It 'turns <State> into <Status>' -ForEach @(
        @{ State = 'Transferring'; Status = 'Downloading' }
        @{ State = 'Queued'; Status = 'Waiting' }
        @{ State = 'TransientError'; Status = 'Waiting' }
        @{ State = 'Suspended'; Status = 'Paused' }
        @{ State = 'Error'; Status = 'Failed' }
    ) {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State $State -Bytes 10) -History $history -Now $now
        $item.Status | Should -Be $Status
        $item.Source | Should -Be 'Bits'
        $item.Id | Should -Be 'job1'
        $item.Owner | Should -Be 'CARAXES\nehad'
        $item.Drive | Should -Be 'C:'
    }

    It 'treats Connecting without bytes as waiting' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Connecting -Bytes 0) -History $history -Now $now
        $item.Status | Should -Be 'Waiting'
    }

    It 'treats Connecting with bytes as downloading' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Connecting -Bytes 500) -History $history -Now $now
        $item.Status | Should -Be 'Downloading'
    }

    It 'leaves out the total and percentage when the size is unknown' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Total $null -Bytes 10) -History $history -Now $now
        $item.BytesTotal | Should -BeNullOrEmpty
        $item.Percent | Should -BeNullOrEmpty
    }

    It 'works out the percentage when the size is known' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 250 -Total 1000) -History $history -Now $now
        $item.Percent | Should -Be 25
    }

    It 'skips a finished job it never saw unfinished' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Transferred -Bytes 1000) -History $history -Now $now
        $item | Should -BeNullOrEmpty
    }

    It 'shows a job it saw downloading as done when it finishes' {
        $null = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 500) -History $history -Now $now
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Transferred -Bytes 1000) -History $history -Now $now.AddSeconds(1)
        $item.Status | Should -Be 'Done'
        $item.IsDone | Should -BeTrue
    }

    It 'skips a cancelled job' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Cancelled) -History $history -Now $now
        $item | Should -BeNullOrEmpty
    }

    It 'has speed 0 on the first poll' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 500) -History $history -Now $now
        $item.Speed | Should -Be 0
    }

    It 'works out the speed from the bytes since the last poll' {
        $null = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 1000 -Total 10000) -History $history -Now $now
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 3000 -Total 10000) -History $history -Now $now.AddSeconds(2)
        $item.Speed | Should -Be 1000
    }

    It 'has speed 0 while paused' {
        $null = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -Bytes 1000 -Total 10000) -History $history -Now $now
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -State Suspended -Bytes 1000 -Total 10000) -History $history -Now $now.AddSeconds(1)
        $item.Speed | Should -Be 0
    }

    It 'uses the file name when the job has the default name' {
        $item = ConvertTo-BitsProgressItem -Job (Get-FakeJobInfo -DisplayName 'BITS Transfer') -History $history -Now $now
        $item.Name | Should -Be 'PR-test-1GB.dat'
    }
}

Describe 'Invoke-BitsJobAction' {
    BeforeEach {
        Mock Get-BitsTransfer { Get-FakeBitsJob }
        Mock Suspend-BitsTransfer { } -RemoveParameterType BitsJob
        Mock Resume-BitsTransfer { } -RemoveParameterType BitsJob
        Mock Remove-BitsTransfer { } -RemoveParameterType BitsJob
        $id = '11111111-1111-1111-1111-111111111111'
    }

    It 'pauses the job with Suspend-BitsTransfer' {
        Invoke-BitsJobAction -Id $id -Action Pause | Should -BeTrue
        Should -Invoke Suspend-BitsTransfer -Times 1 -Exactly
    }

    It 'resumes the job without waiting for it' {
        Invoke-BitsJobAction -Id $id -Action Resume | Should -BeTrue
        Should -Invoke Resume-BitsTransfer -Times 1 -Exactly -ParameterFilter { $Asynchronous }
    }

    It 'cancels the job with Remove-BitsTransfer' {
        Invoke-BitsJobAction -Id $id -Action Cancel | Should -BeTrue
        Should -Invoke Remove-BitsTransfer -Times 1 -Exactly
    }

    It 'throws a clear error for an unknown job' {
        { Invoke-BitsJobAction -Id 'nope' -Action Pause } | Should -Throw 'No BITS job with id nope'
        Should -Invoke Suspend-BitsTransfer -Times 0
    }
}

Describe 'New-BitsAdapter' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
    }

    It 'follows the adapter contract' {
        $adapter = New-BitsAdapter -AllUsers $true
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        $adapter.Supports | Should -Be @('Pause', 'Resume', 'Cancel')
    }

    It 'reads every user when running as administrator' {
        Mock Test-IsAdministrator { $true }
        Mock Get-BitsTransfer { Get-FakeBitsJob -Bytes 10 }
        $adapter = New-BitsAdapter
        $items = @(& $adapter.GetProgress)
        $items | Should -HaveCount 1
        $items[0].Status | Should -Be 'Downloading'
        Should -Invoke Get-BitsTransfer -ParameterFilter { $AllUsers }
    }

    It 'falls back to own jobs and logs it when not administrator' {
        Mock Test-IsAdministrator { $false }
        Mock Get-BitsTransfer { }
        $adapter = New-BitsAdapter
        $null = & $adapter.GetProgress
        Should -Invoke Get-BitsTransfer -Times 0 -ParameterFilter { $AllUsers }
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match 'Not running as administrator'
    }

    It 'remembers the last poll, so the second poll has a speed' {
        $script:fakeBytes = 1000
        Mock Get-BitsTransfer { Get-FakeBitsJob -Bytes $script:fakeBytes -Total 100000 }
        $adapter = New-BitsAdapter -AllUsers $true
        $null = & $adapter.GetProgress
        $script:fakeBytes = 5000
        Start-Sleep -Milliseconds 100
        $item = & $adapter.GetProgress
        $item.Speed | Should -BeGreaterThan 0
    }

    It 'keeps a separate memory per adapter' {
        Mock Get-BitsTransfer { Get-FakeBitsJob -Bytes 1000 -Total 100000 }
        $first = New-BitsAdapter -AllUsers $true
        $second = New-BitsAdapter -AllUsers $true
        $null = & $first.GetProgress
        $item = & $second.GetProgress
        $item.Speed | Should -Be 0
    }

    It 'pauses through the job id' {
        Mock Get-BitsTransfer { Get-FakeBitsJob }
        Mock Suspend-BitsTransfer { } -RemoveParameterType BitsJob
        $adapter = New-BitsAdapter -AllUsers $true
        & $adapter.Pause '11111111-1111-1111-1111-111111111111' | Should -BeTrue
        Should -Invoke Suspend-BitsTransfer -Times 1 -Exactly
    }
}

Describe 'New-BitsAdapter for another PC' {
    BeforeEach {
        $latest = @{ Data = $null; Time = $null }
        $adapter = New-BitsAdapter -Latest $latest
    }

    It 'follows the contract and only reads progress' {
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        $adapter.Supports | Should -HaveCount 0
    }

    It 'puts its actions in the queue and never acts on this PC' {
        Mock Get-BitsTransfer { throw 'read BITS on this PC' }
        $pc = 'PC-A'
        $queue = [System.Collections.Generic.Queue[object]]::new()
        $adapter = New-BitsAdapter -Latest $latest -ActionQueue $queue -ComputerName $pc
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        & $adapter.Pause 'job1'
        & $adapter.Cancel 'job2'
        $queue.Action | Should -Be @('Pause', 'Cancel')
        $queue.Id | Should -Be @('job1', 'job2')
        $queue.Peek().Source | Should -Be 'Adapter Bits on PC-A'
        $queue.Peek().Started | Should -BeFalse
    }

    It 'uses the jobs it is given, never BITS on this PC' {
        Mock Get-BitsTransfer { throw 'read BITS on this PC' }
        $latest.Data = @(Get-FakeJobInfo -Bytes 250)
        $latest.Time = Get-Date
        $items = @(& $adapter.GetProgress)
        $items | Should -HaveCount 1
        $items[0].BytesDone | Should -Be 250
    }

    It 'works out the speed from the time the jobs were read' {
        $start = Get-Date
        $latest.Data = @(Get-FakeJobInfo -Bytes 100); $latest.Time = $start
        $null = & $adapter.GetProgress
        $latest.Data = @(Get-FakeJobInfo -Bytes 700); $latest.Time = $start.AddSeconds(3)
        (& $adapter.GetProgress).Speed | Should -Be 200
    }

    It 'keeps its last items while there is no new answer' {
        $start = Get-Date
        $latest.Data = @(Get-FakeJobInfo -Bytes 100); $latest.Time = $start
        $null = & $adapter.GetProgress
        $latest.Data = @(Get-FakeJobInfo -Bytes 700); $latest.Time = $start.AddSeconds(3)
        $null = & $adapter.GetProgress
        (& $adapter.GetProgress).Speed | Should -Be 200
    }

    It 'returns nothing without jobs' {
        @(& $adapter.GetProgress) | Should -HaveCount 0
    }
}
