function Get-TimeLeft {
    <#
    .SYNOPSIS
        Works out how long a download still takes, from its own average speed of the last 30 seconds.

    .DESCRIPTION
        Time left = bytes left divided by the average speed of the download. That speed is
        the difference in bytes between the oldest and the newest sample, divided by the
        time between them. It holds for any interval between two reads and also when a round
        took longer than planned.

        An average smooths out the jumps in speed, so the time on the display doesn't
        jump around every second.

        Returns nothing when the time can't be worked out: fewer than two samples, no new
        bytes in the last 30 seconds, or the time would be longer than 365 days.

    .PARAMETER Samples
        The samples of this download from Add-DownloadSample, oldest first: hashtables with
        Time and Bytes.

    .PARAMETER BytesLeft
        Bytes still to download.

    .EXAMPLE
        Get-TimeLeft -Samples $collector.Downloads["Bits|$id"] -BytesLeft 500MB
    #>
    [CmdletBinding()]
    [OutputType([timespan])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Samples,

        [Parameter(Mandatory)]
        [ValidateRange(0, [long]::MaxValue)]
        [long]$BytesLeft
    )

    $maxSeconds = 365 * 24 * 3600
    if ($BytesLeft -eq 0) {
        return [timespan]::Zero
    }
    if (@($Samples).Count -lt 2) {
        return
    }

    $bytes = $Samples[-1].Bytes - $Samples[0].Bytes
    $elapsed = ($Samples[-1].Time - $Samples[0].Time).TotalSeconds
    if ($bytes -le 0 -or $elapsed -le 0) {
        return
    }

    $seconds = [math]::Ceiling($BytesLeft / ($bytes / $elapsed))
    # A crawling download gives a time too long to be useful (and too long for a timespan)
    if ($seconds -gt $maxSeconds) {
        return
    }
    [timespan]::FromSeconds($seconds)
}
