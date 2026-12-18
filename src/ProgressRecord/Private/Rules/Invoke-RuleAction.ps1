function Invoke-RuleAction {
    <#
    .SYNOPSIS
        Runs the action (or the revert) of a rule, safely and with -WhatIf support.

    .DESCRIPTION
        A rule's action is never called directly, always through this function:

        - With -WhatIf (dry run) it only reports what it would do and changes nothing.
        - An action that fails is caught and written as a warning, so one broken rule
          never stops the agent. Errors that would normally only print a message also
          count as a failure.
        - Whatever the action outputs is thrown away. The function only returns $true
          when the action ran and finished without an error, otherwise $false.

    .PARAMETER Rule
        The rule, checked beforehand with Test-RuleContract.

    .PARAMETER State
        The state of the PC, passed on to the action.

    .PARAMETER Revert
        Runs the rule's Revert script block instead of its Action. A rule without
        Revert is skipped.

    .EXAMPLE
        Invoke-RuleAction -Rule $rule -State $state -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Rule,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [switch]$Revert
    )

    $step = if ($Revert) { 'Revert' } else { 'Action' }
    $scriptBlock = $Rule[$step]

    if ($scriptBlock -isnot [scriptblock]) {
        Write-Verbose "Rule $($Rule.Name): has no $step, nothing to do"
        return $false
    }

    if (-not $PSCmdlet.ShouldProcess("rule $($Rule.Name)", "Run $step")) {
        return $false
    }

    try {
        # Inside the action, every error stops it and lands in the catch below
        $ErrorActionPreference = 'Stop'
        & $scriptBlock $State | Out-Null
        $true
    }
    catch {
        Write-Warning "Rule $($Rule.Name): $step failed: $($_.Exception.Message)"
        $false
    }
}
