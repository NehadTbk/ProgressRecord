function Test-PauseNeeded {
    <#
    .SYNOPSIS
        Works out which downloads the rule PauseOnGameOrCall must hold now.

    .DESCRIPTION
        During a game or call that is every running download of Owner. Until WaitSeconds after
        the end only the ones that are paused already, so a short break between two matches
        doesn't start them, and a new download just runs.

        A download that the user resumed during the game or call is left alone until it is over.

        Returns $true while there is something to hold, or to resume. The memory gets:

        - Hold      the progress items to hold
        - Reason    the game or the program of the call, for the log
        - Notice    why the download on the display is paused, or $null when this rule didn't
                    pause that one
        - LastSeen  when the game or call was last seen

    .PARAMETER State
        The state of this PC (New-AgentState), with Activity (Get-UserActivity).

    .PARAMETER Memory
        The hashtable described above, empty the first time. Updated by this function.

    .PARAMETER Pauses
        The memory of the paused downloads of this PC (Update-PauseMemory).

    .PARAMETER Sources
        The names of the adapters that can pause and resume.

    .PARAMETER Owner
        Whose downloads to pause, for example 'PC\user'.

    .PARAMETER Now
        The time in UTC.

    .PARAMETER WaitSeconds
        How long after the end of a game or call the downloads stay paused.

    .EXAMPLE
        Test-PauseNeeded -State $state -Memory $memory -Pauses $pauses -Sources 'Bits' -Owner 'PC\user' -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Pauses,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Sources,

        [Parameter(Mandatory)]
        [string]$Owner,

        [Parameter(Mandatory)]
        [datetime]$Now,

        [ValidateRange(0, 3600)]
        [int]$WaitSeconds = 30
    )

    $rule = 'PauseOnGameOrCall'
    Update-PauseMemory -State $State -Memory $Pauses

    $game = $State.Activity.Game
    $call = $State.Activity.Call
    $busy = [bool]($game -or $call)
    if ($busy) {
        $Memory.LastSeen = $Now
        $Memory.Reason = @(if ($game) { "$game runs" }; if ($call) { "$call uses the microphone" }) -join ' and '
        $Memory.Cause = @(if ($game) { $game }; if ($call) { "a call in $call" }) -join ' and '
    }
    elseif ($Memory.LastSeen -and $Memory.LastSeen -gt $Now) {
        # The clock was set back
        $Memory.LastSeen = $Now
    }

    $hold = [System.Collections.Generic.List[object]]::new()
    if ($busy -or ($Memory.LastSeen -and ($Now - $Memory.LastSeen).TotalSeconds -lt $WaitSeconds)) {
        foreach ($item in $State.Items) {
            if ($item.Source -notin $Sources -or $item.Source -in $State.Unread -or $item.Owner -ne $Owner) { continue }
            $key = "$($item.Source)|$($item.Id)"
            if ($Pauses.LeftAlone[$rule] -and $Pauses.LeftAlone[$rule][$key]) { continue }
            # One that another rule paused gets this reason too
            $canHold = $item.Status -in 'Downloading', 'Waiting' -or $Pauses.Paused[$key]
            if (($busy -and $canHold) -or (Test-PausedByRule -Memory $Pauses -Rule $rule -Key $key)) { $hold.Add($item) }
        }
    }
    else {
        $Memory.LastSeen = $null
        $Pauses.LeftAlone.Remove($rule)
    }
    $Memory.Hold = $hold.ToArray()

    # Only about the one on the display: it can also show a Steam download that just goes on
    $focus = $State.Focus
    $known = if ($focus) { $Pauses.Paused["$($focus.Source)|$($focus.Id)"] }
    $Memory.Notice = if ($known -and $focus.Status -eq 'Paused' -and $rule -in $known.Reasons) { "Paused for $($Memory.Cause)" }

    $hold.Count -gt 0 -or (Test-PausedByRule -Memory $Pauses -Rule $rule)
}
