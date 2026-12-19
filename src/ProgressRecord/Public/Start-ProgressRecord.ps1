function Start-ProgressRecord {
    <#
    .SYNOPSIS
        Starts the ProgressRecord agent.

    .DESCRIPTION
        Reads the config, opens the collector and the adapters, and then every
        Agent.LocalIntervalSeconds runs one round: measure the speeds, read the
        downloads, send the JSON line to the display and handle its buttons.

        A slow round doesn't push the next one back: the agent only waits for what is
        left of the interval.

        Stop it with Ctrl+C. The CIM session is closed and "Agent stopped" is logged.

    .PARAMETER ConfigPath
        Path to the config file, for example .\config\settings.json. See
        config\settings.example.json for an example.

    .PARAMETER MaxRounds
        Stop after this many rounds. 0 (the default) runs until Ctrl+C. Used for tests
        and short checks.

    .EXAMPLE
        Start-ProgressRecord -ConfigPath .\config\settings.json
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Starts the agent in this window only. Actions on downloads get -WhatIf through Invoke-AdapterAction')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ConfigPath,

        [ValidateRange(0, [int]::MaxValue)]
        [int]$MaxRounds = 0
    )

    $config = Read-ProgressRecordConfig -Path $ConfigPath
    if ($config.Agent.LogFolder) {
        $script:ProgressRecordLogFolder = $config.Agent.LogFolder
    }

    $interval = [timespan]::FromSeconds($config.Agent.LocalIntervalSeconds)
    $dryRun = [bool]$config.Agent.DryRun

    $collector = New-Collector
    $adapters = @(New-BitsAdapter | Where-Object { Test-AdapterContract -Adapter $_ })
    $display = New-ConsoleDisplay

    Write-ProgressRecordLog -Source 'Agent' -Message 'Agent started' -Data ([ordered]@{
            Adapters = ($adapters.Name -join ',')
            Display  = $display.Name
            DryRun   = $dryRun
        })

    $stopwatch = [System.Diagnostics.Stopwatch]::new()
    $round = 0
    try {
        while ($MaxRounds -eq 0 -or $round -lt $MaxRounds) {
            $stopwatch.Restart()
            $round++
            $null = Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $display -DryRun:$dryRun

            $wait = $interval - $stopwatch.Elapsed
            if ($wait -gt [timespan]::Zero -and ($MaxRounds -eq 0 -or $round -lt $MaxRounds)) {
                Start-Sleep -Milliseconds ([int]$wait.TotalMilliseconds)
            }
        }
    }
    finally {
        if ($collector.OwnsSession -and $collector.Session) {
            Remove-CimSession -CimSession $collector.Session -ErrorAction SilentlyContinue
        }
        Write-ProgressRecordLog -Source 'Agent' -Message 'Agent stopped' -Data @{ Rounds = $round }
    }
}
