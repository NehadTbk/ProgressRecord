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
        [bool]$AllUsers = (Test-IsAdministrator)
    )

    if (-not $AllUsers) {
        Write-ProgressRecordLog -Source 'Adapter Bits' -Message "Not running as administrator, only following the BITS jobs of $([Environment]::UserName)"
    }

    $history = @{}
    $readJobs = ${function:Get-BitsJobInfo}
    $convert = ${function:ConvertTo-BitsProgressItem}
    $act = ${function:Invoke-BitsJobAction}

    # The script blocks keep their own copy of the variables above (GetNewClosure),
    # so every adapter has its own history. The functions are captured as script
    # blocks because a closure cannot see the module's private functions by name.
    @{
        Name        = 'Bits'
        Supports    = @('Pause', 'Resume', 'Cancel')
        GetProgress = {
            $now = Get-Date
            $jobs = @(& $readJobs -AllUsers:$AllUsers)
            foreach ($job in $jobs) {
                & $convert -Job $job -History $history -Now $now
            }
            $current = @($jobs | ForEach-Object { $_.JobId })
            foreach ($id in @($history.Keys)) {
                if ($id -notin $current) { $history.Remove($id) }
            }
        }.GetNewClosure()
        Pause       = { param($Id) & $act -Id $Id -Action Pause -AllUsers:$AllUsers }.GetNewClosure()
        Resume      = { param($Id) & $act -Id $Id -Action Resume -AllUsers:$AllUsers }.GetNewClosure()
        Cancel      = { param($Id) & $act -Id $Id -Action Cancel -AllUsers:$AllUsers }.GetNewClosure()
    }
}
