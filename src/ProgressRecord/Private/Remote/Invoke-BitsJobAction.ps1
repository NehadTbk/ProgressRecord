function Invoke-BitsJobAction {
    <#
    .SYNOPSIS
        Pauses, resumes or cancels one BITS job on this PC.

    .DESCRIPTION
        Finds the job by its JobId and runs the action on the PC itself. A job object that
        comes back over remoting is a copy without a link to BITS, so it can't be paused
        from the central PC. That is why this function takes an id, only returns $true, and
        has to run inside Invoke-Command for the other PCs. Written for Windows
        PowerShell 5.1.

        Throws when there is no job with that id. Dry run and error handling are done by
        the caller (Invoke-AdapterAction), so this function always really acts.

    .PARAMETER Id
        The JobId of the job.

    .PARAMETER Action
        Pause, Resume or Cancel.

    .PARAMETER AllUsers
        Also looks at the jobs of other users. Needs admin rights.

    .EXAMPLE
        Invoke-BitsJobAction -Id $jobId -Action Pause
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(Mandatory)]
        [ValidateSet('Pause', 'Resume', 'Cancel')]
        [string]$Action,

        [switch]$AllUsers
    )

    $jobs = if ($AllUsers) { Get-BitsTransfer -AllUsers } else { Get-BitsTransfer }
    $job = @($jobs) | Where-Object { [string]$_.JobId -eq $Id } | Select-Object -First 1

    if (-not $job) {
        throw "No BITS job with id $Id"
    }

    switch ($Action) {
        'Pause' { $null = Suspend-BitsTransfer -BitsJob $job }
        'Resume' { $null = Resume-BitsTransfer -BitsJob $job -Asynchronous }
        'Cancel' { Remove-BitsTransfer -BitsJob $job }
    }

    $true
}
