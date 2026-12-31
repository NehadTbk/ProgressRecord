function Update-GroupNotice {
    <#
    .SYNOPSIS
        Works out which PC groups are ready, and returns the text for the display.

    .DESCRIPTION
        A group is ready when at least one of its PCs finished a download (Update-DoneMemory)
        and nothing holds it back:

        - a PC that still downloads
        - a download that failed, also before the agent started. It would look ready while
          something is missing
        - a PC that was lost during a download, nobody knows how that goes

        A PC that the rule ShutdownWhenDone turned off, or that was turned off after its last
        download, is done. One that is offline without a finished download is counted in the
        text, like 'Office ready, 1 PC offline'.

        When a source of a PC can't be read for a moment, the last text of its group stays, at
        most 30 seconds. A download that another source does show still holds it back.

        A group with only the central PC gets no text: its row in the overview already says it.

        Call it after Invoke-RuleRound, that fills in the state of every PC. It does nothing
        to a PC, so it also runs for a group without rules and in a dry run.

    .PARAMETER Engine
        The rules from New-RuleEngine. Its Groups keeps per group the last Text, and UnknownAt:
        since when a PC of it can't be read.

    .EXAMPLE
        $ready = Update-GroupNotice -Engine $engine
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Engine
    )

    $keepSeconds = 30
    # The time of this round
    $now = $Engine.LastRound

    # The keys ignore upper and lower case, the config does that too
    $groups = [ordered]@{}
    foreach ($computer in $Engine.Computers) {
        if (-not $groups.Contains($computer.Group)) { $groups[$computer.Group] = [System.Collections.Generic.List[object]]::new() }
        $groups[$computer.Group].Add($computer)
    }

    $texts = foreach ($name in $groups.Keys) {
        if (-not ($groups[$name] | Where-Object { -not $_.IsCentral })) { continue }
        $done = 0
        $offline = 0
        $hold = $false
        $unknown = $false
        foreach ($computer in $groups[$name]) {
            $memory = $computer.Done
            if ($computer.Ready) { Update-DoneMemory -State $computer.State -Memory $memory -WithButtons $computer.WithButtons }
            $status = if ($computer.State) { $computer.State.Status } else { 'offline' }

            if ($status -eq 'lost' -or ($computer.State.Items | Where-Object { $_.Status -eq 'Failed' })) { $hold = $true }
            elseif ($computer.Ready) {
                if ($memory.Busy) { $hold = $true } elseif ($memory.Finished) { $done++ }
            }
            elseif ($status -in 'offline', 'off') {
                if ($memory.Finished -and -not $memory.Busy) { $done++ } elseif ($status -eq 'offline') { $offline++ }
            }
            else {
                $unknown = $true
                $busy = $computer.State.Items | Where-Object {
                    $_.Status -in 'Downloading', 'Waiting' -or ($_.Status -eq 'Paused' -and $_.Source -in $computer.WithButtons)
                }
                if ($busy) { $hold = $true }
            }
        }

        if (-not $Engine.Groups[$name]) { $Engine.Groups[$name] = @{ Text = ''; UnknownAt = $null } }
        $group = $Engine.Groups[$name]
        if (-not $unknown) { $group.UnknownAt = $null } elseif (-not $group.UnknownAt) { $group.UnknownAt = $now }

        $text = if ($hold) { '' }
        elseif ($unknown) { if (($now - $group.UnknownAt).TotalSeconds -lt $keepSeconds) { $group.Text } else { '' } }
        elseif ($done -eq 0) { '' }
        elseif ($offline -eq 0) { "$name ready" }
        else { "$name ready, $offline $(if ($offline -eq 1) { 'PC' } else { 'PCs' }) offline" }

        if ($text -and $text -ne $group.Text) { Write-ProgressRecordLog -Source 'Groups' -Message $text }
        $group.Text = $text
        if ($text) { $text }
    }
    @($texts) -join '; '
}
