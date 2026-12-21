function Get-DiskWriteBytesPerSecond {
    <#
    .SYNOPSIS
        Reads how many bytes per second a PC writes to its disks.

    .DESCRIPTION
        DiskWriteBytesPersec of the _Total instance of
        Win32_PerfFormattedData_PerfDisk_PhysicalDisk. Used for the central PC and, in
        the background, for the other PCs.

    .PARAMETER CimSession
        The open CimSession of the PC.

    .EXAMPLE
        Get-DiskWriteBytesPerSecond -CimSession $session
    #>
    [CmdletBinding()]
    [OutputType([double])]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$CimSession
    )

    $disk = Get-CimInstance -CimSession $CimSession -ClassName Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
    [double]($disk | Select-Object -First 1).DiskWriteBytesPersec
}
