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
        - The first entry of a day removes log files older than 14 days.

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

    $now = [datetime]::Now
    $line = '{0} [{1}] [{2}] {3}' -f $now.ToString('yyyy-MM-ddTHH:mm:ss.fffzzz', $invariant), $Level, $Source, $Message

    if ($Data) {
        $pairs = foreach ($key in $Data.Keys) {
            $value = $Data[$key]
            $text = if ($value -is [datetime]) {
                $value.ToString('o', $invariant)
            }
            else {
                [System.Convert]::ToString($value, $invariant)
            }
            if ($text -match '\s') { $text = '"{0}"' -f $text }
            '{0}={1}' -f $key, $text
        }
        $line = '{0} {1}' -f $line, ($pairs -join ' ')
    }

    switch ($Level) {
        'Info' { Write-Verbose "[$Source] $Message" }
        'Warning' { Write-Warning "[$Source] $Message" }
        'Error' { Write-Warning "ERROR [$Source] $Message" }
    }

    try {
        if (-not (Test-Path -Path $LogFolder -PathType Container)) {
            $null = New-Item -Path $LogFolder -ItemType Directory -Force -WhatIf:$false -ErrorAction Stop
        }

        $today = $now.ToString('yyyy-MM-dd', $invariant)
        if ($script:ProgressRecordLogCleanedOn -ne $today) {
            $script:ProgressRecordLogCleanedOn = $today
            Clear-ProgressRecordLog -LogFolder $LogFolder -WhatIf:$false
        }

        $file = Join-Path $LogFolder "ProgressRecord_$today.log"
        Add-Content -Path $file -Value $line -Encoding utf8 -WhatIf:$false -ErrorAction Stop
    }
    catch {
        Write-Warning "Log: could not write to ${LogFolder}: $($_.Exception.Message)"
    }
}
