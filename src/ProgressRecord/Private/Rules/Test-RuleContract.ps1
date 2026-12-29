function Test-RuleContract {
    <#
    .SYNOPSIS
        Checks that a rule follows the rule contract.

    .DESCRIPTION
        A rule is a hashtable that describes one automation, for example shutting down
        when all downloads are done. It must have:

        - Name       the name of the rule, for example 'ShutdownWhenDone'
        - Condition  a script block that gets the state of one PC and returns $true or $false
        - Action     a script block that runs when the condition is true
        - Revert     optional, a script block that undoes the action when the condition
                     is no longer true (resume after a game, stop keeping a PC awake). It also
                     runs after an action that failed
        - Countdown  optional, for how many seconds the condition must stay true before the
                     action runs. A whole number, at most a day. 0 is the same as no countdown

        The condition only looks at the state it gets and never reads BITS, the disk or
        anything else itself. That keeps every rule testable with a fake state.

        Returns $true when the rule is valid and $false when it is not. Every problem
        is written as a warning, so a broken rule can be skipped without stopping
        the agent.

    .PARAMETER Rule
        The rule hashtable to check.

    .EXAMPLE
        $rule = @{
            Name      = 'WarnLowDisk'
            Condition = { param($State) $State.FreeSpaceGB -lt 10 }
            Action    = { param($State) Write-Warning 'Low disk space' }
        }
        Test-RuleContract -Rule $rule
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Rule
    )

    if ($Rule -isnot [System.Collections.IDictionary]) {
        Write-Warning 'Rule: must be a hashtable'
        return $false
    }

    $problems = [System.Collections.Generic.List[string]]::new()
    $hasName = $Rule['Name'] -is [string] -and $Rule['Name'].Trim()
    $label = if ($hasName) { $Rule['Name'] } else { '(no name)' }

    if (-not $hasName) {
        $problems.Add('Name is missing or empty')
    }

    foreach ($part in 'Condition', 'Action') {
        if ($Rule[$part] -isnot [scriptblock]) {
            $problems.Add("$part must be a script block")
        }
    }

    if ($Rule.Contains('Revert') -and $Rule['Revert'] -isnot [scriptblock]) {
        $problems.Add('Revert must be a script block when it is given')
    }

    # Numbers from the config are Int64
    if ($Rule.Contains('Countdown')) {
        $countdown = $Rule['Countdown']
        $isWhole = $countdown -is [int] -or $countdown -is [long]
        if (-not $isWhole -or $countdown -lt 0 -or $countdown -gt 86400) {
            $problems.Add('Countdown must be a whole number of seconds, from 0 to 86400')
        }
    }

    foreach ($problem in $problems) {
        Write-Warning "Rule ${label}: $problem"
    }

    $problems.Count -eq 0
}
