function Get-PausableAdapter {
    <#
    .SYNOPSIS
        Returns the adapters that can pause and resume, as a hashtable by name.

    .PARAMETER Adapters
        The adapters of a PC.

    .EXAMPLE
        $able = Get-PausableAdapter -Adapters $adapters
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Adapters
    )

    $able = @{}
    foreach ($adapter in $Adapters) {
        if ($adapter -and 'Pause' -in $adapter.Supports -and 'Resume' -in $adapter.Supports) { $able[$adapter.Name] = $adapter }
    }
    $able
}
