function Get-NetworkBytesPerSecond {
    <#
    .SYNOPSIS
        Reads how many bytes per second the network adapters of a PC receive.

    .DESCRIPTION
        The sum of BytesReceivedPersec of every network adapter in
        Win32_PerfFormattedData_Tcpip_NetworkInterface, except the ones in ExcludeAdapter.
        Used for the central PC and, in the background, for the other PCs.

    .PARAMETER CimSession
        The open CimSession of the PC.

    .PARAMETER ExcludeAdapter
        Wildcard patterns of network adapter names to leave out.

    .EXAMPLE
        Get-NetworkBytesPerSecond -CimSession $session -ExcludeAdapter '*Loopback*'
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$CimSession,

        [string[]]$ExcludeAdapter = @()
    )

    $adapters = Get-CimInstance -CimSession $CimSession -ClassName Win32_PerfFormattedData_Tcpip_NetworkInterface
    $total = 0.0
    foreach ($adapter in $adapters) {
        $skip = $false
        foreach ($pattern in $ExcludeAdapter) {
            if ($adapter.Name -like $pattern) { $skip = $true; break }
        }
        if (-not $skip) { $total += [double]$adapter.BytesReceivedPersec }
    }
    $total
}
