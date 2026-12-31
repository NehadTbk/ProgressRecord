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

        The display then says why, like 'Paused for Rogue Trader'.

        When the agent stops, the downloads are resumed right away. After a crash they stay
        paused, until the user resumes them.

    .PARAMETER Adapters
        The adapters of this PC.

    .PARAMETER Pauses
        The memory of the paused downloads, shared by the rules of this PC (Update-PauseMemory).

    .PARAMETER Owner
        Whose downloads to pause. The default is the user that runs the agent.

    .EXAMPLE
        $rule = New-PauseOnGameOrCallRule -Adapters $adapters -Pauses $pauses
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rule in memory, its actions run through Invoke-RuleAction')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
        Justification = 'Used in the script blocks of the rule')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Pauses,

        [string]$Owner = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    )

    $able = Get-PausableAdapter -Adapters $Adapters
    $call = @{ Rule = 'PauseOnGameOrCall'; Memory = $Pauses; Adapters = $able; Source = 'Rule PauseOnGameOrCall' }
    $memory = @{ Hold = @() }
    # A closure (GetNewClosure) cannot see the module's private functions by name
    $test = ${function:Test-PauseNeeded}
    $pause = ${function:Invoke-DownloadPause}

    @{
        Name          = 'PauseOnGameOrCall'
        # A source that can't be read is skipped by Test-PauseNeeded, the others still count
        ActWhenUnread = $true
        # For a download that starts during the game or call
        RepeatSeconds = 1
        Condition     = {
            param($State, $Computers, $Now)
            $null = $Computers
            $memory.Now = $Now
            & $test -State $State -Memory $memory -Pauses $Pauses -Sources @($able.Keys) -Owner $Owner -Now $Now
        }.GetNewClosure()
        Action        = {
            param($State)
            & $pause @call -Hold $memory.Hold -Reason $memory.Reason -Unread $State.Unread -Now $memory.Now
        }.GetNewClosure()
        Revert        = { & $pause @call }.GetNewClosure()
        Notice        = { $memory.Notice }.GetNewClosure()
    }
}
