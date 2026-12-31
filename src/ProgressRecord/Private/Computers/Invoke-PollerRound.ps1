function Invoke-PollerRound {
    <#
    .SYNOPSIS
        Picks up the answers of the other PCs that are ready and starts the next reads.

    .DESCRIPTION
        The agent calls this every round. It never waits: a PC that hasn't answered yet is
        looked at again in the next round and gets no second question meanwhile. So one
        PC that hangs or is off never holds up the central PC or the others.

        For every other PC:

        1. Old connections are closed, one at a time.
        2. Is its background work ready? A new connection is kept. A new sample goes to
           the collector and the adapters of that PC, and its state is built again.
        3. Not ready after LateSeconds? That is logged once. After 10 seconds the PC counts
           as offline or lost, and the read is stopped and left behind, so a new
           connection can be tried. The first read after connecting gets 30 seconds,
           because Windows can need 8 seconds to load its speed counters. Connecting gets
           60 seconds, because it can take 40 seconds before Windows says why it failed.
        4. Nothing running? A PC without a good connection is connected again, at most
           every 30 seconds. Otherwise a button press that waits goes first
           (Invoke-ComputerAction), and right after it the PC is read, so the display
           shows the result. Without one, the next read starts when it is time
           (IntervalSeconds). They never run together, because a PSSession does one
           thing at a time.

        A button press must be sent within 10 seconds, otherwise it is dropped: a cancel
        that comes much later is not what the user expects. It then gets 10 seconds to
        answer and is never tried again. When the PC goes offline or lost, the ones that
        still wait are dropped too (Update-ComputerStatus). The actions of the rules go
        through the same queue. They have no download, so no Id, and they can wait longer
        (WaitSeconds), for example until the slow first read after connecting is done. One with a
        Blocker is asked right before it is sent whether it must still happen, because the last
        read can show something new.

        After a refused login the next try is 15 minutes later, or as soon as the
        credential is saved again. Windows can lock an account after 10 wrong passwords in
        10 minutes, and that would lock out the user of that PC too.

        The log only gets changes: a PC that goes offline or comes back, and each reason
        it can't be connected once.

    .PARAMETER Poller
        The poller from New-ComputerPoller.

    .PARAMETER LateSeconds
        After how many seconds an answer counts as late.

    .EXAMPLE
        Invoke-PollerRound -Poller $poller
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Poller,

        [ValidateRange(1, 60)]
        [int]$LateSeconds = 3
    )

    $offlineSeconds = 10
    $firstReadSeconds = 30
    $connectSeconds = 60
    $refusedMinutes = 15

    foreach ($target in $Poller.Targets) {
        $computerSource = "Computer $($target.Name)"

        # Work that was left behind. Its connections can only be closed when it has ended
        if ($target.Abandoned -and $target.Abandoned.Handle.IsCompleted) {
            $old = $target.Abandoned
            $target.Abandoned = $null
            if ($old.Sessions) { $target.ToClose.Enqueue($old.Sessions) }
            try {
                $answer = Receive-PollerJob -Job $old
                # It did connect after all, but too late
                if ($old.Command -eq 'Open-ComputerSession' -and $answer.CimSession) { $target.ToClose.Enqueue($answer) }
            }
            catch {
                Write-Verbose "Old work for $($target.Name) ended without an answer: $($_.Exception.Message)"
            }
        }
        if (-not $target.Abandoned -and $target.ToClose.Count -gt 0) {
            $close = $target.ToClose.Dequeue()
            $target.Abandoned = Start-PollerJob -Pool $Poller.Pool -Command 'Close-ComputerSession' -Parameters @{
                CimSession = $close.CimSession
                PSSession  = $close.PSSession
            }
        }

        if ($target.Job.Action -and $target.Job.Handle.IsCompleted) {
            $job = $target.Job
            $target.Job = $null
            $answer = try { Receive-PollerJob -Job $job } catch { @{ Done = $false; Error = $_.Exception.Message; Broken = $true } }
            if ($answer.Broken) { $target.Broken = $true }
            $target.NextRead = [datetime]::MinValue
            # Not in the queue any more? Then it was too late, and that was logged already
            if ($target.ActionQueue.Count -gt 0 -and $target.ActionQueue.Peek() -eq $job.Action) {
                $action = $target.ActionQueue.Dequeue()
                $data = if ($action.Id) { [ordered]@{ Id = $action.Id } }
                if ($action.OnEnd) { & $action.OnEnd $(if ($answer.Done) { 'Done' } elseif ($answer.Broken) { 'Maybe' } else { 'Failed' }) }
                if ($answer.Done) {
                    # The old state still offers the same button until the next read
                    if ($action.Id -and $target.State) { $target.State.Actions = @() }
                    $failedBefore = $null -ne $action.Failed -and $action.Failed.Contains($action.Action)
                    if ($failedBefore) { $action.Failed.Remove($action.Action) }
                    if ($failedBefore -or -not $action.Quiet) { Write-ProgressRecordLog -Source $action.Source -Message "$($action.Action) done" -Data $data }
                }
                elseif ($answer.Broken) {
                    # It can have worked just before the connection broke
                    Write-ProgressRecordLog -Level Warning -Source $action.Source -Message "$($action.Action) got no answer, it may have worked" -Data $data
                }
                elseif ($null -eq $action.Failed -or $action.Failed[$action.Action] -ne $answer.Error) {
                    if ($null -ne $action.Failed) { $action.Failed[$action.Action] = $answer.Error }
                    Write-ProgressRecordLog -Level Error -Source $action.Source -Message "$($action.Action) failed: $($answer.Error)" -Data $data
                }
            }
        }
        elseif ($target.Job -and $target.Job.Handle.IsCompleted) {
            $job = $target.Job
            $target.Job = $null
            $connecting = $job.Command -eq 'Open-ComputerSession'
            try {
                $answer = Receive-PollerJob -Job $job
                if (-not $connecting) {
                    Update-PollerTarget -Target $target -Sample $answer
                }
                elseif ($answer.Problem) {
                    # No error for a PC that the rule turned off
                    if ($target.Status -ne 'off' -and $target.Logged.Add($answer.Problem)) {
                        Write-ProgressRecordLog -Level Error -Source $computerSource -Message "Could not connect: $($answer.Message)"
                    }
                    if ($answer.Problem -eq 'LoginRefused') {
                        $target.LoginRefused = $true
                        $target.NextConnect = (Get-Date).AddMinutes($refusedMinutes)
                    }
                    Update-ComputerStatus -Target $target -Answered $false -Reason 'could not connect again'
                }
                else {
                    $target.CimSession = $answer.CimSession
                    $target.PSSession = $answer.PSSession
                    $target.NextRead = [datetime]::MinValue
                    $target.FirstRead = $true
                }
            }
            catch {
                $what = if ($connecting) { 'Could not connect' } else { 'Could not read' }
                # Work that was stopped was already logged as no answer
                if (-not $job.Stopping -and $target.Logged.Add($what)) {
                    Write-ProgressRecordLog -Level Error -Source $computerSource -Message "${what}: $($_.Exception.Message)"
                }
                $target.Broken = $true
                Update-ComputerStatus -Target $target -Answered $false -Reason $what.ToLowerInvariant()
            }
        }

        $now = Get-Date
        if ($target.Job) {
            $connecting = $target.Job.Command -eq 'Open-ComputerSession'
            $seconds = ($now - $target.JobStarted).TotalSeconds
            $firstRead = $target.FirstRead -and -not $target.Job.Action
            $limit = if ($connecting) { $connectSeconds }
            elseif ($firstRead) { $firstReadSeconds }
            else { $offlineSeconds }

            if ($target.Status -eq 'online' -and -not $target.LateLogged -and $seconds -gt $LateSeconds) {
                $target.LateLogged = $true
                $doing = if ($connecting) { 'connecting' }
                elseif ($target.Job.Action) { "sending $($target.Job.Action.Action)" }
                else { 'reading' }
                Write-ProgressRecordLog -Level Warning -Source $computerSource -Message "No answer after $LateSeconds seconds while $doing, still waiting"
            }
            # Also while it is connected again because one of its connections was gone
            if ($target.Status -eq 'online' -and $seconds -gt $offlineSeconds) {
                Update-ComputerStatus -Target $target -Answered $false -Reason "no answer for $offlineSeconds seconds"
            }
            if ($seconds -le $limit) { continue }

            if (($connecting -or $firstRead) -and $target.Logged.Add('NoAnswer')) {
                Write-ProgressRecordLog -Level Error -Source $computerSource -Message "Could not connect: no answer for $limit seconds"
            }

            if (-not $target.Job.Stopping) {
                $target.Job.Stopping = $true
                [void]$target.Job.Shell.BeginStop($null, $null)
            }
            # Only one at a time is left behind, so a PC never takes more than its two
            # runspaces. Until then this work is waited for
            if ($target.Abandoned) { continue }
            if (-not $connecting) {
                $target.Job.Sessions = @{ CimSession = $target.CimSession; PSSession = $target.PSSession }
                $target.CimSession = $null
                $target.PSSession = $null
            }
            $target.Abandoned = $target.Job
            $target.Job = $null
        }

        # All of them, because a button press can wait behind the action of a rule that has more
        # time. Every action goes round once, so the order stays the same. The rules also hold
        # this queue, so it can't be replaced by a new one
        for ($left = $target.ActionQueue.Count; $left -gt 0; $left--) {
            $action = $target.ActionQueue.Dequeue()
            $waitSeconds = if ($action.WaitSeconds) { $action.WaitSeconds } else { $offlineSeconds }
            $why = if ($action.Started) { '' }
            elseif (($now - $action.Time).TotalSeconds -gt $waitSeconds) { "it could not be sent within $waitSeconds seconds" }
            elseif ($action.Blocker) { & $action.Blocker }
            if (-not $why) {
                $target.ActionQueue.Enqueue($action)
                continue
            }
            if ($action.OnEnd) { & $action.OnEnd 'Failed' }
            Write-ProgressRecordLog -Level Warning -Source $action.Source -Message "$($action.Action) dropped, $why" -Data $(if ($action.Id) { [ordered]@{ Id = $action.Id } })
        }

        if ($target.LoginRefused) {
            $path = Get-ProgressRecordCredentialPath -ComputerName $target.Name
            if ([System.IO.File]::GetLastWriteTimeUtc($path) -ne $target.CredentialTime) {
                $target.LoginRefused = $false
                $target.NextConnect = $now
                # A new credential that is refused too must be logged again
                [void]$target.Logged.Remove('LoginRefused')
            }
        }

        $connected = $target.CimSession -and $target.PSSession
        if ((-not $connected -or $target.Broken) -and $now -ge $target.NextConnect) {
            try {
                Connect-PollerTarget -Pool $Poller.Pool -Target $target
            }
            catch {
                if ($target.Logged.Add('Credential')) {
                    Write-ProgressRecordLog -Level Error -Source $computerSource -Message $_.Exception.Message
                }
                Update-ComputerStatus -Target $target -Answered $false -Reason 'could not connect again'
            }
        }
        elseif ($connected -and -not $target.Broken -and $target.ActionQueue.Count -gt 0) {
            $action = $target.ActionQueue.Peek()
            $action.Started = $true
            $target.Job = Start-PollerJob -Pool $Poller.Pool -Command 'Invoke-ComputerAction' -Parameters @{
                PSSession = $target.PSSession
                Id        = $action.Id
                Action    = $action.Action
                Message   = [string]$action.Message
                Seconds   = $(if ($action.Seconds) { $action.Seconds } else { 60 })
                Users     = [string[]]@($action.Users | Where-Object { $_ })
            }
            $target.Job.Action = $action
            $target.JobStarted = $now
            $target.LateLogged = $false
        }
        elseif ($connected -and $now -ge $target.NextRead) {
            $target.Job = Start-PollerJob -Pool $Poller.Pool -Command 'Read-ComputerSample' -Parameters @{
                CimSession     = $target.CimSession
                PSSession      = $target.PSSession
                Sources        = $Poller.Sources
                ExcludeAdapter = $target.Collector.ExcludeAdapter
                Drives         = @(if ($target.WatchSpace) { Get-DriveToCheck -Collector $target.Collector -Items $target.Items })
                AskSignedIn    = $target.WatchUsers -and @($target.Items | Where-Object { $_.Status -eq 'Downloading' }).Count -eq 0
            }
            $target.JobStarted = $now
            $target.LateLogged = $false
            # A quarter of a second early, otherwise a round that comes just too soon
            # would put the read off for a whole round
            $target.NextRead = $now.AddSeconds($target.IntervalSeconds).AddMilliseconds(-250)
        }
    }
}
