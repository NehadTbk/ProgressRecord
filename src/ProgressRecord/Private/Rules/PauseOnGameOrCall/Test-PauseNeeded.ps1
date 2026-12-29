function Test-PauseNeeded {
    <#
    .SYNOPSIS
        Tells whether the rule PauseOnGameOrCall has downloads to pause, and which ones.

    .DESCRIPTION
        Returns $true from the moment there is something to pause during a game or call, until
        WaitSeconds after the end of it. A short break between two matches then doesn't start
        the downloads.

        The memory says what to do:

        - ToPause    the downloads to pause now. Only running ones of Owner, and only during
                     the game or call itself, not while waiting after it
        - Paused     the downloads the rule paused, by their key. Resume only these
        - LeftAlone  downloads that the user resumed during this game or call. Their choice
                     counts until it is over
        - Reason     the game or the program of the call, for the log
        - LastSeen   when the game or call was last seen
        - Acted      whether there was something to pause during this game or call

        Downloads of a source that can't be read now are skipped, what is remembered about
        them stays.

    .PARAMETER State
        The state of this PC (New-AgentState), with Activity (Get-UserActivity).

    .PARAMETER Memory
        The hashtable described above, empty the first time. Updated by this function.

    .PARAMETER Sources
        The names of the adapters that can pause and resume.

    .PARAMETER Owner
        Whose downloads to pause, for example 'PC\user'.

    .PARAMETER Now
        The time in UTC.

    .PARAMETER WaitSeconds
        How long after the end of a game or call the downloads stay paused.

    .EXAMPLE
        Test-PauseNeeded -State $state -Memory $memory -Sources 'Bits' -Owner 'PC\user' -Now ([datetime]::UtcNow)
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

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

    foreach ($part in 'Paused', 'LeftAlone') { if (-not $Memory[$part]) { $Memory[$part] = @{} } }

    $game = $State.Activity.Game
    $call = $State.Activity.Call
    $busy = [bool]($game -or $call)
    if ($busy) {
        $Memory.LastSeen = $Now
        $Memory.Reason = @(if ($game) { "$game runs" }; if ($call) { "$call uses the microphone" }) -join ' and '
    }
    elseif ($Memory.LastSeen -and $Memory.LastSeen -gt $Now) {
        # The clock was set back
        $Memory.LastSeen = $Now
    }

    $toPause = [System.Collections.Generic.List[object]]::new()
    $listed = @{}
    foreach ($item in $State.Items) {
        if ($item.Source -notin $Sources -or $item.Source -in $State.Unread) { continue }
        $key = "$($item.Source)|$($item.Id)"
        $listed[$key] = $true
        $runs = $item.Status -in 'Downloading', 'Waiting'
        $known = $Memory.Paused[$key]
        if ($known) {
            if ($item.Status -eq 'Paused') { $known.Seen = $true }
            elseif (-not $runs) { $Memory.Paused.Remove($key) }
            elseif ($known.Seen) {
                # It was paused and runs again: the user resumed it
                $Memory.Paused.Remove($key)
                $Memory.LeftAlone[$key] = $true
            }
            elseif ($busy) { $toPause.Add($item) }
        }
        elseif ($busy -and $runs -and $item.Owner -eq $Owner -and -not $Memory.LeftAlone[$key]) {
            $toPause.Add($item)
        }
    }
    # Cancelled, or finished and gone from the list
    foreach ($key in @($Memory.Paused.Keys)) {
        if (-not $listed[$key] -and $Memory.Paused[$key].Source -notin $State.Unread) { $Memory.Paused.Remove($key) }
    }
    $Memory.ToPause = $toPause.ToArray()

    if (-not $busy -and (-not $Memory.LastSeen -or ($Now - $Memory.LastSeen).TotalSeconds -ge $WaitSeconds)) {
        $Memory.LastSeen = $null
        $Memory.Acted = $false
        $Memory.LeftAlone.Clear()
        return $false
    }
    if ($toPause.Count) { $Memory.Acted = $true }
    [bool]$Memory.Acted
}
