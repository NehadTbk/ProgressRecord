function Add-CollectorSample {
    <#
    .SYNOPSIS
        Adds one measured network and disk speed to a collector.

    .DESCRIPTION
        Turns the network speed into Mbps (megabits per second) and the disk speed into
        MB/s (1 MB = 1024 x 1024 bytes, like Task Manager), adds the network speed to the
        buffer of the last 60 samples with its time in Times (the oldest drop off), and
        raises Peak when it is higher.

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

    $bufferSize = 60

    # The buffer keeps the exact speed, so a very slow download still gives a time left.
    # Only the values that are shown are rounded.
    $exactMbps = $NetBytes * 8 / 1e6
    $netMbps = [math]::Round($exactMbps, 2)

    $Collector.NetMbps = $netMbps
    $Collector.DiskMBps = [math]::Round($DiskBytes / 1MB, 2)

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
