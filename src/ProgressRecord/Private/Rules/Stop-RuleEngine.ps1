function Stop-RuleEngine {
    <#
    .SYNOPSIS
        Undoes what the rules still have active, when the agent stops.

    .DESCRIPTION
        Runs Revert once for every rule that has something to undo, so a paused download
        doesn't stay paused because nobody is there any more to resume it. Countdowns just end.

        Another PC that doesn't answer can't be reached, so there it is only logged.

    .PARAMETER Engine
        The rules from New-RuleEngine.

    .PARAMETER DryRun
        Only log what would happen.

    .EXAMPLE
        Stop-RuleEngine -Engine $engine
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'The reverts run through Invoke-RuleAction, that has -WhatIf')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Engine,

        [switch]$DryRun
    )

    foreach ($computer in $Engine.Computers) {
        foreach ($entry in $computer.Rules) {
            $entry.DueAt = $null
            if (-not $entry.Undo) { continue }
            $entry.Undo = $false

            $state = $computer.State
            if (-not $computer.IsCentral -and $state.Status -in 'offline', 'lost', 'off') {
                Write-ProgressRecordLog -Level Warning -Source "Rule $($entry.Rule.Name) on $($computer.Name)" -Message "Revert skipped, the PC doesn't answer"
                continue
            }
            $null = Invoke-RuleAction -Rule $entry.Rule -State $state -Revert -WhatIf:$DryRun -Confirm:$false
        }
    }
}
