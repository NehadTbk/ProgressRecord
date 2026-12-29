function Start-ProgressRecord {
    <#
    .SYNOPSIS
        Starts the ProgressRecord agent.

    .DESCRIPTION
        Reads the config, opens the collector and the adapters, and then every
        Agent.LocalIntervalSeconds runs one round: measure the speeds, read the
        downloads, look at the rules, send the JSON line to the display and handle its buttons.

        The other PCs in the config are read in the background, every
        Agent.RemoteIntervalSeconds. The agent never waits for them, so a PC that is slow
        or off doesn't hold up this one. The display starts with an overview of all PCs,
        and shows the details of one PC after a click on it.

        A slow round doesn't push the next one back: the agent only waits for what is
        left of the interval.

        Stop it with Ctrl+C or by closing the virtual display. The window and the CIM
        session are closed, what the rules still have active is undone and "Agent stopped" is
        logged.

    .PARAMETER ConfigPath
        Path to the config file, for example .\config\settings.json. See
        config\settings.example.json for an example.

    .PARAMETER Display
        Virtual (default) opens the WinForms window with the buttons. Console prints each
        JSON line, useful to check the lines.

    .PARAMETER DryRun
        Dry run: everything is shown and logged, but the rules and Pause, Resume and Cancel
        only log what they would do. Overrides Agent.DryRun in the config, so -DryRun:$false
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
    $central = $computers[0]
    # The PC on the detail screen, the display can choose another one
    $selection = @{ Name = $central.Name }
    $activityMemory = @{}
    $interval = [timespan]::FromSeconds($config.Agent.LocalIntervalSeconds)
    $dryRun = if ($PSBoundParameters.ContainsKey('DryRun')) { [bool]$DryRun } else { [bool]$config.Agent.DryRun }
    # -WhatIf (or No at -Confirm) also means dry run: then actions on downloads are only logged
    if (-not $dryRun -and -not $PSCmdlet.ShouldProcess('downloads', 'Pause, resume and cancel from the display, and the rules')) {
        $dryRun = $true
    }

    $collector = $null
    $adapters = @()
    $poller = $null
    $ruleEngine = $null
    $screen = $null
    $stopwatch = [System.Diagnostics.Stopwatch]::new()
    $round = 0
    try {
        # Inside the try, so a failing start still closes what was already opened
        $collector = New-Collector
        $adapters = @(Get-DownloadSource | ForEach-Object { & $_.Local } | Where-Object { Test-AdapterContract -Adapter $_ })
        $screen = if ($Display -eq 'Virtual') { Start-VirtualDisplay } else { New-ConsoleDisplay }

        Write-ProgressRecordLog -Source 'Agent' -Message 'Agent started' -Data ([ordered]@{
                Computers = ($computers.Name -join ',')
                Adapters  = ($adapters.Name -join ',')
                Display   = $screen.Name
                DryRun    = $dryRun
            })

        # The other PCs: connects in the background, so the display never waits for them
        $poller = Invoke-Safely -Source 'Poller' -ScriptBlock { New-ComputerPoller -Computers $computers }
        $ruleEngine = Invoke-Safely -Source 'Rules' -ScriptBlock {
            New-RuleEngine -Computers $computers -Targets @(@{ Name = $central.Name; Adapters = $adapters; Collector = $collector }; $poller.Targets)
        }

        while ($MaxRounds -eq 0 -or $round -lt $MaxRounds) {
            if ($screen.IsClosed -and (& $screen.IsClosed)) {
                Write-ProgressRecordLog -Source 'Agent' -Message 'The display was closed'
                break
            }
            $stopwatch.Restart()
            $round++
            if ($poller) {
                $null = Invoke-Safely -Source 'Poller' -ScriptBlock { Invoke-PollerRound -Poller $poller }
            }
            # A failed round is logged and skipped, it never stops the agent
            $null = Invoke-Safely -Source 'Agent' -ScriptBlock {
                Invoke-AgentRound -Collector $collector -Adapters $adapters -Display $screen -Computer $central -Targets $poller.Targets -Selection $selection -RuleEngine $ruleEngine -ActivityMemory $activityMemory -DryRun:$dryRun
            }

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
        if ($ruleEngine) {
            # Before the connections to the other PCs are closed
            $null = Invoke-Safely -Source 'Rules' -ScriptBlock { Stop-RuleEngine -Engine $ruleEngine -DryRun:$dryRun }
        }
        if ($poller) {
            $null = Invoke-Safely -Source 'Poller' -ScriptBlock { Stop-ComputerPoller -Poller $poller }
        }
        foreach ($adapter in $adapters) {
            if ($adapter.Close) { $null = Invoke-Safely -Source "Adapter $($adapter.Name)" -ScriptBlock { & $adapter.Close } }
        }
        if ($collector -and $collector.OwnsSession -and $collector.Session) {
            # Our own session, also closed in a dry run
            Remove-CimSession -CimSession $collector.Session -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
        }
        Write-ProgressRecordLog -Source 'Agent' -Message 'Agent stopped' -Data @{ Rounds = $round }
        $script:ProgressRecordLogFolder = $previousLogFolder
    }
}
