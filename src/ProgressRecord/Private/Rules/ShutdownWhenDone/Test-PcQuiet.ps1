function Test-PcQuiet {
    <#
    .SYNOPSIS
        Tells whether the disk and the network of a PC were quiet for a while.

    .DESCRIPTION
        An install can still run after its download, and a browser download isn't followed at
        all. So before a shutdown the PC must be quiet.

        Looks at the average of the last minute, because one sample says little: Windows
        writes something all the time. That average must stay under both limits for Minutes. On
        the test PCs it was at most 3.7 MB/s without work, and at least 7.1 MB/s during an
        install.

        A speed that could not be read is skipped. After 30 seconds without one, the minutes
        start again.

    .PARAMETER State
        The state of the PC (New-AgentState), with DiskMBps, NetMbps and SpeedsRead.

    .PARAMETER Memory
        A hashtable that keeps the samples. Updated by this function. Empty it to start again.

    .PARAMETER Now
        The time in UTC.

    .PARAMETER Minutes
        How long it must be quiet. 0 doesn't check anything.

    .PARAMETER MaxDiskMBps
        The limit for the disk.

    .PARAMETER MaxNetMbps
        The limit for the network.

    .EXAMPLE
        Test-PcQuiet -State $state -Memory $memory -Now ([datetime]::UtcNow) -Minutes 3
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [datetime]$Now,

        [Parameter(Mandatory)]
        [int]$Minutes,

        [double]$MaxDiskMBps = 5,

        [double]$MaxNetMbps = 8
    )

    if ($Minutes -eq 0) { return $true }
    $windowSeconds = 60
    $gapSeconds = 30

    $last = if ($Memory.Samples) { $Memory.Samples[-1].Time }
    # Below 0 the clock was set back
    if ($last -and (($Now - $last).TotalSeconds -gt $gapSeconds -or $Now -lt $last)) { $Memory.Clear() }
    if (-not $State.SpeedsRead) { return $false }

    if (-not $Memory.Start) { $Memory.Start = $Now }
    $Memory.Samples = @(
        $Memory.Samples | Where-Object { $_ -and ($Now - $_.Time).TotalSeconds -lt $windowSeconds }
        @{ Time = $Now; Disk = [double]$State.DiskMBps; Net = [double]$State.NetMbps }
    )
    # An average over a few seconds says too little
    if (($Now - $Memory.Start).TotalSeconds -lt $windowSeconds) { return $false }

    $disk = ($Memory.Samples | ForEach-Object { $_.Disk } | Measure-Object -Average).Average
    $net = ($Memory.Samples | ForEach-Object { $_.Net } | Measure-Object -Average).Average
    if ($disk -ge $MaxDiskMBps -or $net -ge $MaxNetMbps) {
        $Memory.QuietSince = $null
        return $false
    }
    # The minute of this first quiet average counts too
    if (-not $Memory.QuietSince) { $Memory.QuietSince = $Now.AddSeconds(-$windowSeconds) }
    ($Now - $Memory.QuietSince).TotalMinutes -ge $Minutes
}
