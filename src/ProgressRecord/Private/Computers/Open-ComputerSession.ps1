function Open-ComputerSession {
    <#
    .SYNOPSIS
        Opens the two connections to another PC.

    .DESCRIPTION
        Runs in the background (see New-PollerPool), because a PC that is off takes about
        12 seconds to fail (M0 test 5). Returns a hashtable with:

        - CimSession  for the network and disk speed
        - PSSession   for BITS, which has no -CimSession parameter

        Throws when one of the two fails, and then closes the other one.

    .PARAMETER ComputerName
        The PC to connect to.

    .PARAMETER Credential
        The credential for that PC. Without it, the Windows login of the agent is used.

    .EXAMPLE
        $sessions = Open-ComputerSession -ComputerName PR-VM01 -Credential $credential
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName,

        [AllowNull()]
        [pscredential]$Credential
    )

    $connection = @{ ComputerName = $ComputerName; ErrorAction = 'Stop' }
    if ($Credential) { $connection.Credential = $Credential }

    $cimSession = New-CimSession @connection
    try {
        $psSession = New-PSSession @connection
    }
    catch {
        Remove-CimSession -CimSession $cimSession -ErrorAction SilentlyContinue
        throw
    }
    @{ CimSession = $cimSession; PSSession = $psSession }
}
