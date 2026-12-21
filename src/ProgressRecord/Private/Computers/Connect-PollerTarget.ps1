function Connect-PollerTarget {
    <#
    .SYNOPSIS
        Starts connecting to one PC in the background.

    .DESCRIPTION
        Reads the saved credential every time, so a credential that was saved again is
        used without a restart of the agent. Warns when there is none, or when the PC
        isn't in TrustedHosts, because in a workgroup the connection then fails.

        Throws when the credential file is broken.

    .PARAMETER Pool
        The pool from New-PollerPool.

    .PARAMETER Target
        The PC, one of the Targets of New-ComputerPoller.

    .EXAMPLE
        Connect-PollerTarget -Pool $poller.Pool -Target $target
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Pool,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Target
    )

    $source = "Computer $($Target.Name)"
    $credential = Get-ProgressRecordCredential -ComputerName $Target.Name
    if (-not $credential) {
        Write-ProgressRecordLog -Level Warning -Source $source -Message "No saved credential, the Windows login of the agent is used. Save one with Save-ProgressRecordCredential -ComputerName $($Target.Name)"
    }
    elseif (-not (Test-TrustedHost -ComputerName $Target.Name)) {
        Write-ProgressRecordLog -Level Warning -Source $source -Message "Not in TrustedHosts, so connecting with a saved credential will probably fail. The README explains how to add it"
    }

    $Target.Job = Start-PollerJob -Pool $Pool -Command 'Open-ComputerSession' -Parameters @{
        ComputerName = $Target.Name
        Credential   = $credential
    }
    $Target.JobStarted = Get-Date
    $Target.LateLogged = $false
}
