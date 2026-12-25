function Start-VirtualDisplay {
    <#
    .SYNOPSIS
        Opens the virtual display: a WinForms window that shows the JSON line and has the buttons.

    .DESCRIPTION
        The window runs in its own runspace on an STA thread (WinForms needs that), so it
        stays responsive while the agent waits on CIM. The agent and the window only share
        two thread safe queues:

        - lines in:     the agent puts the JSON line in, the window shows the newest one
        - commands out: a button press puts PAUSE, RESUME or CANCEL in and a click on a PC
          SHOW, the agent takes it

        That is the same as the serial link to the ESP32 (M6): lines one way, commands
        the other way.

        Returns a display hashtable like New-ConsoleDisplay (Name, Send, Receive), plus:

        - IsClosed  returns $true once the window is closed
        - Close     closes the window and the runspace (Stop-VirtualDisplay)

        The window keeps its own last 60 network speeds of every PC for the graphs.

    .PARAMETER Title
        The window title.

    .EXAMPLE
        $display = Start-VirtualDisplay
        & $display.Send $line
        $commands = & $display.Receive
        & $display.Close
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only opens a window, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [ValidateNotNullOrEmpty()]
        [string]$Title = 'ProgressRecord'
    )

    $sync = [hashtable]::Synchronized(@{
            Lines          = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            Commands       = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            Closed         = $false
            CloseRequested = $false
            Error          = $null
            Title          = $Title
        })

    # The window's runspace gets its own copy of Get-VirtualDisplayView
    $state = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $state.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
            'Get-VirtualDisplayView', ${function:Get-VirtualDisplayView}.ToString()))

    $runspace = [runspacefactory]::CreateRunspace($state)
    $runspace.ApartmentState = 'STA'
    $runspace.ThreadOptions = 'ReuseThread'
    $runspace.Open()

    $powershell = [powershell]::Create()
    $powershell.Runspace = $runspace
    $null = $powershell.AddScript(${function:Show-VirtualDisplayWindow}.ToString()).AddArgument($sync)
    $handle = $powershell.BeginInvoke()

    $display = @{
        Name       = 'Virtual'
        Sync       = $sync
        Runspace   = $runspace
        PowerShell = $powershell
        Handle     = $handle
    }

    $stop = ${function:Stop-VirtualDisplay}
    $display.Send = { param($Line) $sync.Lines.Enqueue([string]$Line) }.GetNewClosure()
    $display.Receive = {
        $command = $null
        while ($sync.Commands.TryDequeue([ref]$command)) { $command }
    }.GetNewClosure()
    $display.IsClosed = { [bool]$sync.Closed }.GetNewClosure()
    $display.Close = { & $stop -Display $display }.GetNewClosure()

    $display
}
