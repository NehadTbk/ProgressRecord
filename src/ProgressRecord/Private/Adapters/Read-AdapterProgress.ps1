function Read-AdapterProgress {
    <#
    .SYNOPSIS
        Asks every adapter of one PC for its downloads.

    .DESCRIPTION
        Returns a hashtable with:

        - Items   the progress items of all adapters
        - Unread  the names of the adapters that could not be read. Without this, a source
                  that fails looks the same as a source without downloads, and a rule could
                  shut down a PC that is still downloading

        An adapter that fails is logged and doesn't stop the others.

    .PARAMETER Adapters
        The adapters, already checked with Test-AdapterContract.

    .PARAMETER ComputerName
        For another PC: its name, only used in the log.

    .EXAMPLE
        $read = Read-AdapterProgress -Adapters $adapters
        $read.Items
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Adapters,

        [string]$ComputerName
    )

    $unread = [System.Collections.Generic.List[string]]::new()
    $items = foreach ($adapter in $Adapters) {
        $source = "Adapter $($adapter.Name)"
        if ($ComputerName) { $source += " on $ComputerName" }
        $answer = @{ Read = $false }
        Invoke-Safely -Source $source -Default @() -ScriptBlock {
            & $adapter.GetProgress
            $answer.Read = -not $adapter.IsRead -or [bool](& $adapter.IsRead)
        }
        if (-not $answer.Read) { $unread.Add($adapter.Name) }
    }
    @{ Items = @($items); Unread = $unread.ToArray() }
}
