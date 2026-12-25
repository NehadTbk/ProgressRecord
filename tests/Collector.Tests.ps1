[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $srcFolder = "$PSScriptRoot\..\src\ProgressRecord\Private"
    . "$srcFolder\Logging\Write-ProgressRecordLog.ps1"
    . "$srcFolder\Logging\Clear-ProgressRecordLog.ps1"
    . "$srcFolder\Logging\Invoke-Safely.ps1"
    . "$srcFolder\Collector\New-Collector.ps1"
    . "$srcFolder\Collector\Get-NetworkBytesPerSecond.ps1"
    . "$srcFolder\Collector\Get-DiskWriteBytesPerSecond.ps1"
    . "$srcFolder\Collector\Add-CollectorSample.ps1"
    . "$srcFolder\Collector\Update-Collector.ps1"
    . "$srcFolder\Collector\Add-DownloadSample.ps1"
    . "$srcFolder\Collector\Get-TimeLeft.ps1"

    # A collector without a real CimSession: every CIM call is mocked in the tests
    function Get-TestCollector {
        Mock New-CimSession { 'fake session' }
        New-Collector
    }

    # Fake CIM answers: network adapters and the disk total, in bytes per second
    function Use-FakeCim {
        param(
            [hashtable]$Adapters = @{ 'Intel[R] Ethernet Controller I225-V' = 0 },
            [double]$DiskBytes = 0
        )
        $script:fakeAdapters = foreach ($name in $Adapters.Keys) {
            [pscustomobject]@{ Name = $name; BytesReceivedPersec = $Adapters[$name] }
        }
        $script:fakeDisk = [pscustomobject]@{ Name = '_Total'; DiskWriteBytesPersec = $DiskBytes }
        Mock Get-CimInstance { $script:fakeAdapters } -ParameterFilter { $ClassName -eq 'Win32_PerfFormattedData_Tcpip_NetworkInterface' }
        Mock Get-CimInstance { $script:fakeDisk } -ParameterFilter { $ClassName -eq 'Win32_PerfFormattedData_PerfDisk_PhysicalDisk' }
    }
}

Describe 'New-Collector' {
    It 'opens one session and starts empty' {
        $collector = Get-TestCollector
        $collector.Session | Should -Be 'fake session'
        $collector.OwnsSession | Should -BeTrue
        $collector.Buffer.Count | Should -Be 0
        $collector.Peak | Should -Be 0
        Should -Invoke New-CimSession -Times 1 -Exactly
    }

    It 'leaves out Hyper-V, VPN, loopback, isatap and Teredo adapters by default' {
        $collector = Get-TestCollector
        $collector.ExcludeAdapter | Should -Contain '*Hyper-V Virtual*'
        $collector.ExcludeAdapter | Should -Contain '*VPN*'
        $collector.ExcludeAdapter | Should -Contain '*Loopback*'
        $collector.ExcludeAdapter | Should -Contain '*isatap*'
        $collector.ExcludeAdapter | Should -Contain '*Teredo*'
    }
}

Describe 'Add-CollectorSample' {
    It 'fills a collector without a session of its own' {
        Mock New-CimSession { throw 'no session needed' }
        $collector = New-Collector -NoSession
        Add-CollectorSample -Collector $collector -NetBytes 12500000 -DiskBytes 50MB
        $collector.Session | Should -BeNullOrEmpty
        $collector.OwnsSession | Should -BeFalse
        $collector.NetMbps | Should -Be 100
        $collector.DiskMBps | Should -Be 50
        $collector.Peak | Should -Be 100
        $collector.Buffer.Count | Should -Be 1
    }
}

Describe 'Update-Collector' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $collector = Get-TestCollector
    }

    It 'turns bytes per second into Mbps for the network' {
        Use-FakeCim -Adapters @{ 'Ethernet' = 12500000 }
        Update-Collector -Collector $collector
        $collector.NetMbps | Should -Be 100
    }

    It 'turns bytes per second into MB/s for the disk' {
        Use-FakeCim -DiskBytes (50MB)
        Update-Collector -Collector $collector
        $collector.DiskMBps | Should -Be 50
    }

    It 'adds up every real network adapter' {
        Use-FakeCim -Adapters @{ 'Ethernet' = 1250000; 'Wi-Fi' = 1250000 }
        Update-Collector -Collector $collector
        $collector.NetMbps | Should -Be 20
    }

    It 'leaves out adapters that would count traffic twice or carry none' {
        Use-FakeCim -Adapters @{
            'Ethernet'                         = 1250000
            'Hyper-V Virtual Ethernet Adapter' = 99999999
            'NordLynx Tunnel'                  = 99999999
            'OpenVPN Data Channel Offload'     = 99999999
            'Software Loopback Interface 1'    = 99999999
            'isatap.{1234}'                    = 99999999
            'Teredo Tunneling Pseudo-Interface' = 99999999
        }
        Update-Collector -Collector $collector
        $collector.NetMbps | Should -Be 10
    }

    It 'keeps at most 60 values and drops the oldest first' {
        foreach ($i in 1..65) {
            Use-FakeCim -Adapters @{ 'Ethernet' = $i * 125000 }
            Update-Collector -Collector $collector
        }
        $values = @($collector.Buffer)
        $values | Should -HaveCount 60
        $values[0] | Should -Be 6
        $values[-1] | Should -Be 65
    }

    It 'keeps the exact speed in the buffer' {
        Use-FakeCim -Adapters @{ 'Ethernet' = 500 }
        Update-Collector -Collector $collector
        $collector.NetMbps | Should -Be 0
        @($collector.Buffer)[-1] | Should -Be 0.004
    }

    It 'only raises the peak, never lowers it' {
        Use-FakeCim -Adapters @{ 'Ethernet' = 12500000 }
        Update-Collector -Collector $collector
        Use-FakeCim -Adapters @{ 'Ethernet' = 1250000 }
        Update-Collector -Collector $collector
        $collector.Peak | Should -Be 100
        $collector.NetMbps | Should -Be 10
    }

    It 'counts a failed read as 0 and logs it instead of throwing' {
        Mock Get-CimInstance { throw 'CIM is gone' }
        { Update-Collector -Collector $collector -WarningAction SilentlyContinue } | Should -Not -Throw
        $collector.NetMbps | Should -Be 0
        $collector.DiskMBps | Should -Be 0
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match '\[Error\] \[Collector network\] CIM is gone'
        $log | Should -Match '\[Error\] \[Collector disk\] CIM is gone'
    }
}

Describe 'Add-DownloadSample' {
    BeforeEach {
        $downloads = @{}
        $start = [datetime]'2026-12-25T12:00:00'
        function Get-TestDownload {
            param([string]$Id = 'a', [long]$Bytes = 0, [string]$Status = 'Downloading', [string]$Source = 'Bits')
            [pscustomobject]@{ Id = $Id; Source = $Source; Status = $Status; BytesDone = $Bytes }
        }
    }

    It 'keeps the bytes and the time of every running download' {
        Add-DownloadSample -Downloads $downloads -Items @((Get-TestDownload -Bytes 10), (Get-TestDownload -Id 'b' -Bytes 20)) -Time $start
        Add-DownloadSample -Downloads $downloads -Items @((Get-TestDownload -Bytes 15), (Get-TestDownload -Id 'b' -Bytes 40)) -Time $start.AddSeconds(1)
        $downloads['Bits|a'].Bytes | Should -Be @(10, 15)
        $downloads['Bits|b'].Bytes | Should -Be @(20, 40)
        $downloads['Bits|a'][1].Time | Should -Be $start.AddSeconds(1)
    }

    It 'keeps downloads with the same id from two sources apart' {
        Add-DownloadSample -Downloads $downloads -Items @((Get-TestDownload), (Get-TestDownload -Source 'Steam')) -Time $start
        $downloads.Keys | Sort-Object | Should -Be @('Bits|a', 'Steam|a')
    }

    It 'only keeps the last 30 seconds, whatever the interval' {
        foreach ($i in 0..20) {
            Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes $i) -Time $start.AddSeconds($i * 5)
        }
        $downloads['Bits|a'].Bytes | Should -Be @(14..20)
    }

    It 'skips a read it already has' {
        foreach ($i in 1..3) { Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes 10) -Time $start }
        $downloads['Bits|a'] | Should -HaveCount 1
    }

    It 'starts again when the download has fewer bytes than before' {
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes 500) -Time $start
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes 5) -Time $start.AddSeconds(1)
        $downloads['Bits|a'].Bytes | Should -Be @(5)
    }

    It 'starts again when the clock was set back' {
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes 10) -Time $start
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Bytes 20) -Time $start.AddHours(-1)
        $downloads['Bits|a'].Bytes | Should -Be @(20)
    }

    It 'forgets a download that is <_>' -ForEach 'Paused', 'Waiting', 'Done', 'Failed' {
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload) -Time $start
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload -Status $_) -Time $start.AddSeconds(1)
        $downloads.Count | Should -Be 0
    }

    It 'forgets a download that is gone' {
        Add-DownloadSample -Downloads $downloads -Items @(Get-TestDownload) -Time $start
        Add-DownloadSample -Downloads $downloads -Items @() -Time $start.AddSeconds(1)
        $downloads.Count | Should -Be 0
    }
}

Describe 'Get-TimeLeft' {
    BeforeAll {
        # One sample per interval, with the given number of bytes
        function Get-TestSampleList {
            param([long[]]$Bytes, [double]$Interval = 1)
            $start = [datetime]'2026-12-25T12:00:00'
            for ($i = 0; $i -lt $Bytes.Count; $i++) { @{ Time = $start.AddSeconds($i * $Interval); Bytes = $Bytes[$i] } }
        }
    }

    It 'divides the bytes left by the average speed' {
        # 1000 bytes in 2 seconds, first slow and then fast
        Get-TimeLeft -Samples (Get-TestSampleList -Bytes 0, 100, 1000) -BytesLeft 5000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'works for any interval between two reads' {
        Get-TimeLeft -Samples (Get-TestSampleList -Bytes 0, 1500, 3000 -Interval 3) -BytesLeft 5000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'returns nothing with <Name>' -ForEach @(
        @{ Name = 'no samples'; Bytes = @() }
        @{ Name = 'one sample'; Bytes = @(100) }
        @{ Name = 'no new bytes'; Bytes = @(100, 100, 100) }
    ) {
        Get-TimeLeft -Samples @(Get-TestSampleList -Bytes $Bytes) -BytesLeft 5000 | Should -BeNullOrEmpty
    }

    It 'returns nothing for a download that was not seen yet' {
        Get-TimeLeft -Samples $null -BytesLeft 5000 | Should -BeNullOrEmpty
    }

    It 'returns nothing for a time longer than a year instead of failing' {
        Get-TimeLeft -Samples (Get-TestSampleList -Bytes 0, 1) -BytesLeft ([long]::MaxValue) | Should -BeNullOrEmpty
    }

    It 'returns zero when nothing is left' {
        Get-TimeLeft -Samples (Get-TestSampleList -Bytes 0, 1) -BytesLeft 0 | Should -Be ([timespan]::Zero)
    }
}
