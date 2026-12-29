function Get-DriveFreeSpace {
    <#
    .SYNOPSIS
        Reads how much space is free on some drives of a PC.

    .DESCRIPTION
        Returns a hashtable with the free bytes per drive, $null for a drive that isn't there.
        Only asks for the given drives: a broken one that nothing downloads to is never touched.

        Used for the central PC and, in the background, for the other PCs.

    .PARAMETER CimSession
        The open CimSession of the PC.

    .PARAMETER Drives
        The drives, like 'C:'.

    .EXAMPLE
        (Get-DriveFreeSpace -CimSession $session -Drives 'C:')['C:'] / 1GB
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$CimSession,

        [Parameter(Mandatory)]
        [string[]]$Drives
    )

    $free = @{}
    foreach ($drive in $Drives) {
        $disk = Get-CimInstance -CimSession $CimSession -ClassName Win32_LogicalDisk -Filter "DeviceID='$drive'" -Property DeviceID, FreeSpace -ErrorAction Stop
        $free[$drive] = if ($null -ne $disk.FreeSpace) { [long]$disk.FreeSpace }
    }
    $free
}
