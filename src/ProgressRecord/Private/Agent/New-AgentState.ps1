function New-AgentState {
    <#
    .SYNOPSIS
        Builds the state of the PC from one round: speeds, downloads and the focus download.

    .DESCRIPTION
        The state is what the displays show and what the rules read. It holds:

        - Time       when the round ran
        - NetMbps, PeakMbps, DiskMBps
                     from the collector
        - Items      every progress item of every adapter
        - Focus      the download the display shows and the buttons act on
        - Status     idle, waiting, downloading, paused, done or failed (from Focus).
                     Another PC can also be offline or lost (Update-ComputerStatus)
        - TimeLeft   time left of Focus, from the speed of that download itself, or $null
        - Actions    the buttons that make sense now: what the focus adapter supports
                     and what fits the status (no Pause on a paused download)
        - FreeSpace  per drive its free Bytes and the Time of that read, from the collector
        - SpeedsRead false when the network or disk speed could not be read
        - SignedIn   who is signed in on another PC, with the Time of that read. Or $null
        - Unread     the adapters that could not be read, so their downloads can be missing
                     or old. The rules do nothing then

        Invoke-AgentRound adds Activity to the state of the central PC, when the rule that
        needs it is on (Get-UserActivity). Invoke-RuleRound adds Notices, the texts of the
        rules for the display, and Countdown, the seconds left before a rule acts.

        The focus download is the unfinished one with the most bytes left. A download
        with an unknown size comes after the ones with a known size. A paused or waiting
        download that has no buttons comes last: a game that stays paused in Steam for weeks
        would otherwise hide a download that runs. When nothing is unfinished, a failed
        download comes before a finished one, so an error stays visible. Of the finished ones
        the last one that finished is shown.

    .PARAMETER Collector
        The collector, updated for this round. Its Downloads get the bytes of this round, and
        its Finished the downloads that are done.

    .PARAMETER Items
        The progress items of every adapter.

    .PARAMETER Adapters
        The adapters, used to look up what the focus download supports.

    .PARAMETER Unread
        The names of the adapters that could not be read (Read-AdapterProgress).

    .PARAMETER Time
        When the downloads were read. For another PC that is the time of its last answer,
        so the same answer doesn't count twice in the speed of a download.

    .EXAMPLE
        $state = New-AgentState -Collector $collector -Items $items -Adapters $adapters
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds an object in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [AllowEmptyCollection()]
        [object[]]$Items = @(),

        [AllowEmptyCollection()]
        [object[]]$Adapters = @(),

        [AllowEmptyCollection()]
        [string[]]$Unread = @(),

        [datetime]$Time = (Get-Date)
    )

    $items = @($Items | Where-Object { $null -ne $_ })
    # Every download, not only the focus: another one that becomes the focus then has its time left right away
    Add-DownloadSample -Downloads $Collector.Downloads -Items $items -Time $Time

    $withButtons = @($Adapters | Where-Object { @($_.Supports).Count -gt 0 } | ForEach-Object { $_.Name })
    $unfinished = @($items | Where-Object { $_.Status -in 'Downloading', 'Waiting', 'Paused' })
    # The last one that finished comes first. Kept every round, also while another download runs.
    # One that is missing keeps its place: when a source can't be read for a moment, its old
    # download would otherwise count as the last one. Of those the last 50 are kept
    $done = @($items | Where-Object Status -EQ 'Done')
    $doneKeys = @($done | ForEach-Object { "$($_.Source)|$($_.Id)" })
    $busyKeys = @($items | Where-Object Status -NE 'Done' | ForEach-Object { "$($_.Source)|$($_.Id)" })
    $gone = @($Collector.Finished | Where-Object { $_ -and $_ -notin $doneKeys -and $_ -notin $busyKeys } | Select-Object -First 50)
    $Collector.Finished = @(
        $doneKeys | Where-Object { $_ -notin $Collector.Finished }
        $Collector.Finished | Where-Object { $_ -in $doneKeys -or $_ -in $gone }
    )
    $lastDone = $Collector.Finished | Where-Object { $_ -in $doneKeys } | Select-Object -First 1

    $focus = if ($unfinished) {
        $unfinished |
            Sort-Object -Property @{ Expression = { $_.Status -eq 'Downloading' -or $_.Source -in $withButtons }; Descending = $true },
            @{ Expression = { $null -ne $_.BytesTotal }; Descending = $true },
            @{ Expression = { if ($null -ne $_.BytesTotal) { $_.BytesTotal - $_.BytesDone } else { 0 } }; Descending = $true } |
            Select-Object -First 1
    }
    else {
        @($items | Where-Object Status -EQ 'Failed') +
        @($done | Where-Object { "$($_.Source)|$($_.Id)" -eq $lastDone }) | Select-Object -First 1
    }

    $status = if ($focus) { $focus.Status.ToLowerInvariant() } else { 'idle' }

    $timeLeft = $null
    if ($focus -and $focus.Status -eq 'Downloading') {
        if ($null -ne $focus.TimeLeft) {
            $timeLeft = $focus.TimeLeft
        }
        elseif ($null -ne $focus.BytesTotal) {
            $samples = $Collector.Downloads["$($focus.Source)|$($focus.Id)"]
            $timeLeft = Get-TimeLeft -Samples @($samples) -BytesLeft ([math]::Max([long]0, $focus.BytesTotal - $focus.BytesDone))
        }
    }

    $actions = @()
    if ($focus) {
        $adapter = $Adapters | Where-Object { $_.Name -eq $focus.Source } | Select-Object -First 1
        $fits = switch ($focus.Status) {
            'Downloading' { 'Pause', 'Cancel' }
            'Waiting' { 'Pause', 'Cancel' }
            'Paused' { 'Resume', 'Cancel' }
            default { @() }
        }
        if ($adapter) {
            $actions = @($fits | Where-Object { $_ -in @($adapter.Supports) })
        }
    }

    [ordered]@{
        Time      = Get-Date
        NetMbps   = $Collector.NetMbps
        PeakMbps  = $Collector.Peak
        DiskMBps  = $Collector.DiskMBps
        Items     = $items
        Focus     = $focus
        Status     = $status
        TimeLeft   = $timeLeft
        Actions    = $actions
        FreeSpace  = $Collector.FreeSpace
        SpeedsRead = $Collector.SpeedsRead
        SignedIn   = $Collector.SignedIn
        Unread     = $Unread
    }
}
