function Invoke-AgentRound {
    <#
    .SYNOPSIS
        Runs one round of the agent: measure, read the downloads, run the rules, update the display, handle buttons.

    .DESCRIPTION
        Start-ProgressRecord calls this once per second. One round:

        1. Takes a sample of the network and disk speed.
        2. Asks every adapter for its downloads.
        3. Builds the state. When PauseOnGameOrCall or ShutdownWhenDone is on, it also checks
           for a game or call (Get-UserActivity). With LowDiskSpace on, it reads the free space
           of the drives in use (Update-FreeSpace).
        4. Reads the buttons pressed on the display since the last round. Keep on goes to the
           rules first, then these look at every PC (Invoke-RuleRound). After that it is
           known which groups are ready (Update-GroupNotice).
        5. Builds the JSON line, with the last state of the other PCs, and sends it to the
           display.
        6. Handles the other buttons (Invoke-DisplayCommand). In a dry run they are only logged.

        Every step runs through Invoke-Safely, so one failure (a broken adapter, a
        display that is gone) is logged and the rest of the round still runs.

        Returns the state, so the caller can use it.

    .PARAMETER Collector
        The collector from New-Collector.

    .PARAMETER Adapters
        The adapters, already checked with Test-AdapterContract.

    .PARAMETER Display
        The display: a hashtable with Name, Send and Receive.

    .PARAMETER Computer
        This PC: a hashtable with Name, Group and Rules.

    .PARAMETER Targets
        The other PCs, the Targets of New-ComputerPoller. Invoke-PollerRound keeps their
        state up to date, this function only shows it.

    .PARAMETER Selection
        A hashtable with the Name of the PC on the detail screen. The display can change it,
        so the caller keeps it for the next round.

    .PARAMETER RuleEngine
        The rules of every PC, from New-RuleEngine. Without it no rules run.

    .PARAMETER ActivityMemory
        A hashtable in which the last game and call are remembered, so the caller keeps it for
        the next round.

    .PARAMETER DryRun
        Dry run: button presses are logged ("Dry run, would Pause") but never reach the
        adapter. The actions of the rules are only logged too.

    .EXAMPLE
        $state = Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $display
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Collector',
        Justification = 'Used in the script blocks of Invoke-Safely')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'ActivityMemory',
        Justification = 'Used in the script blocks of Invoke-Safely')]
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Display,

        [System.Collections.IDictionary]$Computer = @{ Name = $env:COMPUTERNAME; Group = '' },

        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Targets = @(),

        [System.Collections.IDictionary]$Selection = @{ Name = $Computer.Name },

        [AllowNull()]
        [System.Collections.IDictionary]$RuleEngine,

        [System.Collections.IDictionary]$ActivityMemory = @{},

        [switch]$DryRun
    )

    # Every step catches its own errors, so the buttons are read in every round. A press that
    # waits until the rounds work again could cancel a download minutes later
    $null = Invoke-Safely -Source 'Agent' -ScriptBlock { Update-Collector -Collector $Collector }

    $read = Read-AdapterProgress -Adapters $Adapters

    if ($RuleEngine -and $Computer.Rules.LowDiskSpace.Enabled) {
        $null = Invoke-Safely -Source 'Agent' -ScriptBlock { Update-FreeSpace -Collector $Collector -Items $read.Items }
    }

    # Without a state this PC shows as offline, without buttons
    $state = Invoke-Safely -Source 'Agent' -ScriptBlock {
        New-AgentState -Collector $Collector -Items $read.Items -Adapters $Adapters -Unread $read.Unread
    }
    $computers = @(
        @{ Name = $Computer.Name; Group = $Computer.Group; State = $state; Adapters = $Adapters }
        $Targets | Where-Object { $_ }
    )
    if ($RuleEngine) {
        $pauseSettings = $Computer.Rules.PauseOnGameOrCall
        # Without a game or call in it, the rule for the shutdown wouldn't wait for one
        if ($state -and ($pauseSettings.Enabled -or $Computer.Rules.ShutdownWhenDone.Enabled)) {
            $state.Activity = Invoke-Safely -Source 'Activity' -ScriptBlock { Get-UserActivity -Settings $pauseSettings -Memory $ActivityMemory }
        }
    }
    $displaySource = "Display $($Display.Name)"
    $commands = @(Invoke-Safely -Source $displaySource -Default @() -ScriptBlock { & $Display.Receive })
    # Before the rules, otherwise a press in the last second of the countdown is too late. The
    # other buttons change downloads, and the rules just got the state from before that
    $keep, $others = $commands.Where({ $_ -match '^\s*KEEP\s' }, 'Split')
    foreach ($command in $keep) {
        Invoke-DisplayCommand -Command $command -Computers $computers -Selection $Selection -Source $displaySource -RuleEngine $RuleEngine -DryRun:$DryRun
    }
    if ($RuleEngine) {
        $null = Invoke-Safely -Source 'Rules' -ScriptBlock {
            Invoke-RuleRound -Engine $RuleEngine -Computers $computers -DryRun:$DryRun
        }
    }
    $ready = if ($RuleEngine) { Invoke-Safely -Source 'Groups' -ScriptBlock { Update-GroupNotice -Engine $RuleEngine } }
    $line = Invoke-Safely -Source 'Agent' -ScriptBlock {
        ConvertTo-ProgressRecordLine -Computers $computers -Selected $Selection.Name -Ready $ready -DryRun:$DryRun
    }

    if ($line) { $null = Invoke-Safely -Source $displaySource -ScriptBlock { & $Display.Send $line } }

    foreach ($command in $others) {
        Invoke-DisplayCommand -Command $command -Computers $computers -Selection $Selection -Source $displaySource -RuleEngine $RuleEngine -DryRun:$DryRun
    }

    $state
}
