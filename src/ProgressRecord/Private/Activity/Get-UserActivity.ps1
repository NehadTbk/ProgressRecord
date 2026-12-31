function Get-UserActivity {
    <#
    .SYNOPSIS
        Tells whether the user plays a game or is in a call on this PC.

    .DESCRIPTION
        Returns a hashtable with:

        - Game  the name of the game that runs, or $null
        - Call  the programs that use a microphone, or $null
        - Unknown  true when one of the two could not be checked for more than a minute, or
                   was never checked yet

        A check that fails is logged once. Its last answer then still counts for a minute, so
        one failure doesn't end a game. After that it counts as nothing, otherwise a download
        could stay paused for ever. The shutdown does wait then, see Unknown.

        This runs in the round of the agent itself. If the Windows Audio service hangs, the
        round waits for it. That is rare, and normally both checks take about 15 ms.

    .PARAMETER Settings
        The settings of the rule PauseOnGameOrCall: GameProcesses, IgnoreSteamAppIds and,
        optional, IgnoreMicProcesses.

    .PARAMETER Memory
        A hashtable that remembers the last answers. Updated by this function.

    .PARAMETER Now
        The time in UTC.

    .EXAMPLE
        Get-UserActivity -Settings $computer.Rules.PauseOnGameOrCall -Memory $memory
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Settings',
        Justification = 'Used in the script blocks of the checks')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$Settings,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [datetime]$Now = [datetime]::UtcNow
    )

    $keepSeconds = 60
    $processes = @(Get-Process -ErrorAction SilentlyContinue)
    $checks = [ordered]@{
        Game = { Get-RunningGame -Processes $processes -GameProcesses $Settings.GameProcesses -IgnoreSteamAppIds $Settings.IgnoreSteamAppIds }
        Call = { Get-MicrophoneProgram -Processes $processes -IgnoreProcesses $Settings.IgnoreMicProcesses }
    }

    $activity = @{ Unknown = $false }
    foreach ($name in $checks.Keys) {
        if (-not $Memory[$name]) { $Memory[$name] = @{ Answer = $null; Time = $null; Problem = $null } }
        $last = $Memory[$name]
        try {
            $ErrorActionPreference = 'Stop'
            $answer = @(& $checks[$name]) -join ', '
            $last.Answer = if ($answer) { $answer }
            $last.Time = $Now
            $last.Problem = $null
        }
        catch {
            $problem = $_.Exception.Message
            if ($problem -ne $last.Problem) {
                $last.Problem = $problem
                Write-ProgressRecordLog -Level Warning -Source 'Activity' -Message "Could not check for a $($name.ToLowerInvariant()): $problem"
            }
            $age = if ($last.Time) { ($Now - $last.Time).TotalSeconds }
            # Below 0 the clock was set back
            if ($null -eq $age -or $age -lt 0 -or $age -gt $keepSeconds) {
                $last.Answer = $null
                $activity.Unknown = $true
            }
        }
        $activity[$name] = $last.Answer
    }
    $activity
}
