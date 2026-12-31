function Invoke-RuleRound {
    <#
    .SYNOPSIS
        Looks at every rule of every PC once, and runs the actions that are needed.

    .DESCRIPTION
        The agent calls this every round, after reading the downloads. Per rule:

        - The condition becomes true: the action runs once. With a Countdown it first has to
          stay true for that many seconds.
        - The condition becomes false: a countdown stops. After an action, Revert runs once.
        - The condition stays true: an action with RepeatSeconds runs again after that time,
          and right away when the PC was away for a moment. It can have restarted.
        - An action or a revert that fails is tried again after a minute, as long as it is
          still needed. An action with a Countdown then counts down again first. The same
          error is logged once. A failed action can have done half of its work, so Revert
          also runs after that.

        Nothing changes for a PC that is offline or lost, or when one of its download
        sources could not be read: then nobody knows whether the downloads are done. A
        countdown stops, and starts again from the beginning when the PC can be read. When it
        is only a source that fails, that gets 10 seconds first: Windows sometimes fails once.
        The action itself never runs before everything can be read again.
        The same goes for a rule with a condition that fails. A rule with ActWhenUnread only
        waits for a PC that is offline or lost.

        After 30 seconds without a round every countdown starts again. This PC was asleep
        then, and a countdown that ended meanwhile would act right after it wakes up.

        In a dry run the same happens, but actions are only logged, also once.

        The notices of the rules go in Notices of the state, for the display, and the seconds
        left of a countdown in Countdown. Also in a dry run.

    .PARAMETER Engine
        The rules from New-RuleEngine.

    .PARAMETER Computers
        Every PC with its state of this round: hashtables with Name and State.

    .PARAMETER DryRun
        Only log what would happen.

    .PARAMETER Now
        The time in UTC. Not the local time, that jumps an hour when summer time starts or ends.

    .EXAMPLE
        Invoke-RuleRound -Engine $engine -Computers $computers -DryRun
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Engine,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Computers,

        [switch]$DryRun,

        [datetime]$Now = [datetime]::UtcNow
    )

    $retrySeconds = 60
    $gapSeconds = 30
    $clockSeconds = 5
    $holdSeconds = 10

    # Below 0 the clock was set back, and the old times would be far away. A few seconds
    # don't matter, Windows often corrects its clock a little
    $sinceLast = if ($Engine.LastRound) { ($Now - $Engine.LastRound).TotalSeconds } else { 0 }
    $gap = $sinceLast -lt -$clockSeconds -or $sinceLast -gt $gapSeconds
    $Engine.LastRound = $Now

    # In a dry run it never really happens, so nobody has to wait for it
    $isPending = {
        param($Entries)
        [bool]($Entries | Where-Object { $_.Rule.Pending -and -not ($DryRun -and $_.Active) -and (& $_.Rule.Pending) })
    }

    # All of them first, because a rule can look at the other PCs
    $online = @{}
    foreach ($computer in $Engine.Computers) {
        $state = ($Computers | Where-Object { $_.Name -eq $computer.Name } | Select-Object -First 1).State
        $online[$computer.Name] = $state -and $state.Status -notin 'offline', 'lost', 'off'
        $computer.Ready = $online[$computer.Name] -and @($state.Unread | Where-Object { $_ }).Count -eq 0
        if ($state) { $computer.State = $state }
    }
    $all = @(foreach ($computer in $Engine.Computers) {
            @{ Name = $computer.Name; IsCentral = $computer.IsCentral; State = $computer.State; Ready = $computer.Ready; Pending = & $isPending $computer.Rules }
        })

    # The central PC last, because it waits for what the rules of the others find in this round
    foreach ($computer in @($Engine.Computers | Where-Object { -not $_.IsCentral }) + @($Engine.Computers | Where-Object { $_.IsCentral })) {
        $state = $computer.State
        $notices = [System.Collections.Generic.List[string]]::new()
        $countdown = $null
        foreach ($entry in $computer.Rules) {
            $rule = $entry.Rule
            # A countdown that is held stays on the display, with its button
            if ($entry.DueAt -and $Now -lt $entry.DueAt) { $left = [int][math]::Ceiling(($entry.DueAt - $Now).TotalSeconds) } else { $left = 0 }
            $source = "Rule $($rule.Name)"
            if ($rule.Computer) { $source += " on $($rule.Computer)" }

            if ($gap) { $entry.NextTry = [datetime]::MinValue }
            if ($gap -or -not $online[$computer.Name]) { $entry.RepeatAt = [datetime]::MinValue }
            if ($gap -and $entry.DueAt) {
                $entry.DueAt = $null
                Write-ProgressRecordLog -Source $source -Message 'Countdown starts again, there was a gap between two rounds'
            }

            $stopped = $null
            if (-not $online[$computer.Name] -or (-not $computer.Ready -and -not $rule.ActWhenUnread)) {
                $stopped = 'the downloads of this PC can not be read now'
            }
            else {
                try {
                    $answer = & {
                        $ErrorActionPreference = 'Stop'
                        & $rule.Condition $state $all $Now
                    }
                    # A list would always count as true, also @($false, $false)
                    if ($answer -isnot [bool]) { throw 'it must return $true or $false' }
                    if ($rule.Notice) {
                        $text = [string](& $rule.Notice)
                        if ($text) { $notices.Add($text) }
                    }
                    $entry.Problem = $null
                }
                catch {
                    $stopped = 'its condition failed'
                    $problem = "Condition failed: $($_.Exception.Message)"
                    if ($problem -ne $entry.Problem) {
                        $entry.Problem = $problem
                        Write-ProgressRecordLog -Level Error -Source $source -Message $problem
                    }
                }
            }
            if ($stopped) {
                if ($entry.DueAt -and $online[$computer.Name]) {
                    if (-not $entry.HeldAt) { $entry.HeldAt = $Now }
                    if (($Now - $entry.HeldAt).TotalSeconds -lt $holdSeconds) {
                        if ($null -eq $countdown -or $left -lt $countdown) { $countdown = $left }
                        if ($rule.CountdownText) { $notices.Insert(0, "$($rule.CountdownText) in $left seconds") }
                        continue
                    }
                }
                $entry.HeldAt = $null
                if ($entry.DueAt) {
                    $entry.DueAt = $null
                    Write-ProgressRecordLog -Source $source -Message "Countdown stopped, $stopped"
                }
                continue
            }

            $entry.HeldAt = $null

            if ($answer -ne $entry.Wanted) {
                $entry.Wanted = $answer
                $entry.Active = $false
                $entry.NextTry = [datetime]::MinValue
                $entry.Failed.Clear()
                if ($entry.DueAt) {
                    $entry.DueAt = $null
                    Write-ProgressRecordLog -Source $source -Message 'Countdown stopped, the condition is no longer true'
                }
            }
            if ($Now -lt $entry.NextTry) { continue }

            if ($answer -and -not $entry.Active) {
                if ($rule.Countdown -and -not $entry.DueAt) {
                    $entry.DueAt = $Now.AddSeconds($rule.Countdown)
                    if (-not $entry.Failed.Contains('Action')) {
                        Write-ProgressRecordLog -Source $source -Message "Countdown of $($rule.Countdown) seconds started"
                    }
                    if ($rule.CountdownStart -and -not $DryRun) {
                        $null = Invoke-Safely -Source $source -ScriptBlock { & $rule.CountdownStart $state $rule.Countdown }
                    }
                }
                if ($entry.DueAt -and $Now -lt $entry.DueAt) {
                    $left = [int][math]::Ceiling(($entry.DueAt - $Now).TotalSeconds)
                    if ($null -eq $countdown -or $left -lt $countdown) { $countdown = $left }
                    if ($rule.CountdownText) { $notices.Insert(0, "$($rule.CountdownText) in $left seconds") }
                    continue
                }
                $entry.DueAt = $null

                $done = Invoke-RuleAction -Rule $rule -State $state -Failed $entry.Failed -WhatIf:$DryRun -Confirm:$false
                $entry.Active = $done -or $DryRun
                $entry.Undo = $rule.Contains('Revert')
                if (-not $entry.Active) { $entry.NextTry = $Now.AddSeconds($retrySeconds) }
                elseif ($rule.RepeatSeconds) { $entry.RepeatAt = $Now.AddSeconds($rule.RepeatSeconds) }
            }
            elseif ($answer -and $rule.RepeatSeconds -and $Now -ge $entry.RepeatAt -and -not $DryRun) {
                $done = Invoke-RuleAction -Rule $rule -State $state -Failed $entry.Failed -Quiet -WhatIf:$false -Confirm:$false
                $entry.RepeatAt = $Now.AddSeconds($(if ($done) { $rule.RepeatSeconds } else { $retrySeconds }))
            }
            elseif (-not $answer -and $entry.Undo) {
                $done = Invoke-RuleAction -Rule $rule -State $state -Revert -Failed $entry.Failed -WhatIf:$DryRun -Confirm:$false
                $entry.Undo = -not ($done -or $DryRun)
                if ($entry.Undo) { $entry.NextTry = $Now.AddSeconds($retrySeconds) }
            }
        }
        if ($state) {
            $state.Notices = $notices.ToArray()
            $state.Countdown = $countdown
        }
        ($all | Where-Object { $_.Name -eq $computer.Name }).Pending = & $isPending $computer.Rules
    }
}
