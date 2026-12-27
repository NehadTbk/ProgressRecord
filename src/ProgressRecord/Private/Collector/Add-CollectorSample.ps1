function Add-CollectorSample {
    <#
    .SYNOPSIS
        Adds one measured network and disk speed to a collector.

    .DESCRIPTION
        Turns the network speed into Mbps (megabits per second) and the disk speed into
        MB/s (1 MB = 1024 x 1024 bytes, like Task Manager), and raises Peak when the
        network speed is higher.

        The speeds are measured somewhere else: by Update-Collector for the central PC,
        in the background for the other PCs.

    .PARAMETER Collector
        The collector from New-Collector.

    .PARAMETER NetBytes
        Received bytes per second.

    .PARAMETER DiskBytes
        Written bytes per second.

    .EXAMPLE
        Add-CollectorSample -Collector $collector -NetBytes 12500000 -DiskBytes 1048576
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [Parameter(Mandatory)]
        [double]$NetBytes,

        [Parameter(Mandatory)]
        [double]$DiskBytes
    )

    $netMbps = [math]::Round($NetBytes * 8 / 1e6, 2)

    $Collector.NetMbps = $netMbps
    $Collector.DiskMBps = [math]::Round($DiskBytes / 1MB, 2)

    if ($netMbps -gt $Collector.Peak) {
        $Collector.Peak = $netMbps
    }
}
