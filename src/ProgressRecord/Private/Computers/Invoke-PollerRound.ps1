function Invoke-PollerRound {
    <#
    .SYNOPSIS
        Picks up the answers of the other PCs that are ready and starts the next reads.

    .DESCRIPTION
        The agent calls this every round. It never waits: a PC that hasn't answered yet is
        looked at again in the next round and gets no second question meanwhile. So one
        PC that hangs or is off never holds up the central PC or the others.

        For every other PC:

        1. Is its background work ready? A new connection is kept. A new sample goes to
           the collector and the BITS adapter of that PC, and its state is built again.
        2. Not ready after LateSeconds? That is logged once.
        3. Nothing running and is it time (IntervalSeconds)? The next read starts.

        A failure is logged when it starts and when it is over, not every round. A PC
        that could not be reached stays unread until it is connected again.

    .PARAMETER Poller
        The poller from New-ComputerPoller.

    .PARAMETER LateSeconds
        After how many seconds an answer counts as late.

    .PARAMETER DryRun
        Whether the agent runs in dry run mode, for the state.

    .EXAMPLE
        Invoke-PollerRound -Poller $poller
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Poller,

        [ValidateRange(1, 60)]
        [int]$LateSeconds = 3,

        [switch]$DryRun
    )

    foreach ($target in $Poller.Targets) {
        $computerSource = "Computer $($target.Name)"

        if ($target.Job -and $target.Job.Handle.IsCompleted) {
            $job = $target.Job
            $target.Job = $null
            try {
                $answer = Receive-PollerJob -Job $job
                if ($job.Command -eq 'Open-ComputerSession') {
                    $target.CimSession = $answer.CimSession
                    $target.PSSession = $answer.PSSession
                    $target.NextRead = [datetime]::MinValue
                    Write-ProgressRecordLog -Source $computerSource -Message 'Connected'
                }
                else {
                    Update-PollerTarget -Target $target -Sample $answer -DryRun:$DryRun
                }
            }
            catch {
                $what = if ($job.Command -eq 'Open-ComputerSession') { 'Could not connect' } else { 'Could not read' }
                Write-ProgressRecordLog -Level Error -Source $computerSource -Message "${what}: $($_.Exception.Message)"
            }
        }

        if ($target.Job) {
            if (-not $target.LateLogged -and ((Get-Date) - $target.JobStarted).TotalSeconds -gt $LateSeconds) {
                $target.LateLogged = $true
                $doing = if ($target.Job.Command -eq 'Open-ComputerSession') { 'connecting' } else { 'reading' }
                Write-ProgressRecordLog -Level Warning -Source $computerSource -Message "No answer after $LateSeconds seconds while $doing, still waiting"
            }
            continue
        }

        $now = Get-Date
        if ($target.CimSession -and $target.PSSession -and $now -ge $target.NextRead) {
            $target.Job = Start-PollerJob -Pool $Poller.Pool -Command 'Read-ComputerSample' -Parameters @{
                CimSession     = $target.CimSession
                PSSession      = $target.PSSession
                ExcludeAdapter = $target.Collector.ExcludeAdapter
            }
            $target.JobStarted = $now
            $target.LateLogged = $false
            # A quarter of a second early, otherwise a round that comes just too soon
            # would put the read off for a whole round
            $target.NextRead = $now.AddSeconds($target.IntervalSeconds).AddMilliseconds(-250)
        }
    }
}
