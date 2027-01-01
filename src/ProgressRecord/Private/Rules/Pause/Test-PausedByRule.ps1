function Test-PausedByRule {
    <#
    .SYNOPSIS
        Tells whether a rule still has a paused download to take care of.

    .DESCRIPTION
        True for a download that the rule paused, and for one that it resumed but that doesn't
        run again yet. See Update-PauseMemory for the memory.

    .PARAMETER Memory
        The memory of the paused downloads of this PC.

    .PARAMETER Rule
        The name of the rule.

    .PARAMETER Key
        Only look at this download ('source|id'). Without it, at all of them.

    .EXAMPLE
        Test-PausedByRule -Memory $pauses -Rule 'LowDiskSpace'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [string]$Rule,

        [string]$Key
    )

    $known = if ($Key) { $Memory.Paused[$Key] } else { $Memory.Paused.Values }
    @($known | Where-Object { $_ -and ($Rule -in $_.Reasons -or $_.Resuming -eq $Rule) }).Count -gt 0
}
