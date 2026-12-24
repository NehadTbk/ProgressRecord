function Close-ComputerSession {
    <#
    .SYNOPSIS
        Closes the two connections to another PC.

    .DESCRIPTION
        Runs in the background (see New-PollerPool), because closing a connection to a PC
        that doesn't answer can take minutes.

        The CimSession is closed with Dispose. Remove-CimSession only knows the sessions
        that were opened in its own runspace, and in the pool that can be another one.

    .PARAMETER CimSession
        The CimSession to close, or $null.

    .PARAMETER PSSession
        The PSSession to close, or $null.

    .EXAMPLE
        Close-ComputerSession -CimSession $sessions.CimSession -PSSession $sessions.PSSession
    #>
    [CmdletBinding()]
    param(
        [AllowNull()]
        [object]$CimSession,

        [AllowNull()]
        [object]$PSSession
    )

    try {
        if ($CimSession) { $CimSession.Dispose() }
    }
    finally {
        # Also when the first one fails
        if ($PSSession) { Remove-PSSession -Session $PSSession -ErrorAction SilentlyContinue }
    }
}
