function New-ConsoleDisplay {
    <#
    .SYNOPSIS
        Creates a display that prints every JSON line to the console.

    .DESCRIPTION
        A display is a hashtable with:

        - Name     the name of the display, used in the log
        - Send     a script block that gets one JSON line
        - Receive  a script block that returns the commands pressed since the last call
                   (PAUSE, RESUME, CANCEL or SHOW)

        The virtual display and the serial link to the ESP32 have the same shape, so the
        agent loop works with any of them. This one has no buttons, it is used to check
        the lines and for debugging.

    .EXAMPLE
        $display = New-ConsoleDisplay
        & $display.Send '{"net":1.5}'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the display in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    @{
        Name    = 'Console'
        Send    = { param($Line) [Console]::Out.WriteLine($Line) }
        Receive = { @() }
    }
}
