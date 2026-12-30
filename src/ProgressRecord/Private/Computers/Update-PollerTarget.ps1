function Update-PollerTarget {
    <#
    .SYNOPSIS
        Works one new sample of another PC into its speeds, downloads and state.

    .DESCRIPTION
        Adds the speeds and the free space to the collector of the PC, gives each answer to its adapter and
        builds its state, the same way as for the central PC. When a source could not be
        read, its downloads of the last time stay.

        Each part that fails is logged when it starts and when it is over. When no
        part could be read, the PC counts as offline or lost and nothing else changes.

        When only the speeds fail, the PC is connected again once. When they also fail on
        the new connection, the speed counters of that PC are the problem and connecting
        again would not help.

    .PARAMETER Target
        The PC, one of the Targets of New-ComputerPoller.

    .PARAMETER Sample
        What Read-ComputerSample returned.

    .EXAMPLE
        Update-PollerTarget -Target $target -Sample $sample
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Target,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Sample
    )

    $Target.Broken = $Sample.Broken
    if (-not $Sample.Answered) {
        # Once. A PC that was online gets the reason with its new status, see below
        if ($Target.Logged.Add('NoRead') -and $Target.Status -ne 'online') {
            Write-ProgressRecordLog -Level Error -Source "Computer $($Target.Name)" -Message "Could not read $($Sample.Errors -join '; ')"
        }
        Update-ComputerStatus -Target $Target -Answered $false -Reason ($Sample.Errors -join '; ')
        return
    }
    Update-ComputerStatus -Target $Target -Answered $true

    if (-not $Sample.Broken) {
        $Target.NoSpeeds = $false
    }
    elseif ($Sample.SourcesAnswered) {
        # Broken while the downloads could be read: only the speeds fail
        if ($Target.FirstRead) { $Target.NoSpeeds = $true }
        if ($Target.NoSpeeds) { $Target.Broken = $false }
    }
    $Target.FirstRead = $false

    # A source that failed and has no new answer yet still counts as failing: after connecting
    # again, the first read on that PC starts without the old error
    $failing = @($Sample.Errors | ForEach-Object { ($_ -split ':')[0] }) +
        @($Target.Failing | Where-Object { $_ -in $Sample.Pending })
    $new = @($Sample.Errors | Where-Object { ($_ -split ':')[0] -notin $Target.Failing })
    if ($new) {
        Write-ProgressRecordLog -Level Error -Source "Computer $($Target.Name)" -Message "Could not read $($new -join '; ')"
    }
    $again = @($Target.Failing | Where-Object { $_ -notin $failing })
    if ($again) {
        Write-ProgressRecordLog -Source "Computer $($Target.Name)" -Message "Reading works again: $($again -join ', ')"
    }
    $Target.Failing = $failing

    Add-CollectorSample -Collector $Target.Collector -NetBytes $Sample.NetBytes -DiskBytes $Sample.DiskBytes -Failed:(-not $Sample.SpeedsRead)
    if ($null -ne $Sample.SignedIn) { $Target.Collector.SignedIn = @{ Users = $Sample.SignedIn; Time = [datetime]::UtcNow } }

    foreach ($drive in $Sample.FreeSpace.Keys) {
        $Target.Collector.FreeSpace[$drive] = @{ Bytes = $Sample.FreeSpace[$drive]; Time = [datetime]::UtcNow }
    }

    foreach ($name in $Sample.Sources.Keys) {
        $answer = $Sample.Sources[$name]
        $Target.Latest[$name].Data = $answer.Data
        $Target.Latest[$name].Time = $answer.Time
        # A slow source answers on its own time. With that time, old bytes of another source
        # would count as a new reading for the time left
        if (-not $answer.Slow) { $Target.ReadAt = $answer.Time }
    }
    $read = Read-AdapterProgress -Adapters $Target.Adapters -ComputerName $Target.Name
    $Target.Items = $read.Items
    # The adapter of a source that failed on that PC only sees that there is no new answer
    $failed = @(Get-DownloadSource | Where-Object { $_.Title -in $failing } | ForEach-Object { $_.Name })
    $unread = @(@($read.Unread) + $failed | Select-Object -Unique)

    $readAt = if ($Target.ReadAt) { $Target.ReadAt } else { Get-Date }
    $Target.State = New-AgentState -Collector $Target.Collector -Items $Target.Items -Adapters $Target.Adapters -Unread $unread -Time $readAt
}
