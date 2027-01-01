function Set-AgentKeepAwake {
    <#
    .SYNOPSIS
        Asks Windows to keep this PC awake, or takes that back.

    .DESCRIPTION
        Uses SetThreadExecutionState. The request belongs to the thread that asked for it, so
        both calls must come from the thread of the agent. When the agent is closed or
        crashes, Windows ends the request by itself.

        Only sleep by itself is stopped. The screen can still turn off, and the user can
        still put the PC to sleep.

    .PARAMETER Enabled
        $true keeps the PC awake, $false takes it back.

    .EXAMPLE
        Set-AgentKeepAwake -Enabled $true
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only called by a rule, through Invoke-RuleAction, that has -WhatIf')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [bool]$Enabled
    )

    if (-not ('ProgressRecord.Power' -as [type])) {
        Add-Type -Namespace ProgressRecord -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'
    }
    # ES_CONTINUOUS, with or without ES_SYSTEM_REQUIRED
    $flags = if ($Enabled) { [uint32]2147483649 } else { [uint32]2147483648 }
    if ([ProgressRecord.Power]::SetThreadExecutionState($flags) -eq 0) {
        throw 'Windows refused the request to stay awake'
    }
}
