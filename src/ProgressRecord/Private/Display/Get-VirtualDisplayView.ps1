function Get-VirtualDisplayView {
    <#
    .SYNOPSIS
        Works out what the virtual display shows for one JSON line.

    .DESCRIPTION
        The window only shows what this function returns, so the Pester tests of this
        function test what the window shows. It only reads the JSON line, never the
        agent's objects: when the window shows the line right, the ESP32 can too.

        Returns a hashtable with the texts, the bar values (0 to 100, -1 when unknown),
        the network speed for the graph, which buttons to show and the id of the download,
        which the buttons send back with their command. A line that is not
        valid JSON gives a view with "No data" and no buttons.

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

    $view = @{
        Valid           = $false
        NetMbps         = 0.0
        NetText         = '-'
        PeakText        = '-'
        DiskText        = '-'
        Name            = ''
        Id              = ''
        StatusText      = 'No data'
        DownloadText    = ''
        DownloadPercent = -1
        InstallText     = ''
        InstallPercent  = -1
        EtaText         = ''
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

    $view.Valid = $true
    $view.NetMbps = [math]::Max(0.0, [double]$data.net)
    $view.NetText = ([double]$data.net).ToString('0.0', $invariant) + ' Mbps'
    $view.PeakText = 'Peak ' + ([double]$data.peak).ToString('0.0', $invariant) + ' Mbps'
    $view.DiskText = 'Disk ' + ([double]$data.disk).ToString('0.0', $invariant) + ' MB/s'
    $view.Name = [string]$data.name
    $view.Id = [string]$data.id
    $view.DryRun = [bool]$data.dryRun

    $view.StatusText = switch ([string]$data.status) {
        'idle' { 'No downloads' }
        'waiting' { 'Waiting' }
        'downloading' { 'Downloading' }
        'paused' { 'Paused' }
        'done' { 'Done' }
        'failed' { 'Failed' }
        default { [string]$data.status }
    }

    if ($data.status -ne 'idle' -and [double]$data.dlDone -ge 0) {
        $done = [double]$data.dlDone
        $total = [double]$data.dlTotal
        if ($total -gt 0) {
            $view.DownloadText = '{0} of {1}' -f (Format-Size $done), (Format-Size $total)
            $view.DownloadPercent = [int][math]::Min(100, [math]::Floor($done / $total * 100))
        }
        else {
            $view.DownloadText = '{0} of unknown' -f (Format-Size $done)
        }
    }

    if ([double]$data.install -ge 0) {
        $view.InstallPercent = [int][math]::Min(100, [double]$data.install)
        $view.InstallText = 'Install ' + $view.InstallPercent + ' %'
    }
    elseif ($data.status -ne 'idle') {
        $view.InstallText = 'Install unknown'
    }

    if ([double]$data.eta -ge 0) {
        $time = [timespan]::FromSeconds([double]$data.eta)
        # Total hours, so a time over a day is not cut back to the hours of the last day
        $view.EtaText = if ($time.TotalHours -ge 1) {
            [math]::Floor($time.TotalHours).ToString($invariant) + $time.ToString('\:mm\:ss', $invariant) + ' left'
        }
        else {
            $time.ToString('m\:ss', $invariant) + ' left'
        }
    }
    elseif ($data.status -in 'downloading', 'waiting') {
        $view.EtaText = 'Time left unknown'
    }

    $actions = @($data.actions)
    $view.ShowPause = 'Pause' -in $actions
    $view.ShowResume = 'Resume' -in $actions
    $view.ShowCancel = 'Cancel' -in $actions

    $view
}
