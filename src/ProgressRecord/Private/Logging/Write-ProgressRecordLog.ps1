function Write-ProgressRecordLog {
    <#
    .SYNOPSIS
        Writes one line to the ProgressRecord log.

    .DESCRIPTION
        Every part of the agent logs through this function, so all entries look the same:

            2026-12-18T07:14:10.123+01:00 [Warning] [Rule ShutdownWhenDone] Action failed Speed=1234.5

        - One file per day, ProgressRecord_<yyyy-MM-dd>.log, in the log folder.
        - Times and numbers always use the invariant culture. On a Dutch Windows a decimal
          number would otherwise be written with a comma.
        - Warnings and errors are also shown as a warning in the console, info only with -Verbose.
        - Writing the log never stops the agent: when the file cannot be written, a
          warning is shown instead.
        - The first entry of a day in a folder removes log files older than 14 days
          from it, except in a dry run (-WhatIf).
        - Line breaks in a message or value are written as \r and \n.

    .PARAMETER Message
        What happened.

    .PARAMETER Source
        Where it happened, for example 'Adapter Bits', 'Rule ShutdownWhenDone' or 'PR-VM01'.

    .PARAMETER Level
        Info, Warning or Error. Default Info.

    .PARAMETER Data
        Extra values, written as Name=Value after the message.

    .PARAMETER LogFolder
        Folder for the log files. Defaults to $script:ProgressRecordLogFolder when the agent
        has set it, otherwise %LOCALAPPDATA%\ProgressRecord\logs.

    .EXAMPLE
        Write-ProgressRecordLog -Source 'Adapter Bits' -Message 'Job paused' -Data @{ Speed = 1234.5 }
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$Message,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [ValidateSet('Info', 'Warning', 'Error')]
        [string]$Level = 'Info',

        [System.Collections.IDictionary]$Data,

        [string]$LogFolder
    )

    $invariant = [cultureinfo]::InvariantCulture

    if (-not $LogFolder) {
        $LogFolder = if ($script:ProgressRecordLogFolder) {
            $script:ProgressRecordLogFolder
        }
        else {
            Join-Path $env:LOCALAPPDATA 'ProgressRecord\logs'
        }
    }

    # One entry must stay one line, also when a message or value has line breaks
    $flat = { param($Text) ([string]$Text) -replace "`r", '\r' -replace "`n", '\n' }

    # A warning set to stop must never turn logging into an error
    $warningAction = if ($WarningPreference -in 'Stop', 'Inquire') { 'Continue' } else { $WarningPreference }

    $now = [datetime]::Now
    $line = '{0} [{1}] [{2}] {3}' -f $now.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz', $invariant), $Level, (& $flat $Source), (& $flat $Message)

    if ($Data) {
        $pairs = foreach ($key in $Data.Keys) {
            $value = $Data[$key]
            $text = if ($value -is [datetime]) {
                $value.ToString('o', $invariant)
            }
            else {
                [System.Convert]::ToString($value, $invariant)
            }
            $text = & $flat $text
            if ($text -match '\s') { $text = '"{0}"' -f $text }
            '{0}={1}' -f (& $flat $key), $text
        }
        $line = '{0} {1}' -f $line, ($pairs -join ' ')
    }

    switch ($Level) {
        'Info' { Write-Verbose "[$Source] $Message" }
        'Warning' { Write-Warning "[$Source] $Message" -WarningAction $warningAction }
        'Error' { Write-Warning "ERROR [$Source] $Message" -WarningAction $warningAction }
    }

    try {
        if (-not (Test-Path -LiteralPath $LogFolder -PathType Container)) {
            $null = New-Item -Path $LogFolder -ItemType Directory -Force -WhatIf:$false -Confirm:$false -ErrorAction Stop
        }

        # Clean up once a day per folder, and never in a dry run
        $today = $now.ToString('yyyy-MM-dd', $invariant)
        if (-not $script:ProgressRecordLogCleanedOn) { $script:ProgressRecordLogCleanedOn = @{} }
        if ($script:ProgressRecordLogCleanedOn[$LogFolder] -ne $today -and -not $WhatIfPreference) {
            $script:ProgressRecordLogCleanedOn[$LogFolder] = $today
            Clear-ProgressRecordLog -LogFolder $LogFolder -Confirm:$false
        }

        $file = Join-Path $LogFolder "ProgressRecord_$today.log"
        Add-Content -LiteralPath $file -Value $line -Encoding utf8 -WhatIf:$false -ErrorAction Stop
    }
    catch {
        Write-Warning "Log: could not write to ${LogFolder}: $($_.Exception.Message)" -WarningAction $warningAction
    }
}
