function Stop-VirtualDisplay {
    <#
    .SYNOPSIS
        Closes the virtual display and its runspace.

    .DESCRIPTION
        Asks the window to close (the window checks this every 200 ms), waits at most
        3 seconds for it, then closes the runspace. An error from the window is logged.
        Safe to call more than once, and after the user already closed the window.

    .PARAMETER Display
        The display from Start-VirtualDisplay.

    .EXAMPLE
        Stop-VirtualDisplay -Display $display
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only closes our own window, also in a dry run')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Display
    )

    $sync = $Display.Sync
    $sync.CloseRequested = $true

    if ($Display.Handle -and -not $Display.Handle.IsCompleted) {
        $null = $Display.Handle.AsyncWaitHandle.WaitOne(3000)
    }

    if ($sync.Error) {
        Write-ProgressRecordLog -Level Error -Source 'Display Virtual' -Message "The window stopped with an error: $($sync.Error)"
        $sync.Error = $null
    }

    if ($Display.PowerShell) {
        $Display.PowerShell.Dispose()
        $Display.PowerShell = $null
    }
    if ($Display.Runspace) {
        $Display.Runspace.Dispose()
        $Display.Runspace = $null
    }
}
