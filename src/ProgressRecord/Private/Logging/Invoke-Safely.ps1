function Invoke-Safely {
    <#
    .SYNOPSIS
        Runs one piece of work so that a failure is logged instead of stopping the agent.

    .DESCRIPTION
        The error handling pattern of ProgressRecord. The agent loop runs every adapter,
        rule and PC through this function:

        - Success: returns what the script block returns.
        - Failure: logs the error with its source, message and line number, and returns
          only -Default, never part of the output. Errors that would normally only print
          a message, and programs that end with an error code, also count as a failure,
          so half-finished work is never treated as done.

    .PARAMETER Source
        Where the work belongs, for example 'Adapter Bits' or 'PR-VM01'. Used in the log.

    .PARAMETER ScriptBlock
        The work to do.

    .PARAMETER Default
        What to return when the work fails. Default $null.

    .EXAMPLE
        $items = Invoke-Safely -Source 'Adapter Bits' -ScriptBlock { & $adapter.GetProgress } -Default @()
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(Mandatory)]
        [scriptblock]$ScriptBlock,

        [object]$Default = $null
    )

    # Output is held back until the work has finished, so a failure never passes on
    # a half result next to the default
    $output = [System.Collections.Generic.List[object]]::new()

    try {
        # Inside the work, every error stops it and lands in the catch below
        $ErrorActionPreference = 'Stop'
        # A program that ends with an error code also counts as failed
        $PSNativeCommandUseErrorActionPreference = $true
        & $ScriptBlock | ForEach-Object { $output.Add($_) }
    }
    catch {
        $line = $_.InvocationInfo.ScriptLineNumber
        $where = if ($line) { " (line $line)" } else { '' }
        Write-ProgressRecordLog -Level Error -Source $Source -Message "$($_.Exception.Message)$where"
        return $Default
    }

    foreach ($item in $output) {
        $item
    }
}
