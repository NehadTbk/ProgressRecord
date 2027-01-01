function Invoke-DisplayCommand {
    <#
    .SYNOPSIS
        Handles one button press from the display.

    .DESCRIPTION
        SHOW changes the PC on the detail screen, a name that isn't in the list is ignored.
        KEEP goes to the rules of that PC, so a countdown stops and it stays on. That also works
        in a dry run.

        PAUSE, RESUME and CANCEL are for the PC on the detail screen, with the same checks
        for the central PC and the others. They only go to the adapter
        (Invoke-AdapterAction) when:

        - the id is still the focus download, so the one that was on the screen
        - it is one of the actions that make sense now
        - the PC answers. An offline or lost PC has no actions

        Otherwise it is ignored, and the log says why. In a dry run it is only logged.

        The rules only hear a cancel that worked. On another PC that is known later, when its
        answer is there.

    .PARAMETER Command
        The text from the display, for example 'PAUSE <id>'.

    .PARAMETER Computers
        Every PC, the central one first. Each one is a hashtable with Name, State
        (New-AgentState, or $null for a PC that never answered) and Adapters.

    .PARAMETER Selection
        A hashtable with the Name of the PC on the detail screen. SHOW changes it.

    .PARAMETER RuleEngine
        The rules of every PC, from New-RuleEngine. They hear KEEP and CANCEL.

    .PARAMETER Source
        The name of the display in the log.

    .PARAMETER DryRun
        Only log what would happen.

    .EXAMPLE
        Invoke-DisplayCommand -Command "PAUSE $id" -Computers $computers -Selection $selection -Source 'Display Virtual'
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Command,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [object[]]$Computers,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Selection,

        [Parameter(Mandatory)]
        [string]$Source,

        [AllowNull()]
        [System.Collections.IDictionary]$RuleEngine,

        [switch]$DryRun
    )

    $parsed = ConvertFrom-DisplayCommand -Command $Command
    if (-not $parsed) { return }
    $action = $parsed.Action

    if ($action -in 'Show', 'KeepOn') {
        $computer = $Computers | Where-Object { $_.Name -eq $parsed.Id } | Select-Object -First 1
        if (-not $computer) {
            Write-ProgressRecordLog -Level Warning -Source $Source -Message "$action ignored, there is no PC named '$($parsed.Id)'"
        }
        elseif ($action -eq 'Show') { $Selection.Name = $computer.Name }
        elseif ($RuleEngine) {
            Write-ProgressRecordLog -Source $Source -Message "Keep $($computer.Name) on"
            Send-RuleCommand -Engine $RuleEngine -ComputerName $computer.Name -Action KeepOn
        }
        return
    }

    $computer = $Computers | Where-Object { $_.Name -eq $Selection.Name } | Select-Object -First 1
    $state = $computer.State
    $focus = if ($state) { $state.Focus }
    # Only the download that was on the screen: when another one became the focus
    # since the button was pressed, the command is not passed on to it
    if (-not $focus -or $parsed.Id -ne $focus.Id) {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, the download is no longer on the display" -Data ([ordered]@{ Id = $parsed.Id })
        return
    }
    if ($state.Status -in 'offline', 'lost') {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, the PC of this download doesn't answer" -Data ([ordered]@{ Id = $parsed.Id })
        return
    }
    if ($action -notin $state.Actions) {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, it does not fit the current download"
        return
    }

    $adapter = $computer.Adapters | Where-Object { $_.Name -eq $focus.Source } | Select-Object -First 1
    if (-not $adapter) {
        Write-ProgressRecordLog -Level Warning -Source $Source -Message "$action ignored, no adapter named '$($focus.Source)'"
        return
    }
    # In a dry run the action is only logged. -Confirm:$false: never ask in the console while the window runs
    $worked = Invoke-AdapterAction -Adapter $adapter -Action $action -Id $focus.Id -Name $focus.Name -WhatIf:$DryRun -Confirm:$false
    if ($action -ne 'Cancel' -or -not $RuleEngine -or -not $worked) { return }

    $tell = @{ Engine = $RuleEngine; ComputerName = $computer.Name; Action = 'Cancel'; Key = "$($focus.Source)|$($focus.Id)" }
    $sent = $adapter.ActionQueue | Where-Object { $_.Action -eq 'Cancel' -and $_.Id -eq $focus.Id } | Select-Object -First 1
    if (-not $sent) {
        Send-RuleCommand @tell
        return
    }
    # A closure (GetNewClosure) cannot see the module's private functions by name
    $send = ${function:Send-RuleCommand}
    $sent.OnEnd = {
        param($Result)
        if ($Result -ne 'Failed') { & $send @tell }
    }.GetNewClosure()
}
