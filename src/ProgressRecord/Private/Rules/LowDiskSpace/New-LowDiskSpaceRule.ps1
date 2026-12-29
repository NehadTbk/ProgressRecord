function New-LowDiskSpaceRule {
    <#
    .SYNOPSIS
        Creates the rule that warns and pauses downloads when a drive is almost full.

    .DESCRIPTION
        Returns a rule hashtable that follows the rule contract (Test-RuleContract).

        When a drive has less than MinFreeGB free while something downloads to it, the display
        and the log get a warning and the BITS downloads to that drive are paused
        (Test-LowDiskSpace). Steam and Windows Update can't be paused, those only give the
        warning.

        Pausing doesn't free any space, BITS takes the full size of a file at the start. It
        gives the user the time to choose: make space, resume it anyway, or cancel it to get
        the space back.

    .PARAMETER MinFreeGB
        The limit.

    .PARAMETER Adapters
        The adapters of the PC.

    .PARAMETER Pauses
        The memory of the paused downloads, shared by the rules of this PC (Update-PauseMemory).

    .PARAMETER ComputerName
        For another PC: its name. There the downloads of every user are paused, the agent is
        administrator there. On this PC only those of the user that runs the agent.

    .EXAMPLE
        $rule = New-LowDiskSpaceRule -MinFreeGB 10 -Adapters $adapters -Pauses $pauses
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rule in memory, its actions run through Invoke-RuleAction')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [double]$MinFreeGB,

        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Pauses,

        [string]$ComputerName
    )

    $source = 'Rule LowDiskSpace'
    if ($ComputerName) { $source += " on $ComputerName" }
    $able = Get-PausableAdapter -Adapters $Adapters
    $memory = @{ Hold = @(); Notice = $null }
    $look = @{
        Memory    = $memory
        Pauses    = $Pauses
        Sources   = @($able.Keys)
        MinFreeGB = $MinFreeGB
        Owner     = if (-not $ComputerName) { [Security.Principal.WindowsIdentity]::GetCurrent().Name }
        Source    = $source
    }
    $call = @{ Rule = 'LowDiskSpace'; Memory = $Pauses; Adapters = $able; Source = $source }
    # A closure (GetNewClosure) cannot see the module's private functions by name
    $test = ${function:Test-LowDiskSpace}
    $pause = ${function:Invoke-DownloadPause}

    @{
        Name          = 'LowDiskSpace'
        # A source that can't be read is skipped by Test-LowDiskSpace, the others still count
        ActWhenUnread = $true
        # For a download that starts later, and for a drive that has space again before the others
        RepeatSeconds = 1
        Condition     = {
            param($State, $Computers, $Now)
            $null = $Computers
            $memory.Now = $Now
            & $test @look -State $State
        }.GetNewClosure()
        Notice        = { $memory.Notice }.GetNewClosure()
        Action        = {
            param($State)
            & $pause @call -Hold $memory.Hold -Reason $memory.Reason -Unread $State.Unread -Now $memory.Now
        }.GetNewClosure()
        Revert        = { & $pause @call }.GetNewClosure()
    }
}
