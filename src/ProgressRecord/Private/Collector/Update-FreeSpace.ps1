function Update-FreeSpace {
    <#
    .SYNOPSIS
        Reads the free space of the drives that this PC downloads to, every 30 seconds.

    .DESCRIPTION
        A read that fails is logged once, until it works again. The space of that drive is
        then unknown ($null) for the next 30 seconds.

    .PARAMETER Collector
        The collector of this PC. Updates its FreeSpace.

    .PARAMETER Items
        The progress items of this PC.

    .PARAMETER Now
        The time in UTC.

    .EXAMPLE
        Update-FreeSpace -Collector $collector -Items $read.Items
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates the collector in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Collector,

        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Items = @(),

        [datetime]$Now = [datetime]::UtcNow
    )

    # One by one, so a drive that fails doesn't hide the others
    foreach ($drive in @(Get-DriveToCheck -Collector $Collector -Items $Items -Now $Now)) {
        $before = $Collector.FreeSpace[$drive]
        $answer = @{ Bytes = $null; Time = $Now; Problem = $null }
        try { $answer.Bytes = (Get-DriveFreeSpace -CimSession $Collector.Session -Drives $drive)[$drive] }
        catch {
            $answer.Problem = $_.Exception.Message
            if ($answer.Problem -ne $before.Problem) {
                Write-ProgressRecordLog -Level Error -Source 'Collector free space' -Message "Could not read $drive $($answer.Problem)"
            }
        }
        $Collector.FreeSpace[$drive] = $answer
    }
}
