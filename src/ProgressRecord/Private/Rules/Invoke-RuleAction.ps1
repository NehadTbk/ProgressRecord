function Invoke-RuleAction {
    <#
    .SYNOPSIS
        Runs the action (or the revert) of a rule, safely and with -WhatIf support.

    .DESCRIPTION
        A rule's action is never called directly, always through this function:

        - With -WhatIf (dry run) it only reports what it would do and changes nothing.
        - An action that fails is caught and logged as an error, so one broken rule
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

    .PARAMETER Failed
        A hashtable that keeps the last error of the action and of Revert. With it, the same
        error is not logged again when the rule is tried again.

    .PARAMETER Quiet
        Doesn't log that it is done, unless it failed the last time. For an action that is
        repeated.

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

        [switch]$Revert,

        [System.Collections.IDictionary]$Failed = @{},

        [switch]$Quiet
    )

    $step = if ($Revert) { 'Revert' } else { 'Action' }
    $scriptBlock = $Rule[$step]

    if ($scriptBlock -isnot [scriptblock]) {
        Write-Verbose "Rule $($Rule.Name): has no $step, nothing to do"
        return $false
    }

    $source = "Rule $($Rule.Name)"
    if ($Rule.Computer) { $source += " on $($Rule.Computer)" }

    if (-not $PSCmdlet.ShouldProcess($source, "Run $step")) {
        Write-ProgressRecordLog -Source $source -Message "Dry run, would run $step"
        return $false
    }

    try {
        # Inside the action, every error stops it and lands in the catch below
        $ErrorActionPreference = 'Stop'
        # A program that ends with an error code (like shutdown.exe) also counts as failed
        $PSNativeCommandUseErrorActionPreference = $true
        & $scriptBlock $State | Out-Null
        if (-not $Quiet -or $Failed.Contains($step)) {
            Write-ProgressRecordLog -Source $source -Message "$step done"
        }
        $Failed.Remove($step)
        $true
    }
    catch {
        $problem = $_.Exception.Message
        if ($Failed[$step] -ne $problem) {
            $Failed[$step] = $problem
            Write-ProgressRecordLog -Level Error -Source $source -Message "$step failed: $problem"
        }
        $false
    }
}
