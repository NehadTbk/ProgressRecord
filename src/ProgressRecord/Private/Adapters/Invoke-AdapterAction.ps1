function Invoke-AdapterAction {
    <#
    .SYNOPSIS
        Pauses, resumes or cancels one download through its adapter, safely and with -WhatIf support.

    .DESCRIPTION
        The agent never calls an adapter's Pause, Resume or Cancel directly, always through
        this function, the same way rules go through Invoke-RuleAction:

        - An action the adapter doesn't list in Supports is refused and logged.
        - With -WhatIf (dry run) it only logs what it would do and touches nothing.
        - An action that fails is caught and logged as an error, so it never stops the agent.
        - It only returns $true when the action ran without an error, otherwise $false.
        - An adapter of another PC (with an ActionQueue) only puts the action in its queue.
          The log then says "sent", and Invoke-PollerRound logs how it ended. The same
          action on the same download is ignored while the first one is not finished.

    .PARAMETER Adapter
        The adapter of the download, checked beforehand with Test-AdapterContract.

    .PARAMETER Action
        Pause, Resume or Cancel.

    .PARAMETER Id
        The id of the download within the adapter.

    .PARAMETER Name
        The name of the download, only used in the log.

    .EXAMPLE
        Invoke-AdapterAction -Adapter $adapter -Action Pause -Id $item.Id -Name $item.Name -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Adapter,

        [Parameter(Mandatory)]
        [ValidateSet('Pause', 'Resume', 'Cancel')]
        [string]$Action,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [string]$Name = ''
    )

    $source = "Adapter $($Adapter.Name)"
    if ($Adapter.Computer) { $source += " on $($Adapter.Computer)" }
    $data = [ordered]@{ Id = $Id; Name = $Name }

    if ($Action -notin @($Adapter.Supports) -or $Adapter[$Action] -isnot [scriptblock]) {
        Write-ProgressRecordLog -Level Warning -Source $source -Message "$Action refused, the adapter does not support it" -Data $data
        return $false
    }

    $queued = $null -ne $Adapter.ActionQueue
    if ($queued -and @($Adapter.ActionQueue | Where-Object { $_.Action -eq $Action -and $_.Id -eq $Id })) {
        Write-ProgressRecordLog -Source $source -Message "$Action ignored, it was already sent" -Data $data
        return $false
    }

    $target = if ($Name) { "$Name ($Id)" } else { $Id }
    if (-not $PSCmdlet.ShouldProcess($target, $Action)) {
        Write-ProgressRecordLog -Source $source -Message "Dry run, would $Action" -Data $data
        return $false
    }

    try {
        # Inside the action, every error stops it and lands in the catch below
        $ErrorActionPreference = 'Stop'
        # A program that ends with an error code also counts as failed
        $PSNativeCommandUseErrorActionPreference = $true
        $null = & $Adapter[$Action] $Id
        $result = if ($queued) { 'sent' } else { 'done' }
        Write-ProgressRecordLog -Source $source -Message "$Action $result" -Data $data
        $true
    }
    catch {
        Write-ProgressRecordLog -Level Error -Source $source -Message "$Action failed: $($_.Exception.Message)" -Data $data
        $false
    }
}
