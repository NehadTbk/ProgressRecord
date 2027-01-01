function New-ComputerPoller {
    <#
    .SYNOPSIS
        Creates the poller that reads the other PCs and starts connecting to them.

    .DESCRIPTION
        Doesn't wait for the connections: they are opened in the background and
        Invoke-PollerRound picks them up. Returns a hashtable with:

        - Pool     the RunspacePool, or $null when there are no other PCs
        - Sources  the download sources that are read on the other PCs (Get-DownloadSource)
        - Targets  one hashtable per other PC:
          - Name, Group, IntervalSeconds  from the config
          - WatchSpace              true when the rule LowDiskSpace is on for this PC, then the
                                    free space is read too
          - WatchUsers              true when the rule ShutdownWhenDone is on for this PC, then
                                    it is also read who is signed in
          - TurnedOff               when the rule turned this PC off, or $null
          - CimSession, PSSession   the connections, $null until they are open
          - Job, JobStarted         the work that runs in the background now, one at most
          - LateLogged              true when that job was already logged as late
          - Abandoned               work that hung and was left behind, or old connections
                                    that are being closed, one at most
          - ToClose                 the old connections that still have to be closed
          - ActionQueue             the button presses and rule actions for this PC that are not
                                    finished, the first one can be running. With OnStop it is
                                    still sent when the agent stops, with Quiet it isn't
                                    logged when it is done. WaitSeconds is how long it may
                                    wait before it is dropped, 10 without it. Failed is a
                                    hashtable that remembers the last error, so the same one
                                    is logged once. OnEnd is a script block that hears
                                    how it ended: Done, Failed, or Maybe when the
                                    connection broke. Message and Users go along to the PC
          - Status                  online, offline, lost or off (Update-ComputerStatus)
          - Broken                  true when the PC has to be connected again
          - FirstRead               true until the first answer after connecting
          - NoSpeeds                true when the speeds also fail on a new connection
          - NextRead, NextConnect   when the PC may be read or connected again
          - LoginRefused            true after a refused login, CredentialTime then tells
                                    whether the credential was saved again
          - Logged                  the problems that were logged since the PC was online
          - Failing                 the parts of the reading that go wrong now, so each one is
                                    logged once
          - Latest                  per source its last answer (Data) and the Time of it
          - Collector, Adapters, Items, ReadAt, State
                                    the speeds and downloads of this PC, kept apart from
                                    the other PCs. State is $null until the first answer

        A missing credential or a PC that isn't in TrustedHosts gives a warning. A broken
        credential file is logged as an error, and that PC stays offline until the file is
        saved again.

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
    $sources = @(Get-DownloadSource | Where-Object { $_.Remote })
    # Without the script blocks, those belong to this runspace and the read runs in another one
    $poller = @{ Pool = $null; Targets = @(); Sources = @($sources | ForEach-Object { @{ Name = $_.Name; Title = $_.Title; Code = $_.Code; Slow = $_.Slow } }) }
    if ($remote.Count -eq 0) {
        return $poller
    }

    # Two per PC: one for its job, one for work that hangs or connections that are closed
    $poller.Pool = New-PollerPool -Size (2 * $remote.Count)
    try {
        $poller.Targets = @(foreach ($computer in $remote) {
                $actionQueue = [System.Collections.Generic.Queue[object]]::new()
                $latest = @{}
                $adapters = @(foreach ($source in $sources) {
                        $latest[$source.Name] = @{ Data = $null; Time = $null }
                        & $source.Remote $latest[$source.Name] $actionQueue $computer.Name
                    })
                $target = @{
                    Name            = $computer.Name
                    Group           = $computer.Group
                    IntervalSeconds = $computer.IntervalSeconds
                    WatchSpace      = [bool]$computer.Rules.LowDiskSpace.Enabled
                    WatchUsers      = [bool]$computer.Rules.ShutdownWhenDone.Enabled
                    TurnedOff       = $null
                    CimSession      = $null
                    PSSession       = $null
                    Job             = $null
                    JobStarted      = $null
                    LateLogged      = $false
                    Abandoned       = $null
                    ToClose         = [System.Collections.Generic.Queue[object]]::new()
                    ActionQueue     = $actionQueue
                    Status          = 'offline'
                    Broken          = $false
                    FirstRead       = $true
                    NoSpeeds        = $false
                    NextRead        = [datetime]::MinValue
                    NextConnect     = [datetime]::MinValue
                    LoginRefused    = $false
                    CredentialTime  = [datetime]::MinValue
                    Logged          = [System.Collections.Generic.HashSet[string]]::new()
                    Failing         = @()
                    Collector       = New-Collector -NoSession
                    Latest          = $latest
                    Adapters        = $adapters
                    Items           = @()
                    ReadAt          = $null
                    State           = $null
                }
                try {
                    Connect-PollerTarget -Pool $poller.Pool -Target $target
                }
                catch {
                    # Tried again every 30 seconds, so this one is not logged every time
                    [void]$target.Logged.Add('Credential')
                    Write-ProgressRecordLog -Level Error -Source "Computer $($target.Name)" -Message $_.Exception.Message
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
