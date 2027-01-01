function ConvertTo-SteamProgressItem {
    <#
    .SYNOPSIS
        Turns one read of Steam (from Get-SteamDownloadInfo) into progress items.

    .DESCRIPTION
        Only a download that Steam has started counts. A game that only has an update
        waiting is not a download, it can stay like that for weeks.

        Bytes and total are the size on the disk, because that is what can be measured:

        - While a download runs, the bytes steam.exe writes between two reads are added to it.
        - Steam saves the real number at a pause, so from then on that one is used.
        - An agent that starts halfway takes everything steam.exe has written since it
          started. When Steam worked on another download too since then, or when it is more
          than the total, that would be too much. Then the number Steam saved last is used,
          which can be too low until the next pause.
        - It never goes over the total. steam.exe also writes a little of its own, and
          Workshop items that download at the same time are counted with the game.

        The status:

        - Downloading  Steam runs and gives no reason why the download stopped
        - Paused       paused in Steam, another download was moved in front of it (Steam
                       saves the same reason for both), or Steam is closed
        - Waiting      no connection, the disk is busy, or another download goes first
        - Failed       any other reason, for example a disk error
        - Done         finished, and this adapter saw it unfinished before

    .PARAMETER Info
        What Get-SteamDownloadInfo returned.

    .PARAMETER Memory
        The adapter's memory of the earlier reads, empty at the start. Updated by this function.

    .PARAMETER Now
        The time of this read.

    .EXAMPLE
        ConvertTo-SteamProgressItem -Info (Get-SteamDownloadInfo) -Memory $memory -Now (Get-Date)
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [pscustomobject]$Info,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    # StateFlags is a set of flags, a finished game that runs or is shared has more than one
    $fullyInstalled = 4
    $sharedOnly = 64
    $updateStarted = 1024
    $redistributables = '228980'
    # UpdateResult says why a download stopped. Only 0 and 4 were seen in a real download,
    # the others come from the names in the Steam headers
    $pausedResults = 2, 3, 4, 16, 36
    $waitingResults = 6, 7, 14, 19, 20, 21

    $firstRead = -not $Memory.Contains('Apps')
    if ($firstRead) { $Memory.Apps = @{} }
    $running = $null -ne $Info.ProcessStarted

    # New bytes since the last read. A new steam.exe starts counting at 0 again
    $newBytes = [long]0
    $seconds = 0.0
    if ($running -and $Memory.ProcessStarted -eq $Info.ProcessStarted) {
        $newBytes = [math]::Max([long]0, $Info.Written - $Memory.Written)
        $seconds = ($Now - $Memory.Time).TotalSeconds
    }
    $Memory.ProcessStarted = $Info.ProcessStarted
    $Memory.Written = $Info.Written
    $Memory.Time = $Now

    # A file that can't be read for a moment must not make its download disappear
    $apps = @(foreach ($app in $Info.Apps) {
            if ($app.Readable) { $app }
            elseif ($Memory.Apps.Contains($app.AppId)) { $Memory.Apps[$app.AppId].App }
        })
    $started = @($apps | Where-Object { ($_.StateFlags -band $updateStarted) -and $_.BytesToStage -gt 0 })

    # The shared parts of a game (like DirectX) download together with it as a game of their
    # own. The total of the game already has their bytes, so they must not count twice
    $shared = @($started | Where-Object { $_.AppId -eq $redistributables -or ($_.StateFlags -band $sharedOnly) })
    if ($shared -and $shared.Count -lt $started.Count) {
        foreach ($app in $shared) { $Memory.Apps.Remove($app.AppId) }
        $apps = @($apps | Where-Object { $_.AppId -notin $shared.AppId })
        $started = @($started | Where-Object { $_.AppId -notin $shared.AppId })
    }

    # Steam downloads one game at a time. That stays the same one until it stops, so a game
    # that is added to the queue can't take its bytes. At the start it is the last file that changed
    $active = $null
    if ($running) {
        $candidates = @($started | Where-Object { $_.UpdateResult -eq 0 })
        $active = $candidates | Where-Object { $_.AppId -eq $Memory.Active } | Select-Object -First 1
        if (-not $active) {
            $active = $candidates | Sort-Object -Property Changed -Descending | Select-Object -First 1
        }
    }
    # What was written up to the change belongs to the download before
    if ($active -and $Memory.Active -and $active.AppId -ne $Memory.Active) { $newBytes = [long]0 }
    $Memory.Active = if ($active) { $active.AppId }

    foreach ($app in $apps) {
        $known = $Memory.Apps[$app.AppId]
        $unfinished = $app.AppId -in $started.AppId

        if (-not $unfinished) {
            # Finished before the agent started, or stopped for good without an install
            if (-not $known -or -not ($app.StateFlags -band $fullyInstalled)) {
                $Memory.Apps.Remove($app.AppId)
                continue
            }
            $known.App = $app
            $known.Finished = $true
            $known.Bytes = $known.Total
            $status = 'Done'
            $speed = 0.0
        }
        else {
            if (-not $known -or $known.Finished -or $known.Total -ne $app.BytesToStage) {
                $bytes = $app.BytesStaged
                if ($firstRead -and $app.AppId -eq $active.AppId) {
                    $others = @($apps | Where-Object {
                            $_.AppId -ne $app.AppId -and $_.BytesToStage -gt 0 -and
                            (($_.StateFlags -band $updateStarted) -or $_.Updated -ge $Info.ProcessStarted)
                        })
                    if (-not $others -and $Info.Written -le $app.BytesToStage) { $bytes = [math]::Max($bytes, $Info.Written) }
                }
                $known = @{ Total = $app.BytesToStage; Bytes = $bytes; Finished = $false }
                $Memory.Apps[$app.AppId] = $known
            }
            $known.App = $app

            $status = if (-not $running -or $app.UpdateResult -in $pausedResults) { 'Paused' }
            elseif ($app.AppId -eq $active.AppId) { 'Downloading' }
            elseif ($app.UpdateResult -eq 0 -or $app.UpdateResult -in $waitingResults) { 'Waiting' }
            else { 'Failed' }

            $speed = 0.0
            if ($status -eq 'Downloading') {
                $known.Bytes = [math]::Max($known.Bytes + $newBytes, $app.BytesStaged)
                if ($seconds -gt 0) { $speed = $newBytes / $seconds }
            }
            elseif ($running) {
                $known.Bytes = $app.BytesStaged
            }
            $known.Bytes = [math]::Min($known.Bytes, $known.Total)
        }

        $name = if ($app.Name) { $app.Name } else { "Steam app $($app.AppId)" }
        New-ProgressItem -Id $app.AppId -Source 'Steam' -Name $name -Status $status -BytesDone $known.Bytes -BytesTotal $known.Total -Speed $speed -IsDone ($status -eq 'Done') -Drive $app.Drive
    }

    $current = @($Info.Apps | ForEach-Object { $_.AppId })
    foreach ($id in @($Memory.Apps.Keys)) {
        if ($id -notin $current) { $Memory.Apps.Remove($id) }
    }
}
