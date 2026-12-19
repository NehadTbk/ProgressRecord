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
           goes to the adapter of the focus download, only when it is one of the
           actions that make sense now.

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
        Whether the agent runs in dry run mode.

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
        $action = ConvertFrom-DisplayCommand -Command $command
        if (-not $action) { continue }

        $focus = $state.Focus
        if (-not $focus -or $action -notin $state.Actions) {
            Write-ProgressRecordLog -Source $displaySource -Message "$action ignored, it does not fit the current download"
            continue
        }

        $adapter = $Adapters | Where-Object { $_.Name -eq $focus.Source } | Select-Object -First 1
        $id = $focus.Id
        $done = Invoke-Safely -Source "Adapter $($adapter.Name)" -Default $false -ScriptBlock { & $adapter[$action] $id }
        if ($done) {
            Write-ProgressRecordLog -Source "Adapter $($adapter.Name)" -Message "$action done" -Data ([ordered]@{ Id = $id; Name = $focus.Name })
        }
    }

    $state
}
