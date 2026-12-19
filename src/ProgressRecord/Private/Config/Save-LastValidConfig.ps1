function Save-LastValidConfig {
    <#
    .SYNOPSIS
        Saves the last valid config copy without ever damaging the copy that is already there.

    .DESCRIPTION
        Writes the config to a temporary file next to the copy first, and only replaces
        the old copy once that write has worked. A failed write (disk full, no access)
        gives a warning and leaves the old copy as it was.

        It also saves in a dry run: the copy is ProgressRecord's own file, like the log,
        and changes nothing on the PC. It's what keeps the agent going when the config
        is broken later.

    .PARAMETER Json
        The valid config as JSON text.

    .PARAMETER Path
        Path of the last valid copy, for example .\config\settings.last-valid.json.

    .EXAMPLE
        Save-LastValidConfig -Json $json -Path .\config\settings.last-valid.json
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Json,

        [Parameter(Mandatory)]
        [string]$Path
    )

    # .NET works from the process folder, not the PowerShell location, so use a full path
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $tempPath = "$fullPath.tmp"

    try {
        [System.IO.File]::WriteAllText($tempPath, $Json)
        [System.IO.File]::Move($tempPath, $fullPath, $true)
    }
    catch {
        Write-Warning "Config: could not save the last valid copy to ${Path}: $($_.Exception.Message)"
        Remove-Item -LiteralPath $tempPath -ErrorAction SilentlyContinue -WhatIf:$false
    }
}
