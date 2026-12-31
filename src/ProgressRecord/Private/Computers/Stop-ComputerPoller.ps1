function Stop-ComputerPoller {
    <#
    .SYNOPSIS
        Closes the connections to the other PCs and the pool.

    .DESCRIPTION
        Work that is still running is told to stop. Then the connections are closed in the
        background, also the ones of a connect that was ready but not picked up yet, so no
        sessions stay open on the other PCs. Both steps get WaitMilliseconds, for all PCs
        together.

        In between, the actions with OnStop are sent, so a rule can still undo what it did on
        another PC. All PCs together get ActionMilliseconds for that. The other actions that
        wait are dropped. When another action still runs on that PC, like the pause before a
        resume, it gets at most half of that time to finish first.

        Doesn't wait longer for a PC that doesn't answer, because Windows can keep trying
        for 4 minutes. Its connections are left to close by themselves.

    .PARAMETER Poller
        The poller from New-ComputerPoller.

    .PARAMETER WaitMilliseconds
        How long running work gets to stop, and then how long closing may take.

    .PARAMETER ActionMilliseconds
        How long the actions with OnStop may take.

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
        [int]$WaitMilliseconds = 1000,

        [ValidateRange(0, 60000)]
        [int]$ActionMilliseconds = 8000
    )

    function Wait-PollerJob([object[]]$Jobs, [int]$Milliseconds) {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        while (@($Jobs.Handle.IsCompleted) -contains $false -and $stopwatch.ElapsedMilliseconds -lt $Milliseconds) {
            Start-Sleep -Milliseconds 20
        }
    }

    function Write-ActionEnd([object]$Action, [object]$Answer) {
        $end = if (-not $Action.Started) { 'dropped, the agent stops' }
        elseif ($Answer.Done) { 'done' }
        elseif ($Answer.Error) { "failed: $($Answer.Error)" }
        else { 'got no answer before the agent stopped' }
        $level = if ($end -eq 'done') { 'Info' } else { 'Warning' }
        $data = if ($Action.Id) { [ordered]@{ Id = $Action.Id } }
        Write-ProgressRecordLog -Level $level -Source $Action.Source -Message "$($Action.Action) $end" -Data $data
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

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    # Not all of the time, a PC that hangs would leave nothing for the others
    $first = @(foreach ($target in $Poller.Targets) {
            if ($target.Job.Action -and ($target.ActionQueue | Where-Object { $_.OnStop -and -not $_.Started })) { $target.Job }
        })
    Wait-PollerJob -Jobs $first -Milliseconds ($ActionMilliseconds / 2)

    $busy = $false
    $open = @(foreach ($target in $Poller.Targets) {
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
            $last = @()
            foreach ($action in $target.ActionQueue) {
                if ($action.OnStop -and -not $action.Started -and -not $readHangs -and $target.PSSession) { $last += $action }
                else { Write-ActionEnd -Action $action -Answer $actionAnswer }
            }
            $target.Job = $null
            $target.Abandoned = $null

            while ($target.ToClose.Count -gt 0) { $sessions.Add($target.ToClose.Dequeue()) }
            @{
                Old     = $sessions
                # Closing the connections of a read that hangs would hang as well
                Current = if (-not $readHangs) { @{ CimSession = $target.CimSession; PSSession = $target.PSSession } }
                Last    = $last
                Job     = $null
            }
            $target.CimSession = $null
            $target.PSSession = $null
        })

    # One by one per PC, because a PSSession does one thing at a time
    while ($waiting = @($open | Where-Object { $_.Last })) {
        foreach ($computer in $waiting) {
            $action = $computer.Last[0]
            if (-not $computer.Job) {
                $action.Started = $true
                try {
                    $computer.Job = Start-PollerJob -Pool $Poller.Pool -Command 'Invoke-ComputerAction' -Parameters @{
                        PSSession = $computer.Current.PSSession
                        Id        = $action.Id
                        Action    = $action.Action
                    }
                }
                catch {
                    Write-ActionEnd -Action $action -Answer @{ Error = $_.Exception.Message }
                    $computer.Last = @($computer.Last | Select-Object -Skip 1)
                    continue
                }
            }
            if ($computer.Job.Handle.IsCompleted) {
                $answer = try { Receive-PollerJob -Job $computer.Job } catch { @{ Error = $_.Exception.Message } }
                Write-ActionEnd -Action $action -Answer $answer
                $computer.Job = $null
                $computer.Last = @($computer.Last | Select-Object -Skip 1)
            }
            elseif ($stopwatch.ElapsedMilliseconds -ge $ActionMilliseconds) {
                foreach ($action in $computer.Last) { Write-ActionEnd -Action $action }
                $computer.Last = @()
                $computer.Current = $null
                $busy = $true
            }
        }
        Start-Sleep -Milliseconds 20
    }

    $closing = @(foreach ($sessions in @($open.Old) + @($open.Current)) {
            if ($sessions.CimSession -or $sessions.PSSession) {
                Start-PollerJob -Pool $Poller.Pool -Command 'Close-ComputerSession' -Parameters @{
                    CimSession = $sessions.CimSession
                    PSSession  = $sessions.PSSession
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
