function Stop-ComputerPoller {
    <#
    .SYNOPSIS
        Closes the connections to the other PCs and the pool.

    .DESCRIPTION
        Work that is still running is told to stop. Then the connections are closed in the
        background, also the ones of a connect that was ready but not picked up yet, so no
        sessions stay open on the other PCs. Both steps get WaitMilliseconds, for all PCs
        together.

        Doesn't wait longer for a PC that doesn't answer, because Windows can keep trying
        for 4 minutes. Its connections are left to close by themselves.

    .PARAMETER Poller
        The poller from New-ComputerPoller.

    .PARAMETER WaitMilliseconds
        How long running work gets to stop, and then how long closing may take.

    .EXAMPLE
        Stop-ComputerPoller -Poller $poller
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only closes connections the agent opened itself, also in a dry run')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Poller,

        [ValidateRange(0, 60000)]
        [int]$WaitMilliseconds = 1000
    )

    function Wait-PollerJob([object[]]$Jobs, [int]$Milliseconds) {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        while (@($Jobs.Handle.IsCompleted) -contains $false -and $stopwatch.ElapsedMilliseconds -lt $Milliseconds) {
            Start-Sleep -Milliseconds 20
        }
    }

    if (-not $Poller.Pool) { return }

    # All of them first, so the PCs stop at the same time
    $running = @(foreach ($target in $Poller.Targets) {
            foreach ($job in $target.Job, $target.Abandoned) {
                if (-not $job) { continue }
                # Closing is what has to happen anyway and an action was asked for, so
                # those may finish
                if (-not $job.Handle.IsCompleted -and $job.Command -notin 'Close-ComputerSession', 'Invoke-ComputerAction') {
                    [void]$job.Shell.BeginStop($null, $null)
                }
                $job
            }
        })
    Wait-PollerJob -Jobs $running -Milliseconds $WaitMilliseconds

    $busy = $false
    $closing = @(foreach ($target in $Poller.Targets) {
            $sessions = [System.Collections.Generic.List[object]]::new()
            $readHangs = $false
            $actionAnswer = $null
            foreach ($job in $target.Job, $target.Abandoned) {
                if (-not $job) { continue }
                if (-not $job.Handle.IsCompleted) {
                    $busy = $true
                    # Work that was left behind has its own old connections
                    if ($job -eq $target.Job) { $readHangs = $true }
                    continue
                }
                if ($job.Sessions) { $sessions.Add($job.Sessions) }
                try {
                    $answer = Receive-PollerJob -Job $job
                    if ($job.Command -eq 'Open-ComputerSession') { $sessions.Add($answer) }
                    if ($job -eq $target.Job -and $job.Action) { $actionAnswer = $answer }
                }
                catch {
                    Write-Verbose "Work for $($target.Name) ended without an answer: $($_.Exception.Message)"
                }
            }
            foreach ($action in $target.ActionQueue) {
                $end = if (-not $action.Started) { 'dropped, the agent stops' }
                elseif ($actionAnswer.Done) { 'done' }
                elseif ($actionAnswer.Error) { "failed: $($actionAnswer.Error)" }
                else { 'got no answer before the agent stopped' }
                $level = if ($end -eq 'done') { 'Info' } else { 'Warning' }
                Write-ProgressRecordLog -Level $level -Source $action.Source -Message "$($action.Action) $end" -Data ([ordered]@{ Id = $action.Id })
            }
            $target.Job = $null
            $target.Abandoned = $null

            # Closing the connections of a read that hangs would hang as well
            if (-not $readHangs) {
                $sessions.Add(@{ CimSession = $target.CimSession; PSSession = $target.PSSession })
            }
            while ($target.ToClose.Count -gt 0) { $sessions.Add($target.ToClose.Dequeue()) }
            $target.CimSession = $null
            $target.PSSession = $null
            foreach ($open in $sessions) {
                if ($open.CimSession -or $open.PSSession) {
                    Start-PollerJob -Pool $Poller.Pool -Command 'Close-ComputerSession' -Parameters @{
                        CimSession = $open.CimSession
                        PSSession  = $open.PSSession
                    }
                }
            }
        })
    Wait-PollerJob -Jobs $closing -Milliseconds $WaitMilliseconds
    foreach ($job in $closing) {
        if (-not $job.Handle.IsCompleted) {
            $busy = $true
            continue
        }
        try { $null = Receive-PollerJob -Job $job }
        catch { Write-Verbose "Closing a connection failed: $($_.Exception.Message)" }
    }

    if ($busy) { [void]$Poller.Pool.BeginClose($null, $null) }
    else { $Poller.Pool.Dispose() }
}
