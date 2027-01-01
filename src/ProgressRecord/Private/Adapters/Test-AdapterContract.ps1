function Test-AdapterContract {
    <#
    .SYNOPSIS
        Checks that an adapter follows the adapter contract.

    .DESCRIPTION
        An adapter is a hashtable that describes one download source (BITS, Steam,
        Windows Update and so on). It must have:

        - Name         the name of the source, for example 'Bits'
        - Supports     the actions it can do: none, or any of Pause, Resume and Cancel
        - GetProgress  a script block that returns the current downloads as progress items
        - Pause, Resume, Cancel
                       a script block for every action listed in Supports, and none for
                       actions that are not listed
        - IsRead       optional, a script block for an adapter that reads in the background and
                       so doesn't fail in GetProgress. Returns $false when the last answer
                       can't be trusted
        - Close        optional, a script block for an adapter that has something open. The
                       agent calls it when it stops

        Returns $true when the adapter is valid and $false when it is not. Every problem
        is written as a warning, so a broken adapter can be skipped without stopping
        the agent.

    .PARAMETER Adapter
        The adapter hashtable to check.

    .EXAMPLE
        $adapter = @{
            Name        = 'Example'
            Supports    = @('Pause', 'Resume')
            GetProgress = { }
            Pause       = { param($Id) }
            Resume      = { param($Id) }
        }
        Test-AdapterContract -Adapter $adapter
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Adapter
    )

    $actions = 'Pause', 'Resume', 'Cancel'
    $problems = [System.Collections.Generic.List[string]]::new()

    if ($Adapter -isnot [System.Collections.IDictionary]) {
        Write-Warning 'Adapter: must be a hashtable'
        return $false
    }

    $label = if ($Adapter['Name'] -is [string] -and $Adapter['Name'].Trim()) { $Adapter['Name'] } else { '(no name)' }

    if ($Adapter['Name'] -isnot [string] -or -not $Adapter['Name'].Trim()) {
        $problems.Add('Name is missing or empty')
    }

    if ($Adapter['GetProgress'] -isnot [scriptblock]) {
        $problems.Add('GetProgress must be a script block')
    }

    if (-not $Adapter.Contains('Supports')) {
        $problems.Add('Supports is missing, use @() for an adapter that only reads progress')
        $supports = @()
    }
    else {
        $supports = @($Adapter['Supports'])
        foreach ($action in $supports) {
            if ($action -notin $actions) {
                $problems.Add("Supports has an unknown action '$action', allowed are $($actions -join ', ')")
            }
        }
    }

    foreach ($action in $actions) {
        $listed = $action -in $supports
        $present = $Adapter.Contains($action)

        if ($listed -and $Adapter[$action] -isnot [scriptblock]) {
            $problems.Add("$action is listed in Supports but has no script block")
        }
        elseif (-not $listed -and $present) {
            $problems.Add("$action has a script block but is not listed in Supports")
        }
    }

    foreach ($part in 'IsRead', 'Close') {
        if ($Adapter.Contains($part) -and $Adapter[$part] -isnot [scriptblock]) {
            $problems.Add("$part must be a script block")
        }
    }

    foreach ($problem in $problems) {
        Write-Warning "Adapter ${label}: $problem"
    }

    $problems.Count -eq 0
}
