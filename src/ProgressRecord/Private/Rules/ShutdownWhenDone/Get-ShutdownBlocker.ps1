function Get-ShutdownBlocker {
    <#
    .SYNOPSIS
        Tells why a PC with finished downloads can't be turned off yet, or returns nothing.

    .PARAMETER State
        The state of the PC (New-AgentState).

    .PARAMETER Computers
        Every PC, the second argument of a condition (Test-RuleContract). Only used for this PC.

    .PARAMETER IsCentral
        This is the PC the agent runs on. It goes last, because without the agent nobody turns
        off the others. It never goes off during a game or call.

    .PARAMETER WhenSignedIn
        For another PC: Skip waits until nobody is signed in there.

    .PARAMETER WithButtons
        The names of the adapters that can pause and resume.

    .PARAMETER Now
        The time in UTC.

    .EXAMPLE
        Get-ShutdownBlocker -State $state -Computers $computers -IsCentral -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [AllowEmptyCollection()]
        [object[]]$Computers = @(),

        [switch]$IsCentral,

        [string]$WhenSignedIn,

        [AllowEmptyCollection()]
        [string[]]$WithButtons = @(),

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    if (-not $IsCentral) {
        $signedIn = $State.SignedIn
        # Read every few seconds. An old answer says nothing about now
        if (-not $signedIn -or ($Now - $signedIn.Time).TotalSeconds -gt 30) { return 'it is known who is signed in' }
        # Without the PC or domain before the name, the display is small
        if ($signedIn.Users -and $WhenSignedIn -eq 'Skip') { return "$($signedIn.Users -replace '^.*\\' -join ' and ') signs out" }
        return
    }

    # Better on for too long than off in the middle of a game
    if (-not $State.Activity -or $State.Activity.Unknown) { return 'it is known whether a game or call is running' }
    if ($State.Activity.Game) { return "$($State.Activity.Game) is closed" }
    if ($State.Activity.Call) { return "the call in $($State.Activity.Call) ends" }

    $wait = foreach ($computer in $Computers) {
        # One that is off or was never on has nothing to wait for
        if ($computer.IsCentral -or -not $computer.State -or $computer.State.Status -in 'off', 'offline') { continue }
        $busy = $computer.State.Items | Where-Object {
            $_.Status -in 'Downloading', 'Waiting' -or ($_.Status -eq 'Paused' -and $_.Source -in $WithButtons)
        }
        # A lost PC had a download, nobody knows how that goes
        if ($busy -or $computer.Pending -or $computer.State.Status -eq 'lost' -or -not $computer.Ready) { $computer.Name }
    }
    if ($wait) { return "$($wait -join ' and ') is done" }
}
