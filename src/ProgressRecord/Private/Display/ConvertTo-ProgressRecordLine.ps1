function ConvertTo-ProgressRecordLine {
    <#
    .SYNOPSIS
        Turns the agent state into the JSON line both displays get every second.

    .DESCRIPTION
        One compressed JSON line, always with the same keys in the same order, so the
        firmware on the ESP32 (M6) can rely on them:

            net      network speed in Mbps
            peak     highest network speed since the start, in Mbps
            disk     disk write speed in MB/s
            dlDone   MB downloaded of the focus download
            dlTotal  total MB of the focus download
            install  install progress in percent
            eta      seconds left
            status   idle, waiting, downloading, paused, done or failed
            name     name of the focus download
            id       id of the focus download
            actions  the buttons to show: Pause, Resume and/or Cancel
            dryRun   true when actions are only logged

        Numbers have one decimal and always a decimal point, also on a Dutch Windows.
        An unknown number is -1, like PercentComplete of the PowerShell ProgressRecord.

    .PARAMETER State
        The state from New-AgentState.

    .EXAMPLE
        ConvertTo-ProgressRecordLine -State $state
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State
    )

    $focus = $State.Focus

    $dlDone = -1
    $dlTotal = -1
    $name = ''
    $id = ''
    if ($focus) {
        $dlDone = [math]::Round($focus.BytesDone / 1MB, 1)
        if ($null -ne $focus.BytesTotal) { $dlTotal = [math]::Round($focus.BytesTotal / 1MB, 1) }
        if ($focus.Name) { $name = [string]$focus.Name }
        $id = [string]$focus.Id
    }

    $eta = -1
    if ($null -ne $State.TimeLeft) {
        $eta = [long][math]::Ceiling($State.TimeLeft.TotalSeconds)
    }

    $line = [ordered]@{
        net     = [math]::Round([double]$State.NetMbps, 1)
        peak    = [math]::Round([double]$State.PeakMbps, 1)
        disk    = [math]::Round([double]$State.DiskMBps, 1)
        dlDone  = $dlDone
        dlTotal = $dlTotal
        install = -1
        eta     = $eta
        status  = [string]$State.Status
        name    = $name
        id      = $id
        actions = [string[]]@($State.Actions)
        dryRun  = [bool]$State.DryRun
    }

    $line | ConvertTo-Json -Compress
}
