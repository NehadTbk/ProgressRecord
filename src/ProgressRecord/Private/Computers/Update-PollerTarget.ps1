function Update-PollerTarget {
    <#
    .SYNOPSIS
        Works one new sample of another PC into its speeds, downloads and state.

    .DESCRIPTION
        Adds the speeds to the collector of the PC, gives the jobs to its BITS adapter and
        builds its state, the same way as for the central PC. When the jobs could not be
        read, the downloads of the last time stay.

        Errors in the sample are logged when they start and when they are over.

    .PARAMETER Target
        The PC, one of the Targets of New-ComputerPoller.

    .PARAMETER Sample
        What Read-ComputerSample returned.

    .PARAMETER DryRun
        Whether the agent runs in dry run mode, for the state.

    .EXAMPLE
        Update-PollerTarget -Target $target -Sample $sample
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only updates values in memory, changes nothing on the system')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Target,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Sample,

        [switch]$DryRun
    )

    $failed = @($Sample.Errors).Count -gt 0
    if ($failed -and -not $Target.Failing) {
        Write-ProgressRecordLog -Level Error -Source "Computer $($Target.Name)" -Message "Could not read $($Sample.Errors -join '; ')"
    }
    elseif (-not $failed -and $Target.Failing) {
        Write-ProgressRecordLog -Source "Computer $($Target.Name)" -Message 'Reading works again'
    }
    $Target.Failing = $failed

    Add-CollectorSample -Collector $Target.Collector -NetBytes $Sample.NetBytes -DiskBytes $Sample.DiskBytes

    if ($null -ne $Sample.Jobs) {
        $Target.Latest.Jobs = @($Sample.Jobs)
        $Target.Latest.Time = $Sample.Time
        $Target.Items = @(foreach ($adapter in $Target.Adapters) {
                Invoke-Safely -Source "Adapter $($adapter.Name) on $($Target.Name)" -Default @() -ScriptBlock { & $adapter.GetProgress }
            })
    }

    $Target.State = New-AgentState -Collector $Target.Collector -Items $Target.Items -Adapters $Target.Adapters -DryRun:$DryRun
}
