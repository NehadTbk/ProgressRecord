function Update-DoneMemory {
    <#
    .SYNOPSIS
        Keeps track of whether the downloads of a PC are done, for the rule ShutdownWhenDone
        and the notice of a group (Update-GroupNotice).

    .DESCRIPTION
        Compares the downloads with the last time. The memory is a hashtable that gets:

        - Busy      true while something downloads or waits, or while a download with buttons
                    is paused. A game can stay paused in Steam for weeks, so that doesn't count
        - Finished  true after a download of at least MinBytes finished. Only one that was seen
                    before it was done, so an old one from before the start doesn't count.
                    The rule makes it false again after a shutdown or the Keep on button
        - Failed    the downloads that failed while the agent was running, by 'source|id'
        - Known     the unfinished downloads of the last time
        - Cancelled the downloads that the user cancelled with the button, by 'source|id'

        A download that is gone was finished by the program that started it, or cancelled.
        It counts as finished when it was almost done: at its last speed it needed less than
        10 seconds. Otherwise the user cancelled it, and then nothing should shut down until
        another download finishes. A small one that is gone changes nothing, unless it was
        cancelled with the button: Windows Update often lists a small one for a moment.

        Must only be called with a state in which every source could be read.

    .PARAMETER State
        The state of the PC (New-AgentState).

    .PARAMETER Memory
        The hashtable described above, empty the first time.

    .PARAMETER WithButtons
        The names of the adapters that can pause and resume.

    .PARAMETER MinBytes
        A smaller download doesn't count. Windows downloads small Defender updates every day,
        and those look the same as a Windows Update.

    .EXAMPLE
        Update-DoneMemory -State $state -Memory $memory -WithButtons 'Bits'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory,

        [AllowEmptyCollection()]
        [string[]]$WithButtons = @(),

        [long]$MinBytes = 50MB
    )

    $almostSeconds = 10
    foreach ($part in 'Known', 'Failed', 'Cancelled') { if (-not $Memory[$part]) { $Memory[$part] = @{} } }

    $busy = $false
    $known = @{}
    $listed = @{}
    foreach ($item in $State.Items) {
        $key = "$($item.Source)|$($item.Id)"
        $listed[$key] = $true
        $before = $Memory.Known[$key]
        # Some sources forget the size when it is done
        $size = [math]::Max([math]::Max([long]$item.BytesDone, [long]$item.BytesTotal), [long]$before.Size)

        if ($item.Status -in 'Downloading', 'Waiting', 'Paused') {
            $left = if ($null -ne $item.BytesTotal) { [math]::Max([long]0, $item.BytesTotal - $item.BytesDone) }
            $known[$key] = @{ Size = $size; Left = $left; Speed = [double]$item.Speed; Running = $item.Status -eq 'Downloading' }
            $Memory.Failed.Remove($key)
            if ($item.Status -ne 'Paused' -or $item.Source -in $WithButtons) { $busy = $true }
        }
        elseif ($before -and $item.Status -eq 'Done') {
            if ($size -ge $MinBytes) { $Memory.Finished = $true }
        }
        elseif ($before -and $item.Status -eq 'Failed') { $Memory.Failed[$key] = $item.Name }
    }

    $stopped = $false
    foreach ($key in $Memory.Known.Keys) {
        if ($listed[$key]) { continue }
        $gone = $Memory.Known[$key]
        if ($gone.Size -lt $MinBytes -and -not $Memory.Cancelled[$key]) { continue }
        $almost = -not $Memory.Cancelled[$key] -and $gone.Running -and $null -ne $gone.Left -and $gone.Left -le $gone.Speed * $almostSeconds
        if ($almost) { $Memory.Finished = $true } else { $stopped = $true }
        $Memory.Cancelled.Remove($key)
    }
    # Also when another one finished in the same second
    if ($stopped) { $Memory.Finished = $false }
    foreach ($key in @($Memory.Failed.Keys)) { if (-not $listed[$key]) { $Memory.Failed.Remove($key) } }

    $Memory.Known = $known
    $Memory.Busy = $busy
}
