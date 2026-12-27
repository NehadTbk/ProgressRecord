function New-BitsAdapter {
    <#
    .SYNOPSIS
        Creates the adapter for BITS downloads.

    .DESCRIPTION
        Returns an adapter hashtable that follows the adapter contract (Test-AdapterContract):

        - GetProgress  returns every BITS job as a progress item
        - Pause        suspends a job, by its Id
        - Resume       resumes a job, by its Id
        - Cancel       removes a job, by its Id

        Reading every user's jobs needs admin rights. Without them the adapter only
        follows the jobs of the current user, and logs that once.

        Each adapter keeps its own memory of the last poll, used to work out the speed.

    .PARAMETER Latest
        For another PC: a hashtable with Data (what Get-BitsJobInfo returned there) and
        Time (when they were read). The adapter then works with these jobs instead of
        reading BITS on this PC, and only reads progress unless ActionQueue is given.

    .PARAMETER ActionQueue
        For another PC: the queue its actions go into. Invoke-PollerRound sends them, because
        the connection to that PC can be busy with a read.

    .PARAMETER ComputerName
        For another PC: its name, only used in the log.

    .PARAMETER AllUsers
        Follow the jobs of every user. Defaults to $true when running as administrator.

    .EXAMPLE
        $bits = New-BitsAdapter
        $items = & $bits.GetProgress
        & $bits.Pause $items[0].Id
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the adapter in memory, its actions run through Invoke-AdapterAction')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [bool]$AllUsers = (Test-IsAdministrator),

        [System.Collections.IDictionary]$Latest,

        [System.Collections.Generic.Queue[object]]$ActionQueue,

        [string]$ComputerName
    )

    if (-not $Latest -and -not $AllUsers) {
        Write-ProgressRecordLog -Source 'Adapter Bits' -Message "Not running as administrator, only following the BITS jobs of $([Environment]::UserName)"
    }

    $history = @{}
    $last = @{ Time = $null; Items = @() }
    $readJobs = ${function:Get-BitsJobInfo}
    $convert = ${function:ConvertTo-BitsProgressItem}
    $act = ${function:Invoke-BitsJobAction}

    # The script blocks keep their own copy of the variables above (GetNewClosure),
    # so every adapter has its own history. The functions are captured as script
    # blocks because a closure cannot see the module's private functions by name.
    $adapter = @{
        Name        = 'Bits'
        Supports    = @('Pause', 'Resume', 'Cancel')
        GetProgress = {
            # No new answer: working it out again would say that the speed is 0
            if ($Latest -and $Latest.Time -eq $last.Time) { return $last.Items }
            $now = if ($Latest) { $Latest.Time } else { Get-Date }
            $jobs = if ($Latest) { @($Latest.Data | Where-Object { $_ }) } else { @(& $readJobs -AllUsers:$AllUsers) }
            $items = @(foreach ($job in $jobs) { & $convert -Job $job -History $history -Now $now })
            $current = @($jobs | ForEach-Object { $_.JobId })
            foreach ($id in @($history.Keys)) {
                if ($id -notin $current) { $history.Remove($id) }
            }
            $last.Time = $now
            $last.Items = $items
            $items
        }.GetNewClosure()
        Pause       = { param($Id) & $act -Id $Id -Action Pause -AllUsers:$AllUsers }.GetNewClosure()
        Resume      = { param($Id) & $act -Id $Id -Action Resume -AllUsers:$AllUsers }.GetNewClosure()
        Cancel      = { param($Id) & $act -Id $Id -Action Cancel -AllUsers:$AllUsers }.GetNewClosure()
    }

    if ($Latest) {
        # The actions above would look for the job on this PC
        $adapter.Computer = $ComputerName
        if ($null -ne $ActionQueue) {
            $adapter.ActionQueue = $ActionQueue
            foreach ($action in $adapter.Supports) {
                $adapter[$action] = {
                    param($Id)
                    $ActionQueue.Enqueue(@{ Action = $action; Id = $Id; Source = "Adapter Bits on $ComputerName"; Time = Get-Date; Started = $false })
                }.GetNewClosure()
            }
        }
        else {
            foreach ($action in $adapter.Supports) { $adapter.Remove($action) }
            $adapter.Supports = @()
        }
    }
    $adapter
}
