function ConvertTo-BitsProgressItem {
    <#
    .SYNOPSIS
        Turns one BITS job (from Get-BitsJobInfo) into a progress item.

    .DESCRIPTION
        - Job states become progress states:
            Transferring                Downloading
            Queued, TransientError      Waiting
            Connecting                  Waiting while nothing came in yet, else Downloading
            Suspended                   Paused
            Error                       Failed
            Transferred, Acknowledged   Done
          Cancelled jobs are skipped.
        - Finished jobs that the adapter never saw unfinished are skipped. Programs like
          Edge leave their own finished jobs behind, they are not ours to show.
        - BITS gives no speed, so the speed is the change in bytes since the last poll,
          divided by the time between the two polls.

        Returns nothing for a skipped job.

    .PARAMETER Job
        One job from Get-BitsJobInfo.

    .PARAMETER History
        The adapter's memory of earlier polls, per JobId: bytes, time, and whether the job
        was seen unfinished. Updated by this function.

    .PARAMETER Now
        The time of this poll.

    .EXAMPLE
        ConvertTo-BitsProgressItem -Job $job -History $history -Now (Get-Date)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Job,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$History,

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    $finished = $Job.State -in 'Transferred', 'Acknowledged'
    $previous = $History[$Job.JobId]

    if ($Job.State -eq 'Cancelled') {
        $History.Remove($Job.JobId)
        return
    }

    if ($finished -and -not ($previous -and $previous.SeenUnfinished)) {
        return
    }

    $status = switch ($Job.State) {
        'Transferring' { 'Downloading' }
        'Queued' { 'Waiting' }
        'TransientError' { 'Waiting' }
        'Connecting' { if ($Job.BytesTransferred -gt 0) { 'Downloading' } else { 'Waiting' } }
        'Suspended' { 'Paused' }
        'Error' { 'Failed' }
        'Transferred' { 'Done' }
        'Acknowledged' { 'Done' }
        default { 'Waiting' }
    }

    $speed = 0.0
    if ($status -eq 'Downloading' -and $previous) {
        $seconds = ($Now - $previous.Time).TotalSeconds
        if ($seconds -gt 0) {
            $speed = [math]::Max(0.0, ($Job.BytesTransferred - $previous.Bytes) / $seconds)
        }
    }

    $History[$Job.JobId] = @{
        Bytes          = $Job.BytesTransferred
        Time           = $Now
        SeenUnfinished = ($previous -and $previous.SeenUnfinished) -or -not $finished
    }

    $name = $Job.DisplayName
    if (-not $name -or $name -eq 'BITS Transfer') {
        $name = $Job.FileName
    }

    $item = @{
        Id        = $Job.JobId
        Source    = 'Bits'
        Status    = $status
        BytesDone = $Job.BytesTransferred
        Speed     = $speed
        IsDone    = $status -eq 'Done'
        Owner     = $Job.Owner
        Drive     = $Job.Drive
    }
    if ($name) { $item.Name = $name }
    if ($null -ne $Job.BytesTotal) { $item.BytesTotal = $Job.BytesTotal }

    New-ProgressItem @item
}
