function Read-ComputerSample {
    <#
    .SYNOPSIS
        Reads the speeds and the BITS jobs of another PC once.

    .DESCRIPTION
        Runs in the background (see New-PollerPool). Only reads and returns plain values,
        the agent turns them into speeds and progress items. Returns a hashtable with:

        - NetBytes, DiskBytes  bytes per second, 0 when they could not be read
        - Jobs                 what Get-BitsJobInfo returned on that PC, or $null when
                               the jobs could not be read
        - Time                 when the jobs were read
        - Errors               one text per part that failed, empty when all went well
        - Answered             false when every part failed
        - Broken               true when one of the two connections seems to be gone, so
                               the PC must be connected again. The other one can still work

        The parts are apart from each other, so a failed speed doesn't hide the downloads.

    .PARAMETER CimSession
        The open CimSession of the PC.

    .PARAMETER PSSession
        The open PSSession of the PC.

    .PARAMETER ExcludeAdapter
        Network adapters to leave out of the network speed.

    .EXAMPLE
        Read-ComputerSample -CimSession $cim -PSSession $session -ExcludeAdapter '*VPN*'
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [object]$PSSession,

        [string[]]$ExcludeAdapter = @()
    )

    $ErrorActionPreference = 'Stop'
    $sample = @{ NetBytes = 0.0; DiskBytes = 0.0; Jobs = $null; Time = $null; Errors = @(); Answered = $true; Broken = $false }

    try { $sample.NetBytes = Get-NetworkBytesPerSecond -CimSession $CimSession -ExcludeAdapter $ExcludeAdapter }
    catch { $sample.Errors += "network speed: $($_.Exception.Message)" }

    try { $sample.DiskBytes = Get-DiskWriteBytesPerSecond -CimSession $CimSession }
    catch { $sample.Errors += "disk speed: $($_.Exception.Message)" }

    try {
        # The text of the function goes along, the other PC doesn't have the module.
        # Remoting runs as administrator there, so it can read the jobs of every user.
        $code = [scriptblock]::Create("& { ${function:Get-BitsJobInfo} } -AllUsers")
        $jobs = @(Invoke-Command -Session $PSSession -ScriptBlock $code -ErrorAction Stop)
        $sample.Jobs = $jobs
        $sample.Time = Get-Date
    }
    catch { $sample.Errors += "BITS: $($_.Exception.Message)" }

    $speedsFailed = @($sample.Errors -notlike 'BITS:*').Count -eq 2
    $jobsFailed = $null -eq $sample.Jobs
    $sample.Answered = -not ($speedsFailed -and $jobsFailed)
    # BITS itself can also fail on a PC, then the connection is still open
    $sample.Broken = $speedsFailed -or ($jobsFailed -and $PSSession.State -ne 'Opened')
    $sample
}
