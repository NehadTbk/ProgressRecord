function Test-LowDiskSpace {
    <#
    .SYNOPSIS
        Works out which drives are low on space, and which downloads the rule LowDiskSpace must hold.

    .DESCRIPTION
        Only looks at drives with a download that runs, or that a rule paused. A drive is low
        below MinFreeGB, and stays that until there is MarginGB more. Otherwise the downloads
        would stop and start all the time around the limit. When the space can't be read, the
        last answer stays.

        On a low drive every running download that can be paused is held, except one that
        the user resumed or that Windows refused to pause. Those are left alone until there is
        enough space again.

        Returns $true while there is something to hold, or to resume. A low drive with only
        downloads that can't be paused gives no action, only a notice. The memory gets:

        - Hold    the progress items to hold
        - Low     the drives that are low, with their free bytes
        - Notice  the text for the display, or $null
        - Reason  the same for the log

        A drive that becomes low, or that has enough space again, is logged here. That is also
        logged in a dry run.

    .PARAMETER State
        The state of the PC (New-AgentState), with the FreeSpace of its collector.

    .PARAMETER Memory
        The hashtable described above, empty the first time. Updated by this function.

    .PARAMETER Pauses
        The memory of the paused downloads of this PC (Update-PauseMemory).

    .PARAMETER Sources
        The names of the adapters that can pause and resume.

    .PARAMETER MinFreeGB
        Below this a drive is low.

    .PARAMETER Owner
        Only pause the downloads of this user. Empty for the downloads of everyone.

    .PARAMETER Source
        The source in the log.

    .PARAMETER MarginGB
        How much more than MinFreeGB must be free before the downloads go on.

    .EXAMPLE
        Test-LowDiskSpace -State $state -Memory $memory -Pauses $pauses -Sources 'Bits' -MinFreeGB 10 -Source 'Rule LowDiskSpace'
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Pauses,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Sources,

        [Parameter(Mandatory)]
        [double]$MinFreeGB,

        [string]$Owner,

        [Parameter(Mandatory)]
        [string]$Source,

        [ValidateRange(0, 100)]
        [double]$MarginGB = 2
    )

    $rule = 'LowDiskSpace'
    Update-PauseMemory -State $State -Memory $Pauses
    if (-not $Memory.Low) { $Memory.Low = @{} }

    # A decimal point, also on a Dutch Windows
    function Format-GB([double]$Bytes) { ($Bytes / 1GB).ToString('0.0', [cultureinfo]::InvariantCulture) + ' GB' }

    $busy = @($State.Items | Where-Object {
            $_.Drive -and $_.Source -notin $State.Unread -and
            ($_.Status -in 'Downloading', 'Waiting' -or $Pauses.Paused["$($_.Source)|$($_.Id)"])
        })
    $drives = @($busy | ForEach-Object { $_.Drive } | Sort-Object -Unique)

    foreach ($drive in $drives) {
        $free = if ($State.FreeSpace) { $State.FreeSpace[$drive].Bytes }
        if ($null -eq $free) { continue }
        $wasLow = $Memory.Low.Contains($drive)
        if ($free -lt $MinFreeGB * 1GB) {
            if (-not $wasLow) {
                Write-ProgressRecordLog -Level Warning -Source $Source -Message "Low disk space on ${drive} $(Format-GB $free) free, the limit is $(Format-GB ($MinFreeGB * 1GB))"
            }
            $Memory.Low[$drive] = $free
        }
        elseif ($wasLow -and $free -ge ($MinFreeGB + $MarginGB) * 1GB) {
            $Memory.Low.Remove($drive)
            Write-ProgressRecordLog -Source $Source -Message "Enough disk space on $drive again, $(Format-GB $free) free"
        }
        elseif ($wasLow) { $Memory.Low[$drive] = $free }
    }
    # Nothing downloads there any more. A source that can't be read now could still do that
    if (-not @($State.Unread | Where-Object { $_ })) {
        foreach ($drive in @($Memory.Low.Keys)) { if ($drive -notin $drives) { $Memory.Low.Remove($drive) } }
    }

    $hold = [System.Collections.Generic.List[object]]::new()
    $stillLeft = @{}
    foreach ($item in $busy) {
        if (-not ($item.Drive | Where-Object { $Memory.Low.Contains($_) })) { continue }
        $key = "$($item.Source)|$($item.Id)"
        if ($Pauses.LeftAlone[$rule] -and $Pauses.LeftAlone[$rule][$key]) { $stillLeft[$key] = $true }
        elseif ($item.Source -in $Sources -and (-not $Owner -or $item.Owner -eq $Owner)) { $hold.Add($item) }
    }
    if ($Pauses.LeftAlone[$rule]) {
        foreach ($key in @($Pauses.LeftAlone[$rule].Keys)) {
            if (-not $stillLeft[$key] -and ($key -split '\|')[0] -notin $State.Unread) { $Pauses.LeftAlone[$rule].Remove($key) }
        }
    }

    $Memory.Hold = $hold.ToArray()
    $texts = @($Memory.Low.Keys | Sort-Object | ForEach-Object { "$_ $(Format-GB $Memory.Low[$_]) free" }) -join ', '
    $Memory.Notice = if ($texts) { "Low disk space on $texts" }
    $Memory.Reason = "low disk space on $texts"
    $hold.Count -gt 0 -or (Test-PausedByRule -Memory $Pauses -Rule $rule)
}
