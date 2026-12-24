function Invoke-DisplayCommand {
    <#
    .SYNOPSIS
        Handles one button press from the display.

    .DESCRIPTION
        The same checks for the central PC and for the other PCs. The command only goes to
        the adapter (Invoke-AdapterAction) when:

        - its id is still the focus download, so the one that was on the screen
        - it is one of the actions that make sense now
        - the PC answers. An offline or lost PC has no actions

        Otherwise it is ignored, and the log says why. In a dry run it is only logged.

    .PARAMETER Command
        The text from the display, for example 'PAUSE <id>'.

    .PARAMETER State
        The state of the PC the command is for (New-AgentState). $null for a PC that
        never answered.

    .PARAMETER Adapters
        The adapters of that PC.

    .PARAMETER Source
        The name of the display in the log.

    .PARAMETER DryRun
        Only log what would happen.

    .EXAMPLE
        Invoke-DisplayCommand -Command "PAUSE $id" -State $state -Adapters $adapters -Source 'Display Virtual'
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Command,

        [Parameter(Mandatory)]
        [AllowNull()]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [Parameter(Mandatory)]
        [string]$Source,

        [switch]$DryRun
    )

    $parsed = ConvertFrom-DisplayCommand -Command $Command
    if (-not $parsed) { return }
    $action = $parsed.Action

    $focus = if ($State) { $State.Focus }
    # Only the download that was on the screen: when another one became the focus
    # since the button was pressed, the command is not passed on to it
    if (-not $focus -or $parsed.Id -ne $focus.Id) {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, the download is no longer on the display" -Data ([ordered]@{ Id = $parsed.Id })
        return
    }
    if ($State.Status -in 'offline', 'lost') {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, the PC of this download doesn't answer" -Data ([ordered]@{ Id = $parsed.Id })
        return
    }
    if ($action -notin $State.Actions) {
        Write-ProgressRecordLog -Source $Source -Message "$action ignored, it does not fit the current download"
        return
    }

    $adapter = $Adapters | Where-Object { $_.Name -eq $focus.Source } | Select-Object -First 1
    if (-not $adapter) {
        Write-ProgressRecordLog -Level Warning -Source $Source -Message "$action ignored, no adapter named '$($focus.Source)'"
        return
    }
    # In a dry run the action is only logged. -Confirm:$false: never ask in the console while the window runs
    $null = Invoke-AdapterAction -Adapter $adapter -Action $action -Id $focus.Id -Name $focus.Name -WhatIf:$DryRun -Confirm:$false
}
