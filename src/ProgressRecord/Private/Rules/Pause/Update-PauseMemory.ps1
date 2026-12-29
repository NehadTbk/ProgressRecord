function Update-PauseMemory {
    <#
    .SYNOPSIS
        Compares the downloads that rules paused with what the PC says now.

    .DESCRIPTION
        The rules that pause downloads share one memory per PC, so a download with two reasons
        to be paused only runs again when both are over. The memory is a hashtable with:

        - Paused     what the rules paused, by 'source|id'. Each one has Id, Source, Name,
                     Reasons (the names of the rules), Seen (the PC said that it is paused),
                     Resuming (the rule that sent a resume, until the PC says that it runs),
                     Sent (the last action), TryAt (not sent again before this time) and
                     Failed (the last error per action)
        - LeftAlone  per rule the downloads that it must not pause again for now, because the
                     user resumed them or Windows refused the pause. The rule decides when that
                     is over

        This function only updates the memory. Downloads of a source that can't be read now
        stay as they are.

    .PARAMETER State
        The state of the PC (New-AgentState).

    .PARAMETER Memory
        The hashtable described above, empty the first time.

    .EXAMPLE
        Update-PauseMemory -State $state -Memory $pauses
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$State,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Memory
    )

    foreach ($part in 'Paused', 'LeftAlone') { if (-not $Memory[$part]) { $Memory[$part] = @{} } }

    $items = @{}
    foreach ($item in $State.Items) { $items["$($item.Source)|$($item.Id)"] = $item }

    foreach ($key in @($Memory.Paused.Keys)) {
        $known = $Memory.Paused[$key]
        if ($known.Source -in $State.Unread) { continue }
        $status = $items[$key].Status

        if ($status -eq 'Paused') {
            $known.Seen = $true
            continue
        }
        if ($status -in 'Downloading', 'Waiting') {
            # Not paused yet, another PC needs a few seconds for that
            if (-not $known.Resuming -and -not $known.Seen -and -not $known.Failed.Contains('Pause')) { continue }
            if (-not $known.Resuming) {
                # It was paused and runs again, so the user resumed it. Or Windows refused the pause
                foreach ($rule in $known.Reasons) {
                    if (-not $Memory.LeftAlone[$rule]) { $Memory.LeftAlone[$rule] = @{} }
                    $Memory.LeftAlone[$rule][$key] = $true
                }
            }
        }
        # Runs again, finished, failed or cancelled
        $Memory.Paused.Remove($key)
    }
}
