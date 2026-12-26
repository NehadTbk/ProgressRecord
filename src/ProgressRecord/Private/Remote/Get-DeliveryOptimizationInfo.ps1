function Get-DeliveryOptimizationInfo {
    <#
    .SYNOPSIS
        Reads the files Windows Update downloads on this PC and returns them as plain values.

    .DESCRIPTION
        Windows Update downloads through Delivery Optimization. That keeps a list of files,
        without the name of the update they belong to. The Store and Office use the same
        list, only the files of Windows Update are returned.

        Returns one object with Files, one entry per file:

        - FileId      the id of the file. The same file can be downloaded more than once
        - Status      Downloading, Complete, Caching (finished and kept for other PCs) or Paused
        - Size        the size of the whole file. Windows Update often needs only a part of
                      it, so this is not how much will be downloaded
        - Downloaded  bytes downloaded so far

        A finished file drops out of the list after a minute, except the ones that are Caching.

        Only reads, and only returns plain values (text and numbers). Written for Windows
        PowerShell 5.1, so it can run on the other PCs. This can take seconds when Windows is
        busy, so it runs in the background.

    .EXAMPLE
        (Get-DeliveryOptimizationInfo).Files
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    # Also stops when the command itself is missing, -ErrorAction Stop doesn't cover that
    $ErrorActionPreference = 'Stop'
    $files = Get-DeliveryOptimizationStatus -ErrorAction Stop |
        Where-Object { $_.PredefinedCallerApplication -eq 'WU Client Download' } |
        ForEach-Object {
            [pscustomobject]@{
                FileId     = [string]$_.FileId
                Status     = [string]$_.Status
                Size       = [long]$_.FileSize
                Downloaded = [long]$_.TotalBytesDownloaded
            }
        }

    [pscustomobject]@{ Files = @($files) }
}
