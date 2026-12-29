function Test-DownloadActive {
    <#
    .SYNOPSIS
        Tells whether something downloads for which a PC has to stay awake.

    .DESCRIPTION
        Counts every download that is Downloading or Waiting. A paused, finished or failed one
        doesn't count.

        A download without new bytes for StuckMinutes doesn't count any more. A BITS download
        of someone who signed out stands still until they sign in again, and would otherwise
        keep the PC on for days. With new bytes it counts again.

        When a source can't be read, or a PC stops answering, its downloads are taken as they
        were the last time, also for StuckMinutes at most.

        Time in which nobody looked doesn't count, like the sleep of this PC or a clock that
        was set. Otherwise every download would look stuck right after that.

    .PARAMETER Computers
        The PCs to look at: hashtables with Name and State (New-AgentState, or $null).

    .PARAMETER Memory
        A hashtable that remembers the bytes of every download. Updated by this function.

    .PARAMETER Now
        The time in UTC.

    .PARAMETER StuckMinutes
        After this many minutes without new bytes a download doesn't count.

    .EXAMPLE
        Test-DownloadActive -Computers $computers -Memory $memory -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Computers,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [datetime]$Now,

        [ValidateRange(1, 1440)]
        [int]$StuckMinutes = 15
    )

    $gapSeconds = 30
    $keep = @{}
    foreach ($computer in $Computers) {
        if (-not $computer.State) { continue }
        $listed = @{}
        foreach ($item in $computer.State.Items) {
            $key = "$($computer.Name)|$($item.Source)|$($item.Id)"
            $listed[$key] = $true
            if ($item.Status -notin 'Downloading', 'Waiting') { continue }
            $known = $Memory[$key]
            $keep[$key] = if ($known -and $known.Bytes -eq $item.BytesDone) { $known }
            else { @{ Bytes = $item.BytesDone; Since = $Now; Seen = $Now; Source = $item.Source; Computer = $computer.Name } }
        }
        foreach ($key in $Memory.Keys) {
            $known = $Memory[$key]
            if ($known.Computer -eq $computer.Name -and -not $listed[$key] -and $known.Source -in $computer.State.Unread) {
                $keep[$key] = $known
            }
        }
    }

    $Memory.Clear()
    $active = $false
    foreach ($key in $keep.Keys) {
        $known = $keep[$key]
        $away = $Now - $known.Seen
        if ($away.TotalSeconds -gt $gapSeconds) { $known.Since += $away }
        $known.Seen = $Now
        # The clock was set back
        if ($known.Since -gt $Now) { $known.Since = $Now }
        $Memory[$key] = $known
        if (($Now - $known.Since).TotalMinutes -lt $StuckMinutes) { $active = $true }
    }
    $active
}
