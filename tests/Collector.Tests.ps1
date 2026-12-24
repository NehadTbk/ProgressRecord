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
        $collector.Times.Count | Should -Be 1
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

    It 'keeps the exact speed and its time in the buffer, so a trickle still counts' {
        Use-FakeCim -Adapters @{ 'Ethernet' = 500 }
        Update-Collector -Collector $collector
        $collector.NetMbps | Should -Be 0
        @($collector.Buffer)[-1] | Should -Be 0.004
        $collector.Times.Count | Should -Be 1
        Get-TimeLeft -Collector $collector -BytesLeft 5000 | Should -Be ([timespan]::FromSeconds(10))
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

Describe 'Get-TimeLeft' {
    BeforeEach {
        $collector = Get-TestCollector
    }

    It 'divides the bytes left by the average speed' {
        # 80 Mbps is 10 000 000 bytes per second
        foreach ($i in 1..30) { $collector.Buffer.Enqueue(80) }
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'only uses the last 30 values' {
        foreach ($i in 1..30) { $collector.Buffer.Enqueue(1) }
        foreach ($i in 1..30) { $collector.Buffer.Enqueue(80) }
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'works with fewer than 30 values' {
        $collector.Buffer.Enqueue(40)
        $collector.Buffer.Enqueue(120)
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'returns nothing when the speed is 0' {
        foreach ($i in 1..5) { $collector.Buffer.Enqueue(0) }
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -BeNullOrEmpty
    }

    It 'returns nothing when the buffer is empty' {
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -BeNullOrEmpty
    }

    It 'averages the samples of the last 30 seconds, whatever the interval' {
        # One sample every 5 seconds: 24 old ones at 8 Mbps, then the last 30 seconds at 80 Mbps
        $start = [datetime]'2026-12-19T12:00:00'
        foreach ($i in 0..29) {
            $collector.Buffer.Enqueue($(if ($i -lt 24) { 8 } else { 80 }))
            $collector.Times.Enqueue($start.AddSeconds($i * 5))
        }
        Get-TimeLeft -Collector $collector -BytesLeft 100000000 | Should -Be ([timespan]::FromSeconds(10))
    }

    It 'returns nothing for a time longer than a year instead of failing' {
        $collector.Buffer.Enqueue(0.000001)
        Get-TimeLeft -Collector $collector -BytesLeft ([long]::MaxValue) | Should -BeNullOrEmpty
    }

    It 'returns zero when nothing is left' {
        $collector.Buffer.Enqueue(80)
        Get-TimeLeft -Collector $collector -BytesLeft 0 | Should -Be ([timespan]::Zero)
    }
}
