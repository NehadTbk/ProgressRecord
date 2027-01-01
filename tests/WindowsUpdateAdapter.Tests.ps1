[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Stand-ins for the background functions, they change nothing')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
    Justification = 'The stand-ins need the same parameters as the real functions')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private" -Filter *.ps1 -Recurse | ForEach-Object { . $_.FullName }

    # One file, like Get-DeliveryOptimizationInfo returns it
    function Get-TestFile {
        param([string]$Id = 'a', [string]$Status = 'Downloading', [long]$Bytes = 0, [long]$Size = 100000)
        [pscustomobject]@{ FileId = $Id; Status = $Status; Size = $Size; Downloaded = $Bytes }
    }

    # One read of Windows Update, a number of seconds after the one before, turned into an item
    function Read-TestUpdate {
        param([object[]]$Files = @(), [double]$After = 1)
        $script:now = $script:now.AddSeconds($After)
        ConvertTo-WindowsUpdateProgressItem -Info ([pscustomobject]@{ Files = $Files }) -Memory $memory -Now $script:now
    }
}

Describe 'Get-DeliveryOptimizationInfo' {
    BeforeEach {
        # Not a Mock: the command doesn't exist on every PC that runs the tests
        function Get-DeliveryOptimizationStatus {
            [CmdletBinding()]
            param()
            $script:list
        }
        $script:list = @(
            [pscustomobject]@{ FileId = 'a'; PredefinedCallerApplication = 'WU Client Download'; Status = 'Downloading'; FileSize = [uint64]500; TotalBytesDownloaded = [uint64]100 }
            [pscustomobject]@{ FileId = 'b'; PredefinedCallerApplication = 'Microsoft Office Click-to-Run'; Status = 'Caching'; FileSize = [uint64]50; TotalBytesDownloaded = [uint64]50 }
        )
    }

    It 'only returns the files of Windows Update, as plain values' {
        (Get-DeliveryOptimizationInfo).Drive | Should -Be $env:SystemDrive
        $files = (Get-DeliveryOptimizationInfo).Files
        $files | Should -HaveCount 1
        $files[0].FileId | Should -Be 'a'
        $files[0].Status | Should -BeOfType [string]
        $files[0].Size | Should -Be 500
        $files[0].Downloaded | Should -BeOfType [long]
        $files[0].Downloaded | Should -Be 100
    }

    It 'returns an empty list when nothing is there' {
        $script:list = @()
        $info = Get-DeliveryOptimizationInfo
        $info | Should -HaveCount 1
        $info.Files.Count | Should -Be 0
    }

    It 'throws when the command is not on this PC' {
        # In the real pool: inside a test the error always stops the function, there it
        # would only be printed
        $pool = New-PollerPool -Size 1
        try {
            $shell = [powershell]::Create()
            $shell.RunspacePool = $pool
            $null = $shell.AddScript('Set-Alias -Scope Global -Name Get-DeliveryOptimizationStatus -Value Get-CommandThatIsMissing').Invoke()
            $shell.Dispose()
            $job = Start-PollerJob -Pool $pool -Command 'Get-DeliveryOptimizationInfo' -Parameters @{}
            { Receive-PollerJob -Job $job } | Should -Throw '*Get-CommandThatIsMissing*'
        }
        finally { $pool.Dispose() }
    }

    It 'tries again when Windows fails for a moment' {
        $script:tries = 0
        function Get-DeliveryOptimizationStatus {
            [CmdletBinding()]
            param()
            $script:tries++
            if ($script:tries -lt 3) { Write-Error 'failed' }
            $script:list
        }
        Mock Start-Sleep { }
        (Get-DeliveryOptimizationInfo).Files | Should -HaveCount 1
        $script:tries | Should -Be 3
    }

    It 'throws when Windows gives an error' {
        function Get-DeliveryOptimizationStatus { [CmdletBinding()] param() Write-Error 'service is off' }
        { Get-DeliveryOptimizationInfo } | Should -Throw '*service is off*'
    }
}

Describe 'ConvertTo-WindowsUpdateProgressItem' {
    BeforeEach {
        $script:now = [datetime]'2026-12-26T12:00:00'
        $memory = @{}
    }

    Context 'counting the bytes' {
        It 'returns nothing without files' {
            Read-TestUpdate | Should -BeNullOrEmpty
            Read-TestUpdate | Should -BeNullOrEmpty
        }

        It 'adds the files together, without a total' {
            $null = Read-TestUpdate
            $item = Read-TestUpdate -Files (Get-TestFile a -Bytes 100), (Get-TestFile b -Bytes 50)
            $item | Should -HaveCount 1
            $item.Id | Should -Be 'WindowsUpdate'
            $item.Source | Should -Be 'WindowsUpdate'
            $item.Name | Should -Be 'Windows Update'
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 150
            $item.BytesTotal | Should -BeNullOrEmpty
            $item.Percent | Should -BeNullOrEmpty
            $item.IsDone | Should -BeFalse
            (Read-TestUpdate -Files (Get-TestFile a -Bytes 300), (Get-TestFile b -Bytes 50)).BytesDone | Should -Be 350
        }

        It 'keeps the bytes of a file that drops out of the list' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Status Complete -Bytes 100), (Get-TestFile b -Bytes 10)
            (Read-TestUpdate -Files (Get-TestFile b -Bytes 20)).BytesDone | Should -Be 120
        }

        It 'counts a file again that starts over (<Name>)' -ForEach @(
            @{ Name = 'at 0'; Bytes = 0, 40; Expected = 140 }
            @{ Name = 'a bit further'; Bytes = 30, 40; Expected = 140 }
        ) {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Bytes 100)
            foreach ($b in $Bytes) { $item = Read-TestUpdate -Files (Get-TestFile a -Bytes $b) }
            $item.BytesDone | Should -Be $Expected
        }

        It 'does not count a file twice when Windows says 0 bytes for a moment (<_>)' -ForEach 'Downloading', 'Complete', 'Caching' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Bytes 100)
            foreach ($b in 100, 0, 100, 0, 0, 110) { $item = Read-TestUpdate -Files (Get-TestFile a -Status $_ -Bytes $b) }
            $item.BytesDone | Should -Be 110
        }

        It 'does not count an old file when the first read says 0 bytes for it (<_>)' -ForEach 'Complete', 'Caching' {
            Read-TestUpdate -Files (Get-TestFile old -Status $_ -Bytes 0) | Should -BeNullOrEmpty
            Read-TestUpdate -Files (Get-TestFile old -Status $_ -Bytes 0) | Should -BeNullOrEmpty
            Read-TestUpdate -Files (Get-TestFile old -Status $_ -Bytes 5000) | Should -BeNullOrEmpty
            # From here it is a normal file
            (Read-TestUpdate -Files (Get-TestFile old -Bytes 5100)).BytesDone | Should -Be 100
        }

        It 'counts a file again that comes back with the same size after a while' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Status Complete -Bytes 100)
            $null = Read-TestUpdate -After 31
            (Read-TestUpdate -Files (Get-TestFile a -Status Complete -Bytes 100)).BytesDone | Should -Be 200
        }

        It 'does not count a file twice that was missing in one read' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Bytes 100)
            $null = Read-TestUpdate
            (Read-TestUpdate -Files (Get-TestFile a -Bytes 110)).BytesDone | Should -Be 110
        }

        It 'goes on with a file that was Caching and downloads more' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Status Caching -Bytes 0)
            $null = Read-TestUpdate -Files (Get-TestFile a -Bytes 100)
            $null = Read-TestUpdate -Files (Get-TestFile a -Status Caching -Bytes 120)
            (Read-TestUpdate -Files (Get-TestFile a -Bytes 150)).BytesDone | Should -Be 150
        }
    }

    Context 'old files' {
        It 'does not show files that were finished before the agent started (<_>)' -ForEach 'Complete', 'Caching' {
            Read-TestUpdate -Files (Get-TestFile a -Status $_ -Bytes 100) | Should -BeNullOrEmpty
            Read-TestUpdate -Files (Get-TestFile a -Status $_ -Bytes 100) | Should -BeNullOrEmpty
        }

        It 'does not count them with a new update' {
            $null = Read-TestUpdate -Files (Get-TestFile old -Status Caching -Bytes 5000)
            (Read-TestUpdate -Files (Get-TestFile old -Status Caching -Bytes 5000), (Get-TestFile a -Bytes 10)).BytesDone | Should -Be 10
        }

        It 'does not count old files that Windows shows again' {
            $null = Read-TestUpdate
            Read-TestUpdate -Files (Get-TestFile old -Status Caching -Bytes 5000) | Should -BeNullOrEmpty
        }

        It 'shows what an update already has when the agent starts halfway, without a false speed' {
            $item = Read-TestUpdate -Files (Get-TestFile a -Bytes 5000)
            $item.BytesDone | Should -Be 5000
            $item.Speed | Should -Be 0
            $item = Read-TestUpdate -Files (Get-TestFile a -Bytes 5100)
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 5100
            $item.Speed | Should -Be 100
        }
    }

    Context 'speed' {
        It 'is the average of the last 10 seconds' {
            $null = Read-TestUpdate
            foreach ($i in 1..20) { $item = Read-TestUpdate -Files (Get-TestFile a -Bytes ($i * 1000)) }
            $item.Speed | Should -Be 1000
            foreach ($i in 1..5) { $item = Read-TestUpdate -Files (Get-TestFile a -Bytes 20000) }
            $item.Speed | Should -Be 500
        }

        It 'stays Downloading while Windows skips a few updates of its numbers' {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Bytes 1000)
            foreach ($i in 1..8) { $item = Read-TestUpdate -Files (Get-TestFile a -Bytes 1000) }
            $item.Status | Should -Be 'Downloading'
        }

        It 'does not fail on two reads at the same time' {
            $null = Read-TestUpdate
            (Read-TestUpdate -Files (Get-TestFile a -Bytes 100) -After 0).Speed | Should -Be 0
        }
    }

    Context 'waiting and done' {
        BeforeEach {
            $null = Read-TestUpdate
            $null = Read-TestUpdate -Files (Get-TestFile a -Status Complete -Bytes 100)
        }

        It 'waits between two files' {
            $item = Read-TestUpdate -After 131
            $item.Status | Should -Be 'Waiting'
            $item.Speed | Should -Be 0
            $item = Read-TestUpdate -Files (Get-TestFile b -Bytes 50)
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 150
        }

        It 'is done after 3 minutes without new bytes, and stays done' {
            (Read-TestUpdate -After 179).Status | Should -Be 'Waiting'
            $item = Read-TestUpdate
            $item.Status | Should -Be 'Done'
            $item.IsDone | Should -BeTrue
            $item.BytesDone | Should -Be 100
            (Read-TestUpdate -After 3600).Status | Should -Be 'Done'
        }

        It 'is not done while a file is unfinished (<Name>)' -ForEach @(
            @{ Name = 'paused'; File = @{ Status = 'Paused'; Bytes = 0 } }
            @{ Name = 'no connection'; File = @{ Status = 'Downloading'; Bytes = 0 } }
            @{ Name = 'Complete, but not started yet'; File = @{ Status = 'Complete'; Bytes = 0 } }
        ) {
            $null = Read-TestUpdate -After 170 -Files (Get-TestFile b @File)
            (Read-TestUpdate -After 170 -Files (Get-TestFile b @File)).Status | Should -Be 'Waiting'
        }

        It 'is done with finished files that stay in the list' {
            $caching = Get-TestFile a -Status Caching -Bytes 100
            $null = Read-TestUpdate -Files $caching
            (Read-TestUpdate -Files $caching -After 180).Status | Should -Be 'Done'
        }

        It 'starts at 0 again with the next update' {
            $null = Read-TestUpdate -After 200
            $item = Read-TestUpdate -Files (Get-TestFile c -Bytes 30)
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 30
            $item.Speed | Should -Be 30
        }

        It 'is still done in time when the clock is set back' {
            $null = Read-TestUpdate -After -3600
            (Read-TestUpdate -After 100).Status | Should -Be 'Waiting'
            (Read-TestUpdate -After 100).Status | Should -Be 'Done'
        }
    }

    It 'forgets an update that never downloaded anything' {
        $null = Read-TestUpdate
        (Read-TestUpdate -Files (Get-TestFile a -Status Paused)).Status | Should -Be 'Waiting'
        Read-TestUpdate -After 200 | Should -BeNullOrEmpty
    }
}

Describe 'New-WindowsUpdateAdapter' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:files = @()
        $script:ready = $true
        $script:failure = $null
        # The adapter keeps the functions themselves, so a Mock would not be used
        function New-PollerPool {
            param($Size)
            $script:calls.Add("open $Size")
            [pscustomobject]@{} |
                Add-Member -PassThru ScriptMethod Dispose { $script:calls.Add('dispose pool') } |
                Add-Member -PassThru ScriptMethod BeginClose { $script:calls.Add('leave pool') }
        }
        function Start-PollerJob {
            param($Pool, $Command, $Parameters)
            $script:calls.Add("start $Command")
            $handle = [pscustomobject]@{} | Add-Member -PassThru ScriptProperty IsCompleted { $script:ready }
            $shell = [pscustomobject]@{} |
                Add-Member -PassThru ScriptMethod BeginStop { $script:calls.Add('stop read') } |
                Add-Member -PassThru ScriptMethod Dispose { $script:calls.Add('dispose read') }
            @{ Handle = $handle; Shell = $shell }
        }
        function Receive-PollerJob {
            param($Job)
            if ($script:failure) { throw $script:failure }
            [pscustomobject]@{ Files = $script:files }
        }
        function Get-TestLog {
            if (Test-Path $script:ProgressRecordLogFolder) {
                Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content
            }
        }
        $adapter = New-WindowsUpdateAdapter
    }

    It 'follows the contract and has no buttons' {
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        $adapter.Name | Should -Be 'WindowsUpdate'
        $adapter.Supports | Should -HaveCount 0
    }

    It 'opens nothing until it is used' {
        $script:calls | Should -HaveCount 0
        { & $adapter.Close } | Should -Not -Throw
    }

    It 'shows the last answer and starts the next read' {
        & $adapter.GetProgress | Should -BeNullOrEmpty
        & $adapter.GetProgress | Should -BeNullOrEmpty
        $script:files = @(Get-TestFile a -Bytes 100)
        $item = & $adapter.GetProgress
        $item.Source | Should -Be $adapter.Name
        $item.BytesDone | Should -Be 100
        $script:calls | Should -Be @('open 1', 'start Get-DeliveryOptimizationInfo', 'start Get-DeliveryOptimizationInfo', 'start Get-DeliveryOptimizationInfo')
    }

    It 'does not wait for a slow read, asks nothing twice and keeps showing the last answer' {
        $null = & $adapter.GetProgress
        $script:files = @(Get-TestFile a -Bytes 100)
        $null = & $adapter.GetProgress
        $script:ready = $false
        $before = $script:calls.Count
        (& $adapter.GetProgress).BytesDone | Should -Be 100
        (& $adapter.GetProgress).BytesDone | Should -Be 100
        $script:calls | Should -HaveCount $before
    }

    It 'logs a failing read once, tries again and says when it works' {
        $script:failure = 'service is off'
        foreach ($i in 1..6) { & $adapter.GetProgress 3>$null | Should -BeNullOrEmpty }
        @(Get-TestLog) | Should -HaveCount 1
        @(Get-TestLog)[0] | Should -Match "\[Error\] \[Adapter WindowsUpdate\] Windows Update can't be read: service is off"
        $script:failure = $null
        foreach ($i in 1..3) { $null = & $adapter.GetProgress }
        @(Get-TestLog) | Should -HaveCount 2
        @(Get-TestLog)[1] | Should -Match 'can be read again'
    }

    It 'shows nothing any more when the last answer is too old, and logs that once' {
        $adapter = New-WindowsUpdateAdapter -TooOldSeconds 1
        $null = & $adapter.GetProgress
        $script:files = @(Get-TestFile a -Bytes 100)
        (& $adapter.GetProgress).BytesDone | Should -Be 100
        $script:ready = $false
        foreach ($i in 1..3) { Start-Sleep -Milliseconds 500; $item = & $adapter.GetProgress 3>$null }
        foreach ($i in 1..3) { & $adapter.GetProgress 3>$null | Should -BeNullOrEmpty }
        @(Get-TestLog) | Should -HaveCount 1
        @(Get-TestLog)[0] | Should -Match 'gave no answer for 1 seconds'
        $script:ready = $true
        (& $adapter.GetProgress).BytesDone | Should -Be 100
    }

    It 'has not read anything before the first answer, and after an error until the next answer' {
        $null = & $adapter.GetProgress
        & $adapter.IsRead | Should -BeFalse
        $null = & $adapter.GetProgress
        & $adapter.IsRead | Should -BeTrue
        $script:failure = 'service is off'
        $null = & $adapter.GetProgress 3>$null
        & $adapter.IsRead | Should -BeFalse
        # The answer is not ready yet
        $script:failure = $null
        $script:ready = $false
        $null = & $adapter.GetProgress
        & $adapter.IsRead | Should -BeFalse
        $script:ready = $true
        $null = & $adapter.GetProgress
        & $adapter.IsRead | Should -BeTrue
    }

    It 'closes the pool, once' {
        $null = & $adapter.GetProgress
        & $adapter.Close
        & $adapter.Close
        $script:calls | Select-Object -Skip 2 | Should -Be @('dispose read', 'dispose pool')
    }

    It 'stops a read that still runs, and does not wait for it longer than a second' {
        $null = & $adapter.GetProgress
        $script:ready = $false
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        & $adapter.Close
        $stopwatch.Elapsed.TotalSeconds | Should -BeLessThan 3
        $script:calls | Select-Object -Skip 2 | Should -Be @('stop read', 'leave pool')
    }

    It 'gives every adapter its own memory' {
        $other = New-WindowsUpdateAdapter
        $null = & $adapter.GetProgress
        $script:files = @(Get-TestFile a -Bytes 100)
        $null = & $adapter.GetProgress
        & $other.GetProgress | Should -BeNullOrEmpty
    }
}

Describe 'New-WindowsUpdateAdapter for another PC' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        function New-PollerPool { throw 'must not read this PC' }
        $pc = 'PC-A'
        $latest = @{ Data = $null; Time = $null }
        $adapter = New-WindowsUpdateAdapter -Latest $latest -ComputerName $pc
        function Get-TestLog {
            Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content
        }
    }

    It 'follows the contract, without buttons and without something to close' {
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        $adapter.Supports | Should -HaveCount 0
        $adapter.Keys | Should -Not -Contain 'Close'
    }

    It 'only uses the answers it is given, each one once' {
        & $adapter.GetProgress | Should -BeNullOrEmpty
        $latest.Data = [pscustomobject]@{ Files = @(Get-TestFile a -Bytes 100) }
        $latest.Time = Get-Date
        foreach ($i in 1..3) { (& $adapter.GetProgress).BytesDone | Should -Be 100 }
        $latest.Data = [pscustomobject]@{ Files = @(Get-TestFile a -Bytes 250) }
        $latest.Time = $latest.Time.AddSeconds(3)
        (& $adapter.GetProgress).BytesDone | Should -Be 250
        @(Get-TestLog) | Should -HaveCount 0
    }

    It 'logs the name of the PC when the answers stop' {
        $adapter = New-WindowsUpdateAdapter -Latest $latest -ComputerName $pc -TooOldSeconds 1
        $latest.Data = [pscustomobject]@{ Files = @(Get-TestFile a -Bytes 100) }
        $latest.Time = Get-Date
        foreach ($i in 1..4) { $item = & $adapter.GetProgress 3>$null; Start-Sleep -Milliseconds 500 }
        $item | Should -BeNullOrEmpty
        @(Get-TestLog) | Should -HaveCount 1
        @(Get-TestLog)[0] | Should -Match '\[Adapter WindowsUpdate on PC-A\] Windows Update gave no answer'
    }

    It 'logs nothing when the PC was off for a while' {
        $adapter = New-WindowsUpdateAdapter -Latest $latest -ComputerName $pc -TooOldSeconds 1
        $null = & $adapter.GetProgress
        Start-Sleep -Milliseconds 1200
        $null = & $adapter.GetProgress
        @(Get-TestLog) | Should -HaveCount 0
    }
}

Describe 'the background read' {
    It 'runs the real function in the pool' {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        # Stands in for the Windows command inside the pool
        function Get-DeliveryOptimizationInfo { [pscustomobject]@{ Files = @([pscustomobject]@{ FileId = 'a'; Status = 'Downloading'; Size = 500; Downloaded = 100 }) } }
        $adapter = New-WindowsUpdateAdapter
        try {
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            do {
                $item = & $adapter.GetProgress
                Start-Sleep -Milliseconds 20
            } until ($item -or $stopwatch.Elapsed.TotalSeconds -gt 30)
            $item.BytesDone | Should -Be 100
        }
        finally { & $adapter.Close }
    }
}
