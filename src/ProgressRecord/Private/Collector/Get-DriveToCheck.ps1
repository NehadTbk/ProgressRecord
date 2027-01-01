function Get-DriveToCheck {
    <#
    .SYNOPSIS
        Returns the drives whose free space must be read again now.

    .DESCRIPTION
        That are the drives of the unfinished downloads, when they were not read in the last
        IntervalSeconds. A paused download only counts when a rule paused it, so the space that
        comes free is seen. One that the user paused can stay like that for weeks, and reading
        a slow drive holds up the round.

    .PARAMETER Collector
        The collector of the PC, its FreeSpace holds the last reads and its Pauses what the
        rules paused.

    .PARAMETER Items
        The progress items of the PC.

    .PARAMETER Now
        The time in UTC.

    .PARAMETER IntervalSeconds
        How many seconds a read is good for.

    .EXAMPLE
        Get-DriveToCheck -Collector $collector -Items $items
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Items = @(),

        [datetime]$Now = [datetime]::UtcNow,

        [ValidateRange(1, 3600)]
        [int]$IntervalSeconds = 30
    )

    $paused = $Collector.Pauses.Paused
    $Items | Where-Object { $_.Drive -and ($_.Status -in 'Downloading', 'Waiting' -or ($_.Status -eq 'Paused' -and $paused["$($_.Source)|$($_.Id)"])) } |
        ForEach-Object { $_.Drive } | Sort-Object -Unique | Where-Object {
            $last = $Collector.FreeSpace[$_]
            $age = if ($last) { ($Now - $last.Time).TotalSeconds }
            # Below 0 the clock was set back
            -not $last -or $age -lt 0 -or $age -ge $IntervalSeconds
        }
}
