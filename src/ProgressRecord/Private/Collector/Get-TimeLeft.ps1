function Get-TimeLeft {
    <#
    .SYNOPSIS
        Works out how long a download still takes, from the average speed of the last 30 seconds.

    .DESCRIPTION
        Time left = bytes left divided by the average network speed of the samples of the
        last 30 seconds, counted back from the newest sample. That holds for any
        Agent.LocalIntervalSeconds and also when a round took longer than planned.
        A collector without sample times (Times) uses the last 30 samples instead.

        An average smooths out the jumps in speed, so the time on the display doesn't
        jump around every second.

        Returns nothing when the time can't be worked out: the buffer is empty, the
        average speed is 0, or the time would be longer than 365 days.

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

    $windowSeconds = 30
    $maxSeconds = 365 * 24 * 3600
    $values = @($Collector.Buffer)
    if ($values.Count -eq 0) {
        return
    }

    $times = @($Collector.Times)
    $recent = if ($times.Count -eq $values.Count) {
        $from = $times[-1].AddSeconds(-$windowSeconds)
        for ($i = 0; $i -lt $values.Count; $i++) {
            if ($times[$i] -gt $from) { $values[$i] }
        }
    }
    else {
        $values | Select-Object -Last $windowSeconds
    }

    $averageMbps = (@($recent) | Measure-Object -Average).Average
    if ($averageMbps -le 0) {
        return
    }

    $seconds = [math]::Ceiling($BytesLeft / ($averageMbps * 1e6 / 8))
    # A crawling download gives a time too long to be useful (and too long for a timespan)
    if ($seconds -gt $maxSeconds) {
        return
    }
    [timespan]::FromSeconds($seconds)
}
