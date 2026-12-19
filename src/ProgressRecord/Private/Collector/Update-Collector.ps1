function Update-Collector {
    <#
    .SYNOPSIS
        Takes one sample of the network and disk speed and adds it to the collector.

    .DESCRIPTION
        Called once per second by the agent loop.

        - Network speed: the sum of BytesReceivedPersec of every network adapter in
          Win32_PerfFormattedData_Tcpip_NetworkInterface, except the ones in
          ExcludeAdapter, in Mbps (megabits per second).
        - Disk speed: DiskWriteBytesPersec of the _Total instance of
          Win32_PerfFormattedData_PerfDisk_PhysicalDisk, in MB/s (megabytes per second,
          1 MB = 1024 x 1024 bytes, like Task Manager).

        The CIM classes are used instead of Get-Counter because counter names are
        translated on a Dutch Windows, class names are not.

        The exact network speed is added to the buffer of the last 60 samples, with the
        time of the sample in Times (the oldest drop off), and Peak is raised when it is
        higher. A failed read is logged through
        Invoke-Safely and counts as 0, so the agent keeps going.

    .PARAMETER Collector
        The collector from New-Collector.

    .EXAMPLE
        Update-Collector -Collector $collector
        $collector.NetMbps
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates the collector in memory, changes nothing on the system')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector
    )

    $bufferSize = 60
    $session = $Collector.Session
    $exclude = @($Collector.ExcludeAdapter)

    $netBytes = Invoke-Safely -Source 'Collector network' -Default 0 -ScriptBlock {
        $adapters = Get-CimInstance -CimSession $session -ClassName Win32_PerfFormattedData_Tcpip_NetworkInterface
        $total = 0.0
        foreach ($adapter in $adapters) {
            $skip = $false
            foreach ($pattern in $exclude) {
                if ($adapter.Name -like $pattern) { $skip = $true; break }
            }
            if (-not $skip) { $total += [double]$adapter.BytesReceivedPersec }
        }
        $total
    }

    $diskBytes = Invoke-Safely -Source 'Collector disk' -Default 0 -ScriptBlock {
        $disk = Get-CimInstance -CimSession $session -ClassName Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
        [double]($disk | Select-Object -First 1).DiskWriteBytesPersec
    }

    # The buffer keeps the exact speed, so a very slow download still gives a time left.
    # Only the values that are shown are rounded.
    $exactMbps = [double]$netBytes * 8 / 1e6
    $netMbps = [math]::Round($exactMbps, 2)
    $diskMBps = [math]::Round([double]$diskBytes / 1MB, 2)

    $Collector.NetMbps = $netMbps
    $Collector.DiskMBps = $diskMBps

    $Collector.Buffer.Enqueue($exactMbps)
    if ($Collector.Times) { $Collector.Times.Enqueue([datetime]::Now) }
    while ($Collector.Buffer.Count -gt $bufferSize) {
        [void]$Collector.Buffer.Dequeue()
    }
    while ($Collector.Times -and $Collector.Times.Count -gt $bufferSize) {
        [void]$Collector.Times.Dequeue()
    }

    if ($netMbps -gt $Collector.Peak) {
        $Collector.Peak = $netMbps
    }
}
