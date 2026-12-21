function New-ComputerPoller {
    <#
    .SYNOPSIS
        Creates the poller that reads the other PCs and starts connecting to them.

    .DESCRIPTION
        Doesn't wait for the connections: they are opened in the background and
        Invoke-PollerRound picks them up. Returns a hashtable with:

        - Pool     the RunspacePool, or $null when there are no other PCs
        - Targets  one hashtable per other PC:
          - Name, IntervalSeconds   from the config
          - CimSession, PSSession   the connections, $null until they are open
          - Job, JobStarted         the work that runs in the background now, one at most
          - LateLogged              true when that job was already logged as late
          - NextRead                when the PC may be read again
          - Failing                 true while reading goes wrong, so it is logged once
          - Collector, Latest, Adapters, Items, State
                                    the speeds and downloads of this PC, kept apart from
                                    the other PCs. State is $null until the first answer

        A missing credential or a PC that isn't in TrustedHosts gives a warning. A broken
        credential file is logged as an error and that PC is left out of the reading.

    .PARAMETER Computers
        The PCs from Get-ProgressRecordComputer. The central PC is skipped, the agent
        reads that one itself.

    .EXAMPLE
        $poller = New-ComputerPoller -Computers $computers
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only opens connections to read, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Computers
    )

    $remote = @($Computers | Where-Object { -not $_.IsCentral })
    $poller = @{ Pool = $null; Targets = @() }
    if ($remote.Count -eq 0) {
        return $poller
    }

    # Two per PC: every PC has at most one job, the rest is room for the actions in M3.3
    $poller.Pool = New-PollerPool -Size (2 * $remote.Count)
    try {
        $poller.Targets = @(foreach ($computer in $remote) {
                $latest = @{ Jobs = @(); Time = $null }
                $target = @{
                    Name            = $computer.Name
                    IntervalSeconds = $computer.IntervalSeconds
                    CimSession      = $null
                    PSSession       = $null
                    Job             = $null
                    JobStarted      = $null
                    LateLogged      = $false
                    NextRead        = [datetime]::MinValue
                    Failing         = $false
                    Collector       = New-Collector -NoSession
                    Latest          = $latest
                    Adapters        = @(New-BitsAdapter -Latest $latest)
                    Items           = @()
                    State           = $null
                }
                $null = Invoke-Safely -Source "Computer $($target.Name)" -ScriptBlock {
                    Connect-PollerTarget -Pool $poller.Pool -Target $target
                }
                $target
            })
    }
    catch {
        # Nobody gets the poller back, so nobody else can close the pool
        $poller.Pool.Dispose()
        throw
    }
    $poller
}
