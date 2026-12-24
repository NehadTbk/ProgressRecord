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

    $session = $Collector.Session
    $exclude = @($Collector.ExcludeAdapter)

    $netBytes = Invoke-Safely -Source 'Collector network' -Default 0 -ScriptBlock {
        Get-NetworkBytesPerSecond -CimSession $session -ExcludeAdapter $exclude
    }
    $diskBytes = Invoke-Safely -Source 'Collector disk' -Default 0 -ScriptBlock {
        Get-DiskWriteBytesPerSecond -CimSession $session
    }

    Add-CollectorSample -Collector $Collector -NetBytes $netBytes -DiskBytes $diskBytes
}
