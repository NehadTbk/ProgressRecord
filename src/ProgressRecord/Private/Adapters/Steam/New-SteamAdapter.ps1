function New-SteamAdapter {
    <#
    .SYNOPSIS
        Creates the adapter for Steam downloads.

    .DESCRIPTION
        Returns an adapter hashtable that follows the adapter contract (Test-AdapterContract).
        It only reads progress: Steam can't be paused cleanly from outside, so Supports is
        empty and the display shows no buttons.

        A PC without Steam gives no downloads. That is logged once, it is not an error.

        Each adapter keeps its own memory of the earlier reads, because Steam doesn't save
        the live progress itself (ConvertTo-SteamProgressItem).

    .EXAMPLE
        $steam = New-SteamAdapter
        $items = & $steam.GetProgress
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the adapter in memory, and the adapter only reads')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $memory = @{}
    $notes = @{ NotInstalled = $false }
    $read = ${function:Get-SteamDownloadInfo}
    $convert = ${function:ConvertTo-SteamProgressItem}
    $log = ${function:Write-ProgressRecordLog}

    # The functions are captured as script blocks because a closure (GetNewClosure) cannot
    # see the module's private functions by name
    @{
        Name        = 'Steam'
        Supports    = @()
        GetProgress = {
            $info = & $read
            if ($info.Installed) {
                & $convert -Info $info -Memory $memory -Now (Get-Date)
            }
            elseif (-not $notes.NotInstalled) {
                $notes.NotInstalled = $true
                & $log -Source 'Adapter Steam' -Message 'Steam is not installed on this PC, there is nothing to follow'
            }
        }.GetNewClosure()
    }
}
