function Test-ShutdownNeeded {
    <#
    .SYNOPSIS
        Works out whether a PC can be turned off now, for the rule ShutdownWhenDone.

    .DESCRIPTION
        True when all of this is so:

        - its downloads are done, and one of at least 50 MB finished (Update-DoneMemory)
        - none of them failed, or OnFailure is Shutdown
        - nothing holds it back (Get-ShutdownBlocker)
        - the disk and the network were quiet for a while (Test-PcQuiet)

        The memory gets, next to what Update-DoneMemory keeps:

        - Pending  true when the downloads are done, also while something holds it back
        - Notice   what it still waits for, for the display. Or $null
        - Quiet    the samples of Test-PcQuiet
        - TryAt    not before this time, after an attempt that failed

    .PARAMETER State
        The state of the PC (New-AgentState).

    .PARAMETER Memory
        The hashtable described above, empty the first time. Updated by this function.

    .PARAMETER Settings
        The settings of the rule, from the config.

    .PARAMETER Computers
        Every PC, the second argument of a condition.

    .PARAMETER IsCentral
        This is the PC the agent runs on.

    .PARAMETER WithButtons
        The names of the adapters that can pause and resume.

    .PARAMETER Now
        The time in UTC.

    .EXAMPLE
        Test-ShutdownNeeded -State $state -Memory $memory -Settings $settings -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [object]$Settings,

        [AllowEmptyCollection()]
        [object[]]$Computers = @(),

        [switch]$IsCentral,

        [AllowEmptyCollection()]
        [string[]]$WithButtons = @(),

        [Parameter(Mandatory)]
        [datetime]$Now
    )

    if (-not $Memory.Quiet) { $Memory.Quiet = @{} }
    Update-DoneMemory -State $State -Memory $Memory -WithButtons $WithButtons
    $Memory.Notice = $null

    $failed = $Memory.Failed.Count -gt 0
    $finished = $Memory.Finished -or ($failed -and $Settings.OnFailure -eq 'Shutdown')
    $Memory.Pending = $finished -and -not $Memory.Busy -and (-not $failed -or $Settings.OnFailure -eq 'Shutdown')
    if (-not $Memory.Pending) {
        # The minutes start after the last download
        $Memory.Quiet.Clear()
        return $false
    }

    # Always asked, so the minutes also run while something else holds it back
    $quiet = Test-PcQuiet -State $State -Memory $Memory.Quiet -Now $Now -Minutes $Settings.DiskQuietMinutes
    $blocker = Get-ShutdownBlocker -State $State -Computers $Computers -IsCentral:$IsCentral -WhenSignedIn $Settings.WhenSignedIn -WithButtons $WithButtons -Now $Now
    if (-not $blocker -and -not $quiet) { $blocker = 'the disk and network are quiet' }
    if ($blocker) {
        $what = if ($Settings.Action -eq 'Sleep') { 'Goes to sleep' } else { 'Shuts down' }
        $Memory.Notice = "$what when $blocker"
        return $false
    }
    -not $Memory.TryAt -or $Now -ge $Memory.TryAt
}
