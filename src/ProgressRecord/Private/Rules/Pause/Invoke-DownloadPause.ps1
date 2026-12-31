function Invoke-DownloadPause {
    <#
    .SYNOPSIS
        Pauses the downloads a rule wants to hold, and resumes the ones it no longer holds.

    .DESCRIPTION
        The action of the rules that pause downloads. A rule calls it again every second, and
        without Hold to let go of everything.

        - A download that another rule paused only gets a second reason. It runs again when
          every rule let go of it.
        - On this PC a pause or resume works right away. On another PC it goes through the
          queue of that PC (Invoke-PollerRound), and a resume is still sent when the agent stops.
        - What was sent but has no effect after a minute is sent again.
        - A pause that fails is not tried again, Update-PauseMemory then leaves that download
          alone. A resume that fails is tried again every minute. Both are logged once, and
          never stop the others.

    .PARAMETER Rule
        The name of the rule.

    .PARAMETER Hold
        The progress items that must be paused now.

    .PARAMETER Memory
        The memory of the paused downloads of this PC (Update-PauseMemory).

    .PARAMETER Adapters
        The adapters of this PC that can pause and resume, by name.

    .PARAMETER Reason
        Why, for the log.

    .PARAMETER Source
        The source in the log.

    .PARAMETER Unread
        Sources that can't be read now. Their downloads stay paused.

    .PARAMETER Now
        The time in UTC.

    .EXAMPLE
        Invoke-DownloadPause -Rule 'LowDiskSpace' -Hold $items -Memory $pauses -Adapters $able -Reason 'low disk space' -Source 'Rule LowDiskSpace'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
        Justification = 'Used in the function inside')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [string]$Rule,

        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Hold = @(),

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Adapters,

        [string]$Reason,

        [Parameter(Mandatory)]
        [string]$Source,

        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$Unread = @(),

        [datetime]$Now = [datetime]::UtcNow
    )

    $retrySeconds = 60

    # Whether it is too soon to try again. More than the whole time left means that the clock
    # was set back
    function Test-TooSoon([object]$Download) {
        $left = ($Download.TryAt - $Now).TotalSeconds
        $left -gt 0 -and $left -le $retrySeconds
    }

    # Returns whether it worked, or for another PC whether it is in the queue. That PC writes
    # its errors in Failed later (Invoke-PollerRound)
    function Send-Action([string]$Action, [object]$Download, [string]$Why) {
        $adapter = $Adapters[$Download.Source]
        $again = $Download.Sent -eq $Action -and -not (Test-TooSoon $Download)
        $Download.TryAt = $Now.AddSeconds($retrySeconds)
        $Download.Sent = $Action
        # On another PC it still has to happen, Invoke-PollerRound logs when it is done
        $verb = if ($Action -eq 'Pause') { 'Paused' } else { 'Resumed' }
        if ($null -ne $adapter.ActionQueue) {
            $verb = if ($Action -eq 'Pause') { 'Pausing' } else { 'Resuming' }
            $adapter.ActionQueue.Enqueue(@{
                    Action = $Action; Id = $Download.Id; Source = $Source; Time = Get-Date; Started = $false
                    WaitSeconds = $retrySeconds; Failed = $Download.Failed; OnStop = $Action -eq 'Resume'
                })
        }
        else {
            try {
                $null = & $adapter[$Action] $Download.Id
                $Download.Failed.Remove($Action)
            }
            catch {
                $problem = $_.Exception.Message
                if ($Download.Failed[$Action] -ne $problem) {
                    $Download.Failed[$Action] = $problem
                    Write-ProgressRecordLog -Level Error -Source $Source -Message "$Action of $($Download.Name) failed: $problem"
                }
                return $false
            }
        }
        if (-not $again) { Write-ProgressRecordLog -Source $Source -Message "$verb $($Download.Name)$Why" }
        $true
    }

    $wanted = @{}
    foreach ($item in $Hold) {
        $key = "$($item.Source)|$($item.Id)"
        $wanted[$key] = $true
        $known = $Memory.Paused[$key]
        # First it has to run again, otherwise that looks like the user resumed it
        if ($known.Resuming) { continue }
        if ($known) {
            if ($Rule -notin $known.Reasons) { $known.Reasons += $Rule }
            if ($known.Seen -or (Test-TooSoon $known)) { continue }
        }
        else {
            $known = @{ Id = $item.Id; Source = $item.Source; Name = $(if ($item.Name) { $item.Name } else { $item.Id }); Reasons = @($Rule); Seen = $false; Resuming = $null; TryAt = $Now; Sent = ''; Failed = @{} }
            $Memory.Paused[$key] = $known
        }
        $null = Send-Action -Action 'Pause' -Download $known -Why ", $Reason"
    }

    foreach ($key in @($Memory.Paused.Keys)) {
        $known = $Memory.Paused[$key]
        if ($wanted[$key] -or $known.Source -in $Unread -or -not (Test-PausedByRule -Memory $Memory -Rule $Rule -Key $key)) { continue }
        # Not every second. The first resume never waits, also not right after the pause
        if ($known.Sent -eq 'Resume' -and (Test-TooSoon $known)) { continue }
        $others = @($known.Reasons | Where-Object { $_ -ne $Rule })
        if ($others) {
            $known.Reasons = $others
            continue
        }
        if (Send-Action -Action 'Resume' -Download $known) {
            $known.Reasons = @()
            $known.Resuming = $Rule
        }
    }
}
