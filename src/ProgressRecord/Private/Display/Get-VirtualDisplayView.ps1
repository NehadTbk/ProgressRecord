function Get-VirtualDisplayView {
    <#
    .SYNOPSIS
        Works out what the virtual display shows for one JSON line.

    .DESCRIPTION
        The window only shows what this function returns, so the Pester tests of this
        function test what the window shows. It only reads the JSON line, never the
        agent's objects: when the window shows the line right, the ESP32 can too.

        Returns a hashtable for the detail screen of one PC (Pc), with the texts, the bar
        values (0 to 100, -1 when unknown), which buttons to show and the id of the
        download, which the buttons send back with their command. A line that is not
        valid JSON gives a view with "No data" and no buttons.

        Computers has one row per PC for the overview: Name, StatusText, StatusColor,
        NetMbps (also for the graph of that PC), NetText, DownloadText, DownloadPercent,
        EtaText, NoticeText and ShowKeepOn.

        ReadyText names the groups that are done, for the overview.

        Numbers use a decimal point, the same as on the ESP32.

    .PARAMETER Line
        One JSON line from ConvertTo-ProgressRecordLine.

    .EXAMPLE
        $view = Get-VirtualDisplayView -Line $line
        $view.NetText
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Line
    )

    $invariant = [cultureinfo]::InvariantCulture

    function Format-Size([double]$MB) {
        if ($MB -ge 1024) { ($MB / 1024).ToString('0.0', $invariant) + ' GB' }
        else { $MB.ToString('0', $invariant) + ' MB' }
    }

    function Get-StatusLook([string]$Status) {
        switch ($Status) {
            'idle' { 'No downloads', 'Gray' }
            'waiting' { 'Waiting', 'DimGray' }
            'downloading' { 'Downloading', 'SteelBlue' }
            'paused' { 'Paused', 'DarkOrange' }
            'done' { 'Done', 'SeaGreen' }
            'failed' { 'Failed', 'Firebrick' }
            'offline' { 'Offline', 'Gray' }
            'lost' { 'Lost', 'Firebrick' }
            'off' { 'Turned off', 'Gray' }
            default { $Status, 'Black' }
        }
    }

    # The keys that a row of the overview and the detail screen have in common
    function Get-CommonView([object]$Data) {
        $look = Get-StatusLook -Status $Data.status
        $common = @{
            StatusText      = $look[0]
            StatusColor     = $look[1]
            NetMbps         = [math]::Max(0.0, [double]$Data.net)
            # An old speed of a PC that doesn't answer would look like a real one
            NetText         = if ($Data.status -in 'offline', 'lost', 'off') { '-' } else { ([double]$Data.net).ToString('0.0', $invariant) + ' Mbps' }
            DownloadText    = ''
            DownloadPercent = -1
            EtaText         = ''
            NoticeText      = [string]$Data.notice
            ShowKeepOn      = $null -ne $Data.countdown -and [double]$Data.countdown -ge 0
        }

        if ([double]$Data.dlDone -ge 0) {
            $done = [double]$Data.dlDone
            $total = [double]$Data.dlTotal
            if ($total -gt 0) {
                $common.DownloadText = '{0} of {1}' -f (Format-Size $done), (Format-Size $total)
                $common.DownloadPercent = [int][math]::Min(100, [math]::Floor($done / $total * 100))
            }
            else {
                $common.DownloadText = '{0} of unknown' -f (Format-Size $done)
            }
        }

        if ([double]$Data.eta -ge 0) {
            $time = [timespan]::FromSeconds([double]$Data.eta)
            # Total hours, so a time over a day is not cut back to the hours of the last day
            $common.EtaText = if ($time.TotalHours -ge 1) {
                [math]::Floor($time.TotalHours).ToString($invariant) + $time.ToString('\:mm\:ss', $invariant) + ' left'
            }
            else {
                $time.ToString('m\:ss', $invariant) + ' left'
            }
        }
        elseif ($Data.status -in 'downloading', 'waiting') {
            $common.EtaText = 'Time left unknown'
        }
        $common
    }

    $view = @{
        Valid           = $false
        Pc              = ''
        Computers       = @()
        NetMbps         = 0.0
        NetText         = '-'
        PeakText        = '-'
        DiskText        = '-'
        Name            = ''
        Id              = ''
        StatusText      = 'No data'
        StatusColor     = 'Gray'
        DownloadText    = ''
        DownloadPercent = -1
        InstallText     = ''
        InstallPercent  = -1
        EtaText         = ''
        NoticeText      = ''
        ReadyText       = ''
        ShowKeepOn      = $false
        ShowPause       = $false
        ShowResume      = $false
        ShowCancel      = $false
        DryRun          = $false
    }

    try {
        $data = $Line | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        return $view
    }
    if ($null -eq $data -or $null -eq $data.status) {
        return $view
    }

    $common = Get-CommonView -Data $data
    foreach ($key in $common.Keys) { $view[$key] = $common[$key] }

    $view.Valid = $true
    $view.Pc = [string]$data.pc
    $view.Computers = @(foreach ($computer in $data.pcs) {
            $row = Get-CommonView -Data $computer
            $row.Name = [string]$computer.name
            $row
        })
    $view.PeakText = 'Peak ' + ([double]$data.peak).ToString('0.0', $invariant) + ' Mbps'
    $view.DiskText = 'Disk ' + ([double]$data.disk).ToString('0.0', $invariant) + ' MB/s'
    $view.Name = [string]$data.name
    $view.Id = [string]$data.id
    $view.DryRun = [bool]$data.dryRun
    $view.ReadyText = [string]$data.ready

    if ([double]$data.install -ge 0) {
        $view.InstallPercent = [int][math]::Min(100, [double]$data.install)
        $view.InstallText = 'Install ' + $view.InstallPercent + ' %'
    }
    elseif ($view.DownloadText) {
        $view.InstallText = 'Install unknown'
    }

    $actions = @($data.actions)
    $view.ShowPause = 'Pause' -in $actions
    $view.ShowResume = 'Resume' -in $actions
    $view.ShowCancel = 'Cancel' -in $actions

    $view
}
