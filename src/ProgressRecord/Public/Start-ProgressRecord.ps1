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

        Stop it with Ctrl+C or by closing the virtual display. The window and the CIM
        session are closed and "Agent stopped" is logged.

    .PARAMETER ConfigPath
        Path to the config file, for example .\config\settings.json. See
        config\settings.example.json for an example.

    .PARAMETER Display
        Virtual (default) opens the WinForms window with the buttons. Console prints each
        JSON line, useful to check the lines.

    .PARAMETER DryRun
        Dry run: everything is shown and logged, but Pause, Resume and Cancel only log
        what they would do. Overrides Agent.DryRun in the config, so -DryRun:$false
        turns it off. -WhatIf also turns dry run on.

    .PARAMETER MaxRounds
        Stop after this many rounds. 0 (the default) runs until Ctrl+C. Used for tests
        and short checks.

    .EXAMPLE
        Start-ProgressRecord -ConfigPath .\config\settings.json

    .EXAMPLE
        Start-ProgressRecord -ConfigPath .\config\settings.json -DryRun

    .EXAMPLE
        Start-ProgressRecord -ConfigPath .\config\settings.json -Display Console
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$ConfigPath,

        [ValidateSet('Virtual', 'Console')]
        [string]$Display = 'Virtual',

        [switch]$DryRun,

        [ValidateRange(0, [int]::MaxValue)]
        [int]$MaxRounds = 0
    )

    $config = Read-ProgressRecordConfig -Path $ConfigPath
    # Agent.LogFolder only counts for this run: put back afterwards, so a next run
    # without it uses the default folder again
    $previousLogFolder = $script:ProgressRecordLogFolder
    if ($config.Agent.LogFolder) {
        $script:ProgressRecordLogFolder = $config.Agent.LogFolder
    }

    $computers = @(Get-ProgressRecordComputer -Config $config)
    $interval = [timespan]::FromSeconds($config.Agent.LocalIntervalSeconds)
    $dryRun = if ($PSBoundParameters.ContainsKey('DryRun')) { [bool]$DryRun } else { [bool]$config.Agent.DryRun }
    # -WhatIf (or No at -Confirm) also means dry run: then actions on downloads are only logged
    if (-not $dryRun -and -not $PSCmdlet.ShouldProcess('downloads', 'Pause, resume and cancel from the display')) {
        $dryRun = $true
    }

    $collector = $null
    $screen = $null
    $stopwatch = [System.Diagnostics.Stopwatch]::new()
    $round = 0
    try {
        # Inside the try, so a failing start still closes what was already opened
        $collector = New-Collector
        $adapters = @(New-BitsAdapter | Where-Object { Test-AdapterContract -Adapter $_ })
        $screen = if ($Display -eq 'Virtual') { Start-VirtualDisplay } else { New-ConsoleDisplay }

        Write-ProgressRecordLog -Source 'Agent' -Message 'Agent started' -Data ([ordered]@{
                Computers = ($computers.Name -join ',')
                Adapters  = ($adapters.Name -join ',')
                Display   = $screen.Name
                DryRun    = $dryRun
            })

        # Say it at the start when a PC has no credential or a broken one. Never stops the agent
        foreach ($computer in $computers | Where-Object { -not $_.IsCentral }) {
            Invoke-Safely -Source "Computer $($computer.Name)" -ScriptBlock {
                if (-not (Get-ProgressRecordCredential -ComputerName $computer.Name)) {
                    Write-ProgressRecordLog -Source "Computer $($computer.Name)" -Message 'No saved credential, the Windows login of the agent is used'
                }
            }
        }

        while ($MaxRounds -eq 0 -or $round -lt $MaxRounds) {
            if ($screen.IsClosed -and (& $screen.IsClosed)) {
                Write-ProgressRecordLog -Source 'Agent' -Message 'The display was closed'
                break
            }
            $stopwatch.Restart()
            $round++
            $null = Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $screen -DryRun:$dryRun

            $wait = $interval - $stopwatch.Elapsed
            if ($wait -gt [timespan]::Zero -and ($MaxRounds -eq 0 -or $round -lt $MaxRounds)) {
                Start-Sleep -Milliseconds ([int]$wait.TotalMilliseconds)
            }
        }
    }
    finally {
        if ($screen -and $screen.Close) {
            Invoke-Safely -Source "Display $($screen.Name)" -ScriptBlock { & $screen.Close }
        }
        if ($collector -and $collector.OwnsSession -and $collector.Session) {
            # Our own session, also closed in a dry run
            Remove-CimSession -CimSession $collector.Session -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        }
        Write-ProgressRecordLog -Source 'Agent' -Message 'Agent stopped' -Data @{ Rounds = $round }
        $script:ProgressRecordLogFolder = $previousLogFolder
    }
}
