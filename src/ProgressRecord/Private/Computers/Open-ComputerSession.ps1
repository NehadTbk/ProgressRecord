function Open-ComputerSession {
    <#
    .SYNOPSIS
        Opens the two connections to another PC.

    .DESCRIPTION
        Runs in the background (see New-PollerPool), because connecting to a PC that is
        off can take 40 seconds to fail. Returns a hashtable with:

        - CimSession  for the network and disk speed, $null when connecting failed
        - PSSession   for BITS, which has no -CimSession parameter, $null when it failed
        - Problem     $null, or why it failed: NameNotFound, NotReachable, LoginRefused
                      or Other
        - Message     what is wrong and how to fix it, for the log

        Either both connections are open or none: when the second one fails, or when this
        work is stopped before it is done, whatever was opened is closed again.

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

    $cimSession = $null
    $psSession = $null
    $returned = $false
    try {
        $cimSession = New-CimSession @connection
        $psSession = New-PSSession @connection
        @{ CimSession = $cimSession; PSSession = $psSession; Problem = $null; Message = '' }
        $returned = $true
    }
    catch {
        # The error texts are in the language of Windows, the codes are always the same.
        # A CimSession has the code in the error id, a PSSession in the exception.
        $code = if ($_.FullyQualifiedErrorId -match 'HRESULT (0x[0-9a-f]{8})') { $Matches[1] }
        elseif ($_.Exception.ErrorCode) { '0x{0:x8}' -f [int]$_.Exception.ErrorCode }

        $problem, $message = switch ([string]$code) {
            '0x803381b9' {
                'NameNotFound'
                "The name $ComputerName was not found on the network. Is the PC on, and is its name right in the config?"
            }
            { $_ -in '0x80338126', '0x80338012' } {
                'NotReachable'
                "$ComputerName doesn't answer. Is the PC on? If it is, turn on remoting there once: run Enable-PSRemoting in PowerShell as administrator"
            }
            { $_ -in '0x80070005', '0x00000005', '0x8007052e', '0x0000052e', '0x8009030c' } {
                'LoginRefused'
                "$ComputerName refused the login. Save the right one with Save-ProgressRecordCredential -ComputerName $ComputerName. The user must be an administrator on that PC"
            }
            default {
                'Other'
                $null
            }
        }
        if (-not $message) { $message = $_.Exception.Message }
        @{ CimSession = $null; PSSession = $null; Problem = $problem; Message = $message }
    }
    finally {
        # A stop of this work skips the catch, but never the finally. The poller doesn't get
        # the connections then, so nobody else can close them
        if (-not $returned -and $cimSession) {
            Close-ComputerSession -CimSession $cimSession -PSSession $psSession
        }
    }
}
