function Update-ComputerStatus {
    <#
    .SYNOPSIS
        Works out whether another PC is online, offline or lost, and logs when that changes.

    .DESCRIPTION
        - online   the PC answered
        - offline  no connection or no answer
        - lost     the PC stopped answering while its last answer showed an unfinished
                   download. It stays lost until the PC answers again, because only then
                   it is known what happened to the download. For a source without buttons
                   only a download that runs counts: Windows Update waits for minutes
                   after its last file, and then the PC is often restarted

        - off      the rule ShutdownWhenDone turned it off or put it to sleep

        A PC starts as offline, until its first answer.

        A PC that is not online keeps its last known downloads in its state, but without
        the old speeds, time left and buttons. Its Status in the state then says offline
        or lost instead of the status of the download.

    .PARAMETER Target
        The PC, one of the Targets of New-ComputerPoller.

    .PARAMETER Answered
        Whether the PC answered.

    .PARAMETER Reason
        Why it counts as not answered, for the log.

    .EXAMPLE
        Update-ComputerStatus -Target $target -Answered $false -Reason 'no answer for 10 seconds'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Target,

        [Parameter(Mandatory)]
        [bool]$Answered,

        [string]$Reason
    )

    $source = "Computer $($Target.Name)"
    $before = $Target.Status

    if ($Answered) {
        $Target.Status = 'online'
        # Whatever was wrong is over, so the same problem is logged again next time
        $Target.Logged.Clear()
        # It still answers for a few seconds after the command. A PC that stays on longer
        # refused it, and one that was off is on again
        if ($Target.TurnedOff -and ($before -ne 'online' -or ((Get-Date) - $Target.TurnedOff).TotalSeconds -gt 90)) { $Target.TurnedOff = $null }
        if ($before -ne 'online') {
            Write-ProgressRecordLog -Source $source -Message 'Online'
        }
        return
    }

    if ($before -eq 'online') {
        # Never kept for later: a cancel could then still happen an hour after the press. Before
        # the new status, because the end of a shutdown fills in TurnedOff
        while ($Target.ActionQueue.Count -gt 0) {
            $action = $Target.ActionQueue.Dequeue()
            $end = if ($action.Started) { 'got no answer, it may have worked' }
            else { "dropped, the PC doesn't answer" }
            if ($action.OnEnd) { & $action.OnEnd $(if ($action.Started) { 'Maybe' } else { 'Failed' }) }
            Write-ProgressRecordLog -Level Warning -Source $action.Source -Message "$($action.Action) $end" -Data $(if ($action.Id) { [ordered]@{ Id = $action.Id } })
        }

        $withButtons = @($Target.Adapters | Where-Object { @($_.Supports).Count -gt 0 } | ForEach-Object { $_.Name })
        $unfinished = @($Target.Items | Where-Object {
                $_.Status -eq 'Downloading' -or ($_.Status -in 'Waiting', 'Paused' -and $_.Source -in $withButtons)
            })
        $Target.Status = if ($Target.TurnedOff) { 'off' } elseif ($unfinished) { 'lost' } else { 'offline' }
        $message = if ($Target.TurnedOff) { 'Turned off' } elseif ($unfinished) { "Lost during a download: $Reason" } else { "Offline: $Reason" }
        Write-ProgressRecordLog -Level $(if ($Target.TurnedOff) { 'Info' } else { 'Warning' }) -Source $source -Message $message
    }

    if ($Target.State) {
        $Target.State.Status = $Target.Status
        $Target.State.NetMbps = 0.0
        $Target.State.DiskMBps = 0.0
        $Target.State.TimeLeft = $null
        $Target.State.Actions = @()
        foreach ($item in $Target.State.Items) { $item.Speed = 0 }
    }
}
