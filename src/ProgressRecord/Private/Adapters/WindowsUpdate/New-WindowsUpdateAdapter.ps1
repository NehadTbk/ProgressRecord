function New-WindowsUpdateAdapter {
    <#
    .SYNOPSIS
        Creates the adapter for the downloads of Windows Update.

    .DESCRIPTION
        Returns an adapter hashtable that follows the adapter contract (Test-AdapterContract).
        It only reads progress, so Supports is empty and the display shows no buttons.

        Reading Windows Update can take seconds, so that happens in the background.
        GetProgress never waits: it picks up the answer when there is one, starts the next
        read, and returns the download from the last answer. The first call returns nothing yet.

        A read that fails is logged once, and once more when it works again.

        Close stops the background work, the agent calls it when it stops.

    .PARAMETER TooOldSeconds
        After this many seconds without a good answer the download is not shown any more.

    .EXAMPLE
        $windowsUpdate = New-WindowsUpdateAdapter
        $items = & $windowsUpdate.GetProgress
        & $windowsUpdate.Close
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the adapter in memory, and the adapter only reads')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'TooOldSeconds',
        Justification = 'Used in GetProgress')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [ValidateRange(1, 3600)]
        [int]$TooOldSeconds = 60
    )

    $memory = @{}
    $state = @{ Pool = $null; Job = $null; Items = @(); LastAnswer = $null; Problem = $null }
    $openPool = ${function:New-PollerPool}
    $startJob = ${function:Start-PollerJob}
    $receiveJob = ${function:Receive-PollerJob}
    $convert = ${function:ConvertTo-WindowsUpdateProgressItem}
    $log = ${function:Write-ProgressRecordLog}

    # The functions are captured as script blocks because a closure (GetNewClosure) cannot
    # see the module's private functions by name
    @{
        Name        = 'WindowsUpdate'
        Supports    = @()
        GetProgress = {
            # Not the local time, that jumps an hour when summer time starts or ends
            $now = [datetime]::UtcNow
            if (-not $state.LastAnswer) { $state.LastAnswer = $now }
            $problem = $null
            try {
                if ($state.Job -and $state.Job.Handle.IsCompleted) {
                    $job = $state.Job
                    $state.Job = $null
                    $info = & $receiveJob -Job $job
                    $state.Items = @(& $convert -Info $info -Memory $memory -Now $now)
                    $state.LastAnswer = $now
                    if ($state.Problem) {
                        $state.Problem = $null
                        & $log -Source 'Adapter WindowsUpdate' -Message 'Windows Update can be read again'
                    }
                }
                if (-not $state.Job) {
                    if (-not $state.Pool) { $state.Pool = & $openPool -Size 1 }
                    $state.Job = & $startJob -Pool $state.Pool -Command 'Get-DeliveryOptimizationInfo' -Parameters @{}
                }
            }
            catch {
                $problem = "Windows Update can't be read: $($_.Exception.Message)"
            }

            $tooOld = ($now - $state.LastAnswer).TotalSeconds -gt $TooOldSeconds
            if ($tooOld -and -not $problem -and -not $state.Problem) {
                $problem = "Windows Update gave no answer for $TooOldSeconds seconds"
            }
            if ($problem -and $problem -ne $state.Problem) {
                $state.Problem = $problem
                & $log -Level Error -Source 'Adapter WindowsUpdate' -Message $problem
            }
            if (-not $tooOld) { $state.Items }
        }.GetNewClosure()
        Close       = {
            if (-not $state.Pool) { return }
            $job = $state.Job
            if ($job -and -not $job.Handle.IsCompleted) {
                [void]$job.Shell.BeginStop($null, $null)
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                while (-not $job.Handle.IsCompleted -and $stopwatch.ElapsedMilliseconds -lt 1000) { Start-Sleep -Milliseconds 20 }
            }
            if ($job -and -not $job.Handle.IsCompleted) {
                # Windows doesn't let go of the read, waiting for it would hold up the stop
                [void]$state.Pool.BeginClose($null, $null)
            }
            else {
                if ($job) { $job.Shell.Dispose() }
                $state.Pool.Dispose()
            }
            $state.Pool = $null
            $state.Job = $null
        }.GetNewClosure()
    }
}
