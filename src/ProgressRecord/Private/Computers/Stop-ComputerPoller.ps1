function Stop-ComputerPoller {
    <#
    .SYNOPSIS
        Closes the connections to the other PCs and the pool.

    .DESCRIPTION
        Work that is still running is told to stop and gets WaitMilliseconds for that, for
        all PCs together. Then the connections are closed, also the ones of a connect that
        was ready but not picked up yet, so no sessions stay open on the other PCs.

        Doesn't wait longer for a PC that doesn't answer, because Windows can keep trying
        for 4 minutes (M0 test 5). Its connections are left to close by themselves.

    .PARAMETER Poller
        The poller from New-ComputerPoller.

    .PARAMETER WaitMilliseconds
        How long running work gets to stop.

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

    # All of them first, so the PCs stop at the same time
    $running = @($Poller.Targets | Where-Object { $_.Job -and -not $_.Job.Handle.IsCompleted })
    foreach ($target in $running) {
        [void]$target.Job.Shell.BeginStop($null, $null)
    }
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($running.Job.Handle.IsCompleted -contains $false -and $stopwatch.ElapsedMilliseconds -lt $WaitMilliseconds) {
        Start-Sleep -Milliseconds 20
    }

    $busy = $false
    foreach ($target in $Poller.Targets) {
        $sessions = @($target)
        if ($target.Job) {
            if (-not $target.Job.Handle.IsCompleted) {
                $busy = $true
                continue
            }
            try {
                $answer = Receive-PollerJob -Job $target.Job
                if ($target.Job.Command -eq 'Open-ComputerSession') { $sessions += $answer }
            }
            catch {
                Write-Verbose "Work for $($target.Name) ended without an answer: $($_.Exception.Message)"
            }
            $target.Job = $null
        }
        foreach ($open in $sessions) {
            if ($open.CimSession) {
                Remove-CimSession -CimSession $open.CimSession -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
            }
            if ($open.PSSession) {
                Remove-PSSession -Session $open.PSSession -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
            }
        }
        $target.CimSession = $null
        $target.PSSession = $null
    }

    if ($Poller.Pool) {
        if ($busy) { [void]$Poller.Pool.BeginClose($null, $null) }
        else { $Poller.Pool.Dispose() }
    }
}
