function Invoke-AgentRound {
    <#
    .SYNOPSIS
        Runs one round of the agent: measure, read the downloads, update the display, handle buttons.

    .DESCRIPTION
        Start-ProgressRecord calls this once per second. One round:

        1. Takes a sample of the network and disk speed.
        2. Asks every adapter for its downloads.
        3. Builds the state and the JSON line, with the last state of the other PCs, and
           sends the line to the display.
        4. Handles the buttons pressed on the display since the last round
           (Invoke-DisplayCommand). In a dry run they are only logged.

        Every step runs through Invoke-Safely, so one failure (a broken adapter, a
        display that is gone) is logged and the rest of the round still runs.

        Returns the state, so the caller (and later the rules) can use it.

    .PARAMETER Collector
        The collector from New-Collector.

    .PARAMETER Adapters
        The adapters, already checked with Test-AdapterContract.

    .PARAMETER Display
        The display: a hashtable with Name, Send and Receive.

    .PARAMETER Computer
        This PC: a hashtable with Name and Group.

    .PARAMETER Targets
        The other PCs, the Targets of New-ComputerPoller. Invoke-PollerRound keeps their
        state up to date, this function only shows it.

    .PARAMETER Selection
        A hashtable with the Name of the PC on the detail screen. The display can change it,
        so the caller keeps it for the next round.

    .PARAMETER DryRun
        Dry run: button presses are logged ("Dry run, would Pause") but never reach the adapter.

    .EXAMPLE
        $state = Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $display
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Collector',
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

        [switch]$DryRun
    )

    # Every step catches its own errors, so the buttons are read in every round. A press that
    # waits until the rounds work again could cancel a download minutes later
    $null = Invoke-Safely -Source 'Agent' -ScriptBlock { Update-Collector -Collector $Collector }

    $items = foreach ($adapter in $Adapters) {
        Invoke-Safely -Source "Adapter $($adapter.Name)" -Default @() -ScriptBlock { & $adapter.GetProgress }
    }

    # Without a state this PC shows as offline, without buttons
    $state = Invoke-Safely -Source 'Agent' -ScriptBlock {
        New-AgentState -Collector $Collector -Items @($items) -Adapters $Adapters -DryRun:$DryRun
    }
    $computers = @(
        @{ Name = $Computer.Name; Group = $Computer.Group; State = $state; Adapters = $Adapters }
        $Targets | Where-Object { $_ }
    )
    $line = Invoke-Safely -Source 'Agent' -ScriptBlock {
        ConvertTo-ProgressRecordLine -Computers $computers -Selected $Selection.Name -DryRun:$DryRun
    }

    $displaySource = "Display $($Display.Name)"
    if ($line) { $null = Invoke-Safely -Source $displaySource -ScriptBlock { & $Display.Send $line } }
    $commands = @(Invoke-Safely -Source $displaySource -Default @() -ScriptBlock { & $Display.Receive })

    foreach ($command in $commands) {
        Invoke-DisplayCommand -Command $command -Computers $computers -Selection $Selection -Source $displaySource -DryRun:$DryRun
    }

    $state
}
