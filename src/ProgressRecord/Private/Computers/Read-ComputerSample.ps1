function Read-ComputerSample {
    <#
    .SYNOPSIS
        Reads the speeds and the downloads of another PC once.

    .DESCRIPTION
        Runs in the background (see New-PollerPool). Only reads and returns plain values,
        the agent turns them into speeds and progress items. Returns a hashtable with:

        - NetBytes, DiskBytes  bytes per second, 0 when they could not be read
        - Sources              per download source that was read its Data, Time and Slow. A source
                               that failed, or that has no new answer yet, is not in it
        - SourcesAnswered      true when the PC answered for at least one source
        - Errors               one text per part that failed, empty when all went well
        - Pending              the titles of the slow sources that have no answer yet and no error
        - Answered             false when every part failed
        - Broken               true when one of the two connections seems to be gone, so
                               the PC must be connected again. The other one can still work

        The parts are apart from each other, so a failed speed doesn't hide the downloads, and
        a source that fails doesn't hide the others.

    .PARAMETER CimSession
        The open CimSession of the PC.

    .PARAMETER PSSession
        The open PSSession of the PC.

    .PARAMETER Sources
        The sources to read, the entries of Get-DownloadSource: Name, Title, Code and Slow.

    .PARAMETER ExcludeAdapter
        Network adapters to leave out of the network speed.

    .EXAMPLE
        Read-ComputerSample -CimSession $cim -PSSession $session -Sources $sources -ExcludeAdapter '*VPN*'
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [object]$PSSession,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Sources,

        [string[]]$ExcludeAdapter = @()
    )

    $ErrorActionPreference = 'Stop'
    $sample = @{ NetBytes = 0.0; DiskBytes = 0.0; Sources = @{}; SourcesAnswered = $false; Errors = @(); Pending = @(); Answered = $true; Broken = $false }

    try { $sample.NetBytes = Get-NetworkBytesPerSecond -CimSession $CimSession -ExcludeAdapter $ExcludeAdapter }
    catch { $sample.Errors += "network speed: $($_.Exception.Message)" }

    try { $sample.DiskBytes = Get-DiskWriteBytesPerSecond -CimSession $CimSession }
    catch { $sample.Errors += "disk speed: $($_.Exception.Message)" }

    # Only the two speeds so far
    $speedsFailed = $sample.Errors.Count -eq 2
    $sourceFailed = $false
    foreach ($source in $Sources) {
        try {
            $new = $true
            if ($source.Slow) {
                $code = [scriptblock]::Create(${function:Get-BackgroundAnswer})
                $answer = Invoke-Command -Session $PSSession -ScriptBlock $code -ArgumentList $source.Name, $source.Code -ErrorAction Stop
                if ($answer.Error) { $sample.Errors += "$($source.Title): $($answer.Error)" }
                elseif (-not $answer.Ready) { $sample.Pending += $source.Title }
                $new = $answer.Ready
                $data = $answer.Data
            }
            else {
                $data = @(Invoke-Command -Session $PSSession -ScriptBlock ([scriptblock]::Create($source.Code)) -ErrorAction Stop)
            }
            $sample.SourcesAnswered = $true
            if ($new) { $sample.Sources[$source.Name] = @{ Data = $data; Time = Get-Date; Slow = [bool]$source.Slow } }
        }
        catch {
            $sourceFailed = $true
            $sample.Errors += "$($source.Title): $($_.Exception.Message)"
        }
    }

    $sample.Answered = $sample.SourcesAnswered -or -not $speedsFailed
    # A source itself can also fail on a PC, then the connection is still open
    $sample.Broken = $speedsFailed -or ($sourceFailed -and $PSSession.State -ne 'Opened')
    $sample
}
