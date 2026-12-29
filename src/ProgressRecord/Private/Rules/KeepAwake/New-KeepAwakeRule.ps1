function New-KeepAwakeRule {
    <#
    .SYNOPSIS
        Creates the rule that keeps a PC awake while it downloads.

    .DESCRIPTION
        Returns a rule hashtable that follows the rule contract (Test-RuleContract).

        - This PC stays awake while any followed PC downloads (Test-DownloadActive). The agent
          runs here, so without it nobody follows the others.
        - Another PC stays awake while it downloads itself. A scheduled task there keeps it
          awake for 15 minutes (Invoke-KeepAwakeTask), and the rule starts it again every
          5 minutes. So one start that fails doesn't matter, and when this PC drops out, the
          other one can sleep again after 15 minutes.

        The rule also works while one source can't be read. Another source can still download.

    .PARAMETER ActionQueue
        For another PC: the queue its actions go into. Invoke-PollerRound sends them.

    .PARAMETER ComputerName
        For another PC: its name, only used in the log.

    .EXAMPLE
        $rule = New-KeepAwakeRule
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rule in memory, its actions run through Invoke-RuleAction')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [System.Collections.Generic.Queue[object]]$ActionQueue,

        [string]$ComputerName
    )

    if ($ComputerName -and $null -eq $ActionQueue) { throw "There is no connection to $ComputerName to send its actions to" }

    $memory = @{}
    $sent = @{ Before = $false }
    $failed = @{}
    $test = ${function:Test-DownloadActive}
    $keepAwake = ${function:Set-AgentKeepAwake}

    # The functions are captured as script blocks because a closure (GetNewClosure) cannot
    # see the module's private functions by name
    if (-not $ComputerName) {
        return @{
            Name          = 'KeepAwake'
            ActWhenUnread = $true
            Condition     = {
                param($State, $Computers, $Now)
                $null = $State
                & $test -Computers $Computers -Memory $memory -Now $Now
            }.GetNewClosure()
            Action        = { & $keepAwake -Enabled $true }.GetNewClosure()
            Revert        = { & $keepAwake -Enabled $false }.GetNewClosure()
        }
    }

    $source = "Rule KeepAwake on $ComputerName"
    @{
        Name          = 'KeepAwake'
        ActWhenUnread = $true
        RepeatSeconds = 300
        Condition     = {
            param($State, $Computers, $Now)
            $null = $Computers
            & $test -Computers @(@{ Name = $ComputerName; State = $State }) -Memory $memory -Now $Now
        }.GetNewClosure()
        Action        = {
            # A new download, so an error is logged again
            if (-not $sent.Before) { $failed.Clear() }
            # Quiet: that it was started again every 5 minutes is not worth a line in the log
            $ActionQueue.Enqueue(@{ Action = 'KeepAwake'; Id = ''; Source = $source; Time = Get-Date; Started = $false; WaitSeconds = 60; Failed = $failed; Quiet = $sent.Before })
            $sent.Before = $true
        }.GetNewClosure()
        Revert        = {
            $sent.Before = $false
            $ActionQueue.Enqueue(@{ Action = 'LetSleep'; Id = ''; Source = $source; Time = Get-Date; Started = $false; WaitSeconds = 60; Failed = $failed; OnStop = $true })
        }.GetNewClosure()
    }
}
