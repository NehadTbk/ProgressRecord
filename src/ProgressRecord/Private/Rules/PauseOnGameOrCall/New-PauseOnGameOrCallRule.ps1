function New-PauseOnGameOrCallRule {
    <#
    .SYNOPSIS
        Creates the rule that pauses downloads during a game or a call.

    .DESCRIPTION
        Returns a rule hashtable that follows the rule contract (Test-RuleContract).

        During a game or call the running downloads of the user are paused, also one that
        starts later. After it only these are resumed (Test-PauseNeeded). Only sources that
        can pause and resume take part, so that is BITS. Steam pauses its own downloads
        during a game.

        When the agent stops, the downloads are resumed right away. After a crash they stay
        paused, until the user resumes them.

    .PARAMETER Adapters
        The adapters of this PC.

    .PARAMETER Owner
        Whose downloads to pause. The default is the user that runs the agent.

    .EXAMPLE
        $rule = New-PauseOnGameOrCallRule -Adapters $adapters
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rule in memory, its actions run through Invoke-RuleAction')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Owner',
        Justification = 'Used in the script block of the condition')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [string]$Owner = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    )

    $source = 'Rule PauseOnGameOrCall'
    $able = @{}
    foreach ($adapter in $Adapters) {
        if ($adapter -and 'Pause' -in $adapter.Supports -and 'Resume' -in $adapter.Supports) { $able[$adapter.Name] = $adapter }
    }

    $memory = @{ Paused = @{}; LeftAlone = @{}; ToPause = @() }
    # A closure (GetNewClosure) cannot see the module's private functions by name
    $test = ${function:Test-PauseNeeded}
    $log = ${function:Write-ProgressRecordLog}

    @{
        Name          = 'PauseOnGameOrCall'
        # A source that can't be read is skipped by Test-PauseNeeded, the others still count
        ActWhenUnread = $true
        # For a download that starts during the game or call
        RepeatSeconds = 1
        Condition     = {
            param($State, $Computers, $Now)
            $null = $Computers
            & $test -State $State -Memory $memory -Sources @($able.Keys) -Owner $Owner -Now $Now
        }.GetNewClosure()
        Action        = {
            # One that fails doesn't stop the others
            $problems = foreach ($item in $memory.ToPause) {
                $key = "$($item.Source)|$($item.Id)"
                $name = if ($item.Name) { $item.Name } else { $item.Id }
                try {
                    $null = & $able[$item.Source].Pause $item.Id
                    if (-not $memory.Paused[$key]) {
                        $memory.Paused[$key] = @{ Id = $item.Id; Source = $item.Source; Name = $name; Seen = $false }
                        & $log -Source $source -Message "Paused $name, $($memory.Reason)"
                    }
                }
                catch { "$name can't be paused: $($_.Exception.Message)" }
            }
            if ($problems) { throw ($problems -join '; ') }
        }.GetNewClosure()
        Revert        = {
            $problems = foreach ($key in @($memory.Paused.Keys)) {
                $known = $memory.Paused[$key]
                try {
                    $null = & $able[$known.Source].Resume $known.Id
                    $memory.Paused.Remove($key)
                    & $log -Source $source -Message "Resumed $($known.Name)"
                }
                catch { "$($known.Name) can't be resumed: $($_.Exception.Message)" }
            }
            if ($problems) { throw ($problems -join '; ') }
        }.GetNewClosure()
    }
}
