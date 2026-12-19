function Invoke-AgentRound {
    <#
    .SYNOPSIS
        Runs one round of the agent: measure, read the downloads, update the display, handle buttons.

    .DESCRIPTION
        Start-ProgressRecord calls this once per second. One round:

        1. Takes a sample of the network and disk speed.
        2. Asks every adapter for its downloads.
        3. Builds the state and the JSON line, and sends the line to the display.
        4. Handles the buttons pressed on the display since the last round. A command
           goes to the adapter of the focus download through Invoke-AdapterAction, only
           when its id is still the focus download and it is one of the actions that
           make sense now. In a dry run it is only logged.

        Every step runs through Invoke-Safely, so one failure (a broken adapter, a
        display that is gone) is logged and the rest of the round still runs.

        Returns the state, so the caller (and later the rules) can use it.

    .PARAMETER Collector
        The collector from New-Collector.

    .PARAMETER Adapters
        The adapters, already checked with Test-AdapterContract.

    .PARAMETER Display
        The display: a hashtable with Name, Send and Receive.

    .PARAMETER DryRun
        Dry run: button presses are logged ("Dry run, would Pause") but never reach the adapter.

    .EXAMPLE
        $state = Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $display
    #>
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

        [switch]$DryRun
    )

    Update-Collector -Collector $Collector

    $items = foreach ($adapter in $Adapters) {
        Invoke-Safely -Source "Adapter $($adapter.Name)" -Default @() -ScriptBlock { & $adapter.GetProgress }
    }

    $state = New-AgentState -Collector $Collector -Items @($items) -Adapters $Adapters -DryRun:$DryRun
    $line = ConvertTo-ProgressRecordLine -State $state

    $displaySource = "Display $($Display.Name)"
    $null = Invoke-Safely -Source $displaySource -ScriptBlock { & $Display.Send $line }
    $commands = @(Invoke-Safely -Source $displaySource -Default @() -ScriptBlock { & $Display.Receive })

    foreach ($command in $commands) {
        $parsed = ConvertFrom-DisplayCommand -Command $command
        if (-not $parsed) { continue }
        $action = $parsed.Action

        $focus = $state.Focus
        # Only the download that was on the screen: when another one became the focus
        # since the button was pressed, the command is not passed on to it
        if (-not $focus -or $parsed.Id -ne $focus.Id) {
            Write-ProgressRecordLog -Source $displaySource -Message "$action ignored, the download is no longer on the display" -Data ([ordered]@{ Id = $parsed.Id })
            continue
        }
        if ($action -notin $state.Actions) {
            Write-ProgressRecordLog -Source $displaySource -Message "$action ignored, it does not fit the current download"
            continue
        }

        $adapter = $Adapters | Where-Object { $_.Name -eq $focus.Source } | Select-Object -First 1
        if (-not $adapter) {
            Write-ProgressRecordLog -Level Warning -Source $displaySource -Message "$action ignored, no adapter named '$($focus.Source)'"
            continue
        }
        # In a dry run the action is only logged. -Confirm:$false: never ask in the console while the window runs
        $null = Invoke-AdapterAction -Adapter $adapter -Action $action -Id $focus.Id -Name $focus.Name -WhatIf:$DryRun -Confirm:$false
    }

    $state
}
