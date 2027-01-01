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
            notice   a text of the rules, like 'Low disk space on C: 4.2 GB free'. Empty when
                     there is none
            countdown  seconds left before a rule turns this PC off. The display then shows a
                     button to keep it on, which sends KEEP with the name of the PC
            ready    the groups that are done, like 'Office ready, 1 PC offline'. With more
                     than one group there is '; ' between them. Empty when there is none
            pc       name of the PC the keys above are about, except dryRun and ready
            pcs      every PC, for the overview: name, group, status, net, dlDone, dlTotal,
                     eta, notice and countdown, always in the order of the config

        The status of another PC can also be offline, lost or off. Numbers have one decimal and
        always a decimal point, also on a Dutch Windows. An unknown number is -1, like
        PercentComplete of the PowerShell ProgressRecord.

    .PARAMETER Computers
        Every PC, the central one first. Each one is a hashtable with Name, Group and
        State (New-AgentState). A PC without a state, because it never answered or its
        state couldn't be built, is offline.

    .PARAMETER Selected
        The name of the PC to show the details of. Without it, or with an unknown name,
        that is the first PC.

    .PARAMETER Ready
        The text of the groups that are done (Update-GroupNotice).

    .PARAMETER DryRun
        Dry run: the display shows that actions are only logged.

    .EXAMPLE
        ConvertTo-ProgressRecordLine -Computers $computers -Selected 'PR-VM01'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [object[]]$Computers,

        [string]$Selected,

        [string]$Ready,

        [switch]$DryRun
    )

    $rows = @(foreach ($computer in $Computers) {
            $state = $computer.State
            $focus = if ($state) { $state.Focus }
            $row = [ordered]@{
                name    = [string]$computer.Name
                group   = [string]$computer.Group
                status  = if ($state) { [string]$state.Status } else { 'offline' }
                net     = [math]::Round([double]$state.NetMbps, 1)
                dlDone  = -1
                dlTotal = -1
                eta     = -1
                notice  = @(if ($state) { $state.Notices }) -join ', '
                countdown = if ($state -and $null -ne $state.Countdown) { [int]$state.Countdown } else { -1 }
            }
            if ($focus) {
                $row.dlDone = [math]::Round($focus.BytesDone / 1MB, 1)
                if ($null -ne $focus.BytesTotal) { $row.dlTotal = [math]::Round($focus.BytesTotal / 1MB, 1) }
            }
            if ($state -and $null -ne $state.TimeLeft) {
                $row.eta = [long][math]::Ceiling($state.TimeLeft.TotalSeconds)
            }
            $row
        })

    $index = 0
    for ($i = 0; $i -lt $rows.Count; $i++) {
        if ($rows[$i].name -eq $Selected) { $index = $i; break }
    }
    $state = $Computers[$index].State
    $focus = if ($state) { $state.Focus }
    $shown = $rows[$index]

    $line = [ordered]@{
        net     = $shown.net
        peak    = [math]::Round([double]$state.PeakMbps, 1)
        disk    = [math]::Round([double]$state.DiskMBps, 1)
        dlDone  = $shown.dlDone
        dlTotal = $shown.dlTotal
        install = -1
        eta     = $shown.eta
        status  = $shown.status
        name    = if ($focus) { [string]$focus.Name } else { '' }
        id      = if ($focus) { [string]$focus.Id } else { '' }
        actions = [string[]]@(if ($state) { $state.Actions })
        dryRun  = [bool]$DryRun
        notice  = $shown.notice
        countdown = $shown.countdown
        ready   = $Ready
        pc      = $shown.name
        pcs     = $rows
    }

    $line | ConvertTo-Json -Compress -Depth 3
}
