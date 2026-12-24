function Connect-PollerTarget {
    <#
    .SYNOPSIS
        Starts connecting to one PC in the background.

    .DESCRIPTION
        Used for the first connection and every time a PC has to be connected again. The
        connections it still had are put aside to be closed.

        Reads the saved credential every time, so a credential that was saved again is
        used without a restart of the agent. Warns when there is none, or when the PC
        isn't in TrustedHosts, because in a workgroup the connection then fails. Each
        warning is logged once until the PC has been online.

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

    $secondsBetweenTries = 30

    if ($Target.CimSession -or $Target.PSSession) {
        $Target.ToClose.Enqueue(@{ CimSession = $Target.CimSession; PSSession = $Target.PSSession })
        $Target.CimSession = $null
        $Target.PSSession = $null
    }
    $Target.Broken = $false

    # Before the credential is read, so a broken file is not tried again every round
    $Target.NextConnect = (Get-Date).AddSeconds($secondsBetweenTries)
    $path = Get-ProgressRecordCredentialPath -ComputerName $Target.Name
    # A fixed date in 1601 when there is no file
    $Target.CredentialTime = [System.IO.File]::GetLastWriteTimeUtc($path)
    $Target.LoginRefused = $false

    $source = "Computer $($Target.Name)"
    $credential = Get-ProgressRecordCredential -ComputerName $Target.Name
    if (-not $credential) {
        if ($Target.Logged.Add('NoCredential')) {
            Write-ProgressRecordLog -Level Warning -Source $source -Message "No saved credential, the Windows login of the agent is used. Save one with Save-ProgressRecordCredential -ComputerName $($Target.Name)"
        }
    }
    elseif (-not (Test-TrustedHost -ComputerName $Target.Name) -and $Target.Logged.Add('NotTrusted')) {
        Write-ProgressRecordLog -Level Warning -Source $source -Message "Not in TrustedHosts, so connecting with a saved credential will probably fail. The README explains how to add it"
    }

    $parameters = @{ ComputerName = $Target.Name }
    # Left out when there is none: the empty result of a function is not a real $null, and
    # Open-ComputerSession would refuse it
    if ($credential) { $parameters.Credential = $credential }
    $Target.Job = Start-PollerJob -Pool $Pool -Command 'Open-ComputerSession' -Parameters $parameters
    $Target.JobStarted = Get-Date
    $Target.LateLogged = $false
}
