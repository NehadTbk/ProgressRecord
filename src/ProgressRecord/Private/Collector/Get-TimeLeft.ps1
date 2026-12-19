function Get-TimeLeft {
    <#
    .SYNOPSIS
        Works out how long a download still takes, from the average speed of the last 30 seconds.

    .DESCRIPTION
        Time left = bytes left divided by the average network speed of the last 30 values
        in the collector's buffer (fewer when the agent has run less than 30 seconds).
        An average smooths out the jumps in speed, so the time on the display doesn't
        jump around every second.

        Returns nothing when the time can't be worked out: the buffer is empty or the
        average speed is 0.

    .PARAMETER Collector
        The collector from New-Collector, filled by Update-Collector.

    .PARAMETER BytesLeft
        Bytes still to download.

    .EXAMPLE
        Get-TimeLeft -Collector $collector -BytesLeft 500MB
    #>
    [CmdletBinding()]
    [OutputType([timespan])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [Parameter(Mandatory)]
        [ValidateRange(0, [long]::MaxValue)]
        [long]$BytesLeft
    )

    $window = 30
    $values = @($Collector.Buffer)
    if ($values.Count -eq 0) {
        return
    }

    $recent = $values | Select-Object -Last $window
    $averageMbps = ($recent | Measure-Object -Average).Average
    if ($averageMbps -le 0) {
        return
    }

    $bytesPerSecond = $averageMbps * 1e6 / 8
    [timespan]::FromSeconds([math]::Ceiling($BytesLeft / $bytesPerSecond))
}
