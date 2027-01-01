function Get-DeliveryOptimizationInfo {
    <#
    .SYNOPSIS
        Reads the files Windows Update downloads on this PC and returns them as plain values.

    .DESCRIPTION
        Windows Update downloads through Delivery Optimization. That keeps a list of files,
        without the name of the update they belong to. The Store and Office use the same
        list, only the files of Windows Update are returned.

        Returns one object with Drive, the drive of Windows where the files go, and Files, one
        entry per file:

        - FileId      the id of the file. The same file can be downloaded more than once
        - Status      Downloading, Complete, Caching (finished and kept for other PCs) or Paused
        - Size        the size of the whole file. Windows Update often needs only a part of
                      it, so this is not how much will be downloaded
        - Downloaded  bytes downloaded so far

        A finished file drops out of the list after a minute, except the ones that are Caching.

        Windows now and then fails to read the list ("Retreiving file information failed"),
        mostly when something else reads it at the same time. A moment later it works, so it
        only counts as an error after 3 tries.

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
    $tries = 3
    for ($try = 1; ; $try++) {
        try {
            # The warning only says that there are no downloads
            $all = @(Get-DeliveryOptimizationStatus -ErrorAction Stop -WarningAction SilentlyContinue)
            break
        }
        catch {
            if ($try -ge $tries) { throw }
            Start-Sleep -Milliseconds 300
        }
    }

    $files = $all |
        Where-Object { $_.PredefinedCallerApplication -eq 'WU Client Download' } |
        ForEach-Object {
            [pscustomobject]@{
                FileId     = [string]$_.FileId
                Status     = [string]$_.Status
                Size       = [long]$_.FileSize
                Downloaded = [long]$_.TotalBytesDownloaded
            }
        }

    [pscustomobject]@{ Files = @($files); Drive = $env:SystemDrive }
}
