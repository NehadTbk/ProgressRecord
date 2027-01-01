function New-ShutdownWhenDoneRule {
    <#
    .SYNOPSIS
        Creates the rule that turns a PC off, or puts it to sleep, when its downloads are done.

    .DESCRIPTION
        Returns a rule hashtable that follows the rule contract (Test-RuleContract).
        Test-ShutdownNeeded decides when. Then the countdown runs, on the display and with a
        button to keep the PC on. After that button the PC stays on until another download
        has finished. The same goes after a shutdown, so a PC that wakes up again doesn't go
        back to sleep right away.

        - This PC gets a normal shutdown: a program with unsaved work can hold it back.
        - Another PC where nobody is signed in too. When someone signs in at the last moment,
          Windows refuses it.
        - Another PC where someone is signed in, with WhenSignedIn on Warn: that user gets a
          message when the countdown starts. Windows refuses a normal shutdown then, so this
          one closes everything. That only happens to users who got the message: when it could
          not be shown, or someone signs in after it, Windows refuses the shutdown and the
          countdown starts again with a new message. Windows never refuses to go to sleep, so
          the rule itself checks that for Sleep, and the other PC once more (Invoke-ComputerAction).

        On another PC it is not sent any more when the last read shows a new download.

        An attempt that fails is tried again after a minute, with a new countdown.

    .PARAMETER Settings
        The settings of the rule, from the config.

    .PARAMETER Adapters
        The adapters of the PC.

    .PARAMETER Target
        For another PC: one of the Targets of New-ComputerPoller, with its ActionQueue.

    .PARAMETER ComputerName
        For another PC: its name.

    .EXAMPLE
        $rule = New-ShutdownWhenDoneRule -Settings $settings -Adapters $adapters
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rule in memory, its actions run through Invoke-RuleAction')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$Settings,

        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [System.Collections.IDictionary]$Target,

        [string]$ComputerName
    )

    if ($ComputerName -and -not $Target.ActionQueue) { throw "There is no connection to $ComputerName to send its actions to" }
    $retrySeconds = 60
    $source = if ($ComputerName) { "Rule ShutdownWhenDone on $ComputerName" } else { 'Rule ShutdownWhenDone' }
    $memory = @{}
    $failed = @{}
    $look = @{
        Memory      = $memory
        Settings    = $Settings
        IsCentral   = -not $ComputerName
        WithButtons = @((Get-PausableAdapter -Adapters $Adapters).Keys)
    }
    # A closure (GetNewClosure) cannot see the module's private functions by name
    $test = ${function:Test-ShutdownNeeded}
    $shutdown = ${function:Invoke-PcShutdown}
    $sleeps = $Settings.Action -eq 'Sleep'

    # From now on only a new download counts
    $reset = {
        $memory.Finished = $false
        $memory.Failed = @{}
        $memory.Pending = $false
        $memory.TryAt = $null
    }.GetNewClosure()

    $queue = if ($ComputerName) { , $Target.ActionQueue } else { , [System.Collections.Generic.Queue[object]]::new() }
    $rule = @{
        Name          = 'ShutdownWhenDone'
        Countdown     = $Settings.CountdownSeconds
        CountdownText = if ($sleeps) { 'Going to sleep' } else { 'Shutting down' }
        Condition     = {
            param($State, $Computers, $Now)
            & $test @look -State $State -Computers $Computers -Now $Now
        }.GetNewClosure()
        Pending       = { [bool]$memory.Pending }.GetNewClosure()
        Notice        = { $memory.Notice }.GetNewClosure()
        # A button on the display
        Command       = {
            param($Action, $Key)
            if ($Action -eq 'KeepOn') {
                & $reset
                # The countdown can just have ended. What is on its way can't be stopped
                foreach ($waiting in @($queue)) {
                    $null = $queue.Dequeue()
                    if ($waiting.Started -or $waiting.Source -ne $source) { $queue.Enqueue($waiting) }
                }
            }
            elseif ($Action -eq 'Cancel' -and $memory.Cancelled) { $memory.Cancelled[$Key] = $true }
        }.GetNewClosure()
    }

    if (-not $ComputerName) {
        $rule.Action = {
            & $shutdown -Action $(if ($sleeps) { 'Sleep' } else { 'Shutdown' })
            & $reset
        }.GetNewClosure()
        return $rule
    }

    # Made here: a closure inside another closure can't see the variables of this function
    $onEnd = {
        param($Result)
        # Maybe is most likely the shutdown itself, that also breaks the connection
        if ($Result -ne 'Failed') {
            & $reset
            $Target.TurnedOff = Get-Date
        }
        else { $memory.TryAt = [datetime]::UtcNow.AddSeconds($retrySeconds) }
    }.GetNewClosure()
    $warn = {
        param($Result)
        # Not after Maybe: then nobody knows whether they saw it
        if ($Result -eq 'Done') { $memory.Warned = $memory.ToWarn }
    }.GetNewClosure()
    $withButtons = $look.WithButtons
    $blocker = {
        $new = $Target.Items | Where-Object { $_.Status -in 'Downloading', 'Waiting' -or ($_.Status -eq 'Paused' -and $_.Source -in $withButtons) }
        if ($new) { 'a new download started' }
    }.GetNewClosure()
    $rule.CountdownStart = {
        param($State, $Seconds)
        $memory.Warned = @()
        $memory.ToWarn = $State.SignedIn.Users
        if (-not $State.SignedIn.Users) { return }
        $text = if ($sleeps) { "The downloads of this PC are done. It goes to sleep in $Seconds seconds." }
        else { "The downloads of this PC are done. It shuts down in $Seconds seconds, and work that isn't saved will be lost. Save it now." }
        $queue.Enqueue(@{ Action = 'Message'; Message = $text; Seconds = $Seconds; Id = ''; Source = $source; Time = Get-Date; Started = $false; WaitSeconds = 10; Failed = $failed; OnEnd = $warn })
    }.GetNewClosure()
    $rule.Action = {
        param($State)
        $users = $State.SignedIn.Users
        $allWarned = $users -and @($users | Where-Object { $_ -notin $memory.Warned }).Count -eq 0
        $action = if ($sleeps) { 'Sleep' } elseif ($allWarned) { 'ForceShutdown' } else { 'Shutdown' }
        if ($sleeps -and $users -and -not $allWarned) { throw 'Not everyone who is signed in got the message' }
        # Until the answer is there, it is not asked again
        $memory.TryAt = [datetime]::MaxValue
        $queue.Enqueue(@{
                Action = $action; Users = $users; Id = ''; Source = $source; Time = Get-Date; Started = $false; WaitSeconds = 10; Failed = $failed
                OnEnd  = $onEnd; Blocker = $blocker
            })
    }.GetNewClosure()
    $rule
}
