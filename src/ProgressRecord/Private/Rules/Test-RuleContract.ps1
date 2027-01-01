function Test-RuleContract {
    <#
    .SYNOPSIS
        Checks that a rule follows the rule contract.

    .DESCRIPTION
        A rule is a hashtable that describes one automation, for example shutting down
        when all downloads are done. It must have:

        - Name       the name of the rule, for example 'ShutdownWhenDone'
        - Condition      a script block that gets the state of its PC and returns $true or
                         $false. Its second argument is the list of all PCs, for a rule that
                         depends on the others. Each one has Name, IsCentral, State ($null
                         before its first answer), Ready (whether it could be read now)
                         and Pending (whether a rule still wants to do something there).
                         The third one is the time of this round, in UTC
        - Action         a script block that runs when the condition is true
        - Revert         optional, a script block that undoes the action when the condition
                         is no longer true (resume after a game, stop keeping a PC awake).
                         It also runs after an action that failed
        - Countdown      optional, for how many seconds the condition must stay true before
                         the action runs. A whole number, at most a day. 0 is the same as no
                         countdown
        - CountdownText  optional, what the display shows before 'in 60 seconds'
        - CountdownStart optional, a script block that runs when the countdown starts, with the
                         state and the number of seconds. Not in a dry run
        - Pending        optional, a script block that returns whether this PC still waits for
                         the action. The other rules see it as Pending in the list of all PCs
        - Command        optional, a script block that hears which button was pressed on this
                         PC: 'KeepOn', or 'Cancel' with the 'source|id' of the download
        - RepeatSeconds  optional, runs the action again every so many seconds while the
                         condition stays true, for an action that wears off. A whole number
        - ActWhenUnread  optional, $true for a rule that also runs while a download source of
                         its PC can't be read. Its condition must then look at Unread in the
                         state. Without it such a rule waits

        - Notice         optional, a script block that returns a text for the display, or
                         nothing. It is asked after the condition, also when that is false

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

    foreach ($part in 'Revert', 'Notice', 'CountdownStart', 'Pending', 'Command') {
        if ($Rule.Contains($part) -and $Rule[$part] -isnot [scriptblock]) {
            $problems.Add("$part must be a script block when it is given")
        }
    }

    foreach ($part in 'Countdown', 'RepeatSeconds') {
        if (-not $Rule.Contains($part)) { continue }
        $seconds = $Rule[$part]
        # Numbers from the config are Int64
        $isWhole = $seconds -is [int] -or $seconds -is [long]
        if (-not $isWhole -or $seconds -lt 0 -or $seconds -gt 86400) {
            $problems.Add("$part must be a whole number of seconds, from 0 to 86400")
        }
    }

    if ($Rule.Contains('ActWhenUnread') -and $Rule['ActWhenUnread'] -isnot [bool]) {
        $problems.Add('ActWhenUnread must be $true or $false when it is given')
    }

    foreach ($problem in $problems) {
        Write-Warning "Rule ${label}: $problem"
    }

    $problems.Count -eq 0
}
