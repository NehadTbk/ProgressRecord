function Clear-ProgressRecordLog {
    <#
    .SYNOPSIS
        Removes ProgressRecord log files older than a number of days.

    .DESCRIPTION
        Only removes files named ProgressRecord_*.log, so nothing else in the folder is
        touched. Write-ProgressRecordLog calls this once a day. A file that cannot be
        removed gives a warning and the rest goes on.

    .PARAMETER LogFolder
        Folder with the log files.

    .PARAMETER Days
        Keep files changed in the last this many days. Default 14.

    .EXAMPLE
        Clear-ProgressRecordLog -LogFolder "$env:LOCALAPPDATA\ProgressRecord\logs" -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$LogFolder,

        [ValidateRange(1, 3650)]
        [int]$Days = 14
    )

    $limit = [datetime]::Now.AddDays(-$Days)
    $oldFiles = Get-ChildItem -LiteralPath $LogFolder -Filter 'ProgressRecord_*.log' -File -ErrorAction SilentlyContinue |
        Where-Object LastWriteTime -lt $limit

    foreach ($file in $oldFiles) {
        if ($PSCmdlet.ShouldProcess($file.FullName, 'Remove old log file')) {
            try {
                Remove-Item -LiteralPath $file.FullName -ErrorAction Stop
            }
            catch {
                Write-Warning "Log: could not remove $($file.Name): $($_.Exception.Message)"
            }
        }
    }
}
