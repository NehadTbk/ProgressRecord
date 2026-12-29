function Get-RuleDefinition {
    <#
    .SYNOPSIS
        The list of rules the agent knows.

    .DESCRIPTION
        A new rule gets one entry here. Each entry is a hashtable with:

        - Name  the name of the rule, the same as its settings in the config
        - New   makes the rule for one PC, see Test-RuleContract. It gets the settings of
                that rule for the group of the PC, and the PC itself (one of
                Get-ProgressRecordComputer). Every PC gets its own rule, so a rule can keep
                its own memory

    .EXAMPLE
        Get-RuleDefinition | ForEach-Object { $_.Name }
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()
}
