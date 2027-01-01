function New-Collector {
    <#
    .SYNOPSIS
        Creates the collector that measures the network and disk speed of one PC.

    .DESCRIPTION
        The collector keeps one CimSession open and reuses it for every sample, because
        an open session is about 115 ms faster per query than a new one (M0 test 5).

        Returns a hashtable that Update-Collector fills every second:

        - Session         the CimSession that is queried
        - OwnsSession     true when New-Collector opened the session itself, so the agent
                          knows it has to close it
        - ExcludeAdapter  network adapters left out of the network speed
        - Downloads       per running download its bytes over the last 30 seconds, for the
                          time left (Add-DownloadSample)
        - Finished        the downloads that are done, the last one that finished first
                          (New-AgentState)
        - FreeSpace       per drive that is downloaded to its free Bytes ($null when it
                          could not be read) and the Time of that read, only when the rule
                          LowDiskSpace is on
        - Pauses          the downloads that rules paused on this PC (Update-PauseMemory)
        - Peak            highest network speed since the start, in Mbps
        - NetMbps         network speed of the last sample, in Mbps
        - DiskMBps        disk write speed of the last sample, in MB/s
        - SpeedsRead      false when one of the two could not be read, it is 0 then
        - SignedIn        who is signed in on another PC (Users) and the Time of that read, only
                          when the rule ShutdownWhenDone is on

    .PARAMETER CimSession
        An open CimSession to use. Without it, a session to the local PC is opened.

    .PARAMETER NoSession
        Opens no session. For the other PCs: they are read in the background and their
        speeds come in through Add-CollectorSample.

    .PARAMETER ExcludeAdapter
        Wildcard patterns of network adapter names to leave out. The default leaves out
        adapters that would count the same traffic twice (Hyper-V virtual switches, VPN
        tunnels) or carry no real traffic (loopback, isatap, Teredo).

    .EXAMPLE
        $collector = New-Collector
        Update-Collector -Collector $collector
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only opens a read-only CIM session, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Microsoft.Management.Infrastructure.CimSession]$CimSession,

        [switch]$NoSession,

        [string[]]$ExcludeAdapter = @(
            '*Loopback*', '*isatap*', '*Teredo*', '*Hyper-V Virtual*', '*Tunnel*', '*VPN*', '*WAN Miniport*'
        )
    )

    $ownsSession = $false
    $session = $CimSession
    if (-not $session -and -not $NoSession) {
        $session = New-CimSession -ErrorAction Stop
        $ownsSession = $true
    }

    @{
        Session        = $session
        OwnsSession    = $ownsSession
        ExcludeAdapter = $ExcludeAdapter
        Downloads      = @{}
        Finished       = @()
        FreeSpace      = @{}
        Pauses         = @{ Paused = @{}; LeftAlone = @{} }
        Peak           = 0.0
        NetMbps        = 0.0
        DiskMBps       = 0.0
        SpeedsRead     = $false
        SignedIn       = $null
    }
}
