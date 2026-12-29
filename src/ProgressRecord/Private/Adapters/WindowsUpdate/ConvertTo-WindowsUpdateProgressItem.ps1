function ConvertTo-WindowsUpdateProgressItem {
    <#
    .SYNOPSIS
        Turns one read of Windows Update (from Get-DeliveryOptimizationInfo) into a progress item.

    .DESCRIPTION
        All files together are one download, "Windows Update", because Windows doesn't tell
        which update a file belongs to. There is no total: the size of a file is often much
        more than what Windows Update downloads of it.

        BytesDone is the sum of all new bytes since the update started:

        - A file that has fewer bytes than before is downloaded again, that counts too.
        - A file that drops out of the list keeps its bytes in the sum.
        - Files that were finished before the first read don't count. A file that is new in
          the list but already Caching doesn't count either, that is an old file that
          Windows shows again.

        The status:

        - Downloading  new bytes came in during the last 10 seconds. Windows doesn't update
                       the numbers every second, so a shorter time would make it jump
        - Waiting      no new bytes, but not finished for sure. Windows Update can wait 2
                       minutes before it starts the next file
        - Done         no new bytes and no unfinished file for 3 minutes. Stays until the next
                       update starts, that one counts from 0

        Returns nothing when there was no update yet.

    .PARAMETER Info
        What Get-DeliveryOptimizationInfo returned.

    .PARAMETER Memory
        The adapter's memory of the earlier reads, empty at the start. Updated by this function.

    .PARAMETER Now
        The time of this read.

    .EXAMPLE
        ConvertTo-WindowsUpdateProgressItem -Info (Get-DeliveryOptimizationInfo) -Memory $memory -Now (Get-Date)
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

    $speedSeconds = 10
    $doneAfterSeconds = 180
    $forgetAfterSeconds = 30

    $firstRead = -not $Memory.Contains('Files')
    if ($firstRead) {
        $Memory.Files = @{}
        $Memory.Update = $null
    }
    elseif ($Now -lt $Memory.Time) {
        # The clock was set back, the old times would keep it from ever being done
        foreach ($known in $Memory.Files.Values) { $known.Seen = $Now }
        if ($Memory.Update) {
            $Memory.Update.LastActive = $Now
            $Memory.Update.Samples.Clear()
            $Memory.Update.Samples.Add(@{ Time = $Now; Bytes = $Memory.Update.Bytes })
        }
        $Memory.Time = $Now
    }

    $newBytes = [long]0
    $unfinished = $false
    foreach ($file in $Info.Files) {
        $known = $Memory.Files[$file.FileId]
        # A new file can say Complete with 0 bytes for a few seconds before it starts
        if ($file.Status -notin 'Complete', 'Caching' -or
            ($file.Status -eq 'Complete' -and $file.Downloaded -eq 0 -and $file.Size -gt 0 -and -not $known -and -not $firstRead)) {
            $unfinished = $true
        }

        # Windows can say 0 for a moment while something else reads the list too. Nothing is
        # lost by skipping that: a file that really starts over has fewer bytes in the next read
        if ($file.Downloaded -eq 0) {
            if ($known) { $known.Seen = $Now }
            elseif ($firstRead -and $file.Status -in 'Complete', 'Caching') {
                # An old file, its bytes came in before the first read
                $Memory.Files[$file.FileId] = @{ Bytes = [long]0; Old = $true; Seen = $Now }
            }
            continue
        }
        if ($known.Old) {
            # The first real number of an old file, only the bytes after this one count
        }
        elseif ($known -and $file.Downloaded -ge $known.Bytes) {
            $newBytes += $file.Downloaded - $known.Bytes
        }
        elseif ($file.Status -ne 'Caching' -and -not ($firstRead -and $file.Status -eq 'Complete')) {
            $newBytes += $file.Downloaded
        }
        $Memory.Files[$file.FileId] = @{ Bytes = $file.Downloaded; Seen = $Now }
    }
    # Not right away: when a file is missing in one read, all its bytes would count again
    foreach ($id in @($Memory.Files.Keys)) {
        if (($Now - $Memory.Files[$id].Seen).TotalSeconds -gt $forgetAfterSeconds) { $Memory.Files.Remove($id) }
    }

    $update = $Memory.Update
    if ($newBytes -gt 0 -or $unfinished) {
        if (-not $update -or $update.Done) {
            $update = @{ Bytes = [long]0; Samples = [System.Collections.Generic.List[object]]::new(); Done = $false }
            # What was there at the first read came in before it, so it says nothing about the speed
            $start = if ($firstRead) { @{ Time = $Now; Bytes = $newBytes } } else { @{ Time = $Memory.Time; Bytes = [long]0 } }
            $update.Samples.Add($start)
            $Memory.Update = $update
        }
        $update.Bytes += $newBytes
        $update.LastActive = $Now
    }
    elseif ($update -and -not $update.Done -and ($Now - $update.LastActive).TotalSeconds -ge $doneAfterSeconds) {
        $update.Done = $true
        # Nothing was downloaded, for example because the update was cancelled
        if ($update.Bytes -eq 0) { $Memory.Update = $update = $null }
    }
    $Memory.Time = $Now
    if (-not $update) { return }

    $speed = 0.0
    $status = 'Done'
    if (-not $update.Done) {
        # The oldest sample is the last one from before the 10 seconds, or the start
        $samples = $update.Samples
        $samples.Add(@{ Time = $Now; Bytes = $update.Bytes })
        while ($samples.Count -gt 2 -and ($Now - $samples[1].Time).TotalSeconds -ge $speedSeconds) { $samples.RemoveAt(0) }

        $seconds = ($Now - $samples[0].Time).TotalSeconds
        if ($seconds -gt 0) { $speed = ($update.Bytes - $samples[0].Bytes) / $seconds }
        $status = if ($update.Bytes -gt $samples[0].Bytes) { 'Downloading' } else { 'Waiting' }
    }

    New-ProgressItem -Id 'WindowsUpdate' -Source 'WindowsUpdate' -Name 'Windows Update' -Status $status -BytesDone $update.Bytes -Speed $speed -IsDone $update.Done -Drive $Info.Drive
}
