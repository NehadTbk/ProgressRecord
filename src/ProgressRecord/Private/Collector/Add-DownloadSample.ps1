function Add-DownloadSample {
    <#
    .SYNOPSIS
        Remembers how many bytes every running download has, for its time left.

    .DESCRIPTION
        Keeps the bytes of the last 30 seconds per download, with the time they were read.
        Get-TimeLeft works out the speed of the download itself from that. The network
        speed of the PC can't be used, because it also counts everything else that
        downloads there.

        - Only downloads that are Downloading are kept. After a pause it starts again,
          otherwise the time of the pause would count as a very slow download.
        - Fewer bytes than before means the download started over, so it starts again too.
          The same when the clock was set back, for example at the end of summer time.
        - A read with the same time as the last one is skipped. When another PC could not
          be read, its last answer is still there.
        - Downloads that are gone are forgotten.

    .PARAMETER Downloads
        The memory: the Downloads of a collector (New-Collector). Updated by this function.
        The key is the source and the id of the download, for example 'Bits|1f2e...'.

    .PARAMETER Items
        All progress items of the PC.

    .PARAMETER Time
        When the items were read.

    .EXAMPLE
        Add-DownloadSample -Downloads $collector.Downloads -Items $items -Time (Get-Date)
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Downloads,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Items,

        [Parameter(Mandatory)]
        [datetime]$Time
    )

    $windowSeconds = 30
    $running = @{}

    foreach ($item in $Items) {
        if ($item.Status -ne 'Downloading') { continue }
        $key = "$($item.Source)|$($item.Id)"
        $running[$key] = $true

        if (-not $Downloads.Contains($key)) {
            $Downloads[$key] = [System.Collections.Generic.List[object]]::new()
        }
        $samples = $Downloads[$key]

        if ($samples.Count -gt 0) {
            $last = $samples[-1]
            if ($Time -eq $last.Time) { continue }
            if ($Time -lt $last.Time -or $item.BytesDone -lt $last.Bytes) { $samples.Clear() }
        }
        $samples.Add(@{ Time = $Time; Bytes = [long]$item.BytesDone })
        while ($samples[0].Time -lt $Time.AddSeconds(-$windowSeconds)) {
            $samples.RemoveAt(0)
        }
    }

    foreach ($key in @($Downloads.Keys)) {
        if (-not $running.Contains($key)) { $Downloads.Remove($key) }
    }
}
