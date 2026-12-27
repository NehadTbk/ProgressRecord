function Get-DownloadSource {
    <#
    .SYNOPSIS
        The list of download sources, for this PC and for the other PCs.

    .DESCRIPTION
        A new source gets one entry here. Each entry is a hashtable with:

        - Name    the name of its adapter
        - Title   the name in the log when it can't be read on another PC
        - Local   makes the adapter for this PC
        - Remote  makes the adapter for another PC, $null when the source is only followed on
                  this PC. It gets Latest (a hashtable with Data and Time, filled by
                  Update-PollerTarget), the ActionQueue and the name of that PC
        - Code    what runs on the other PC to read the source, as text. The other PC
                  doesn't have the module. Remoting runs as administrator there, so BITS can
                  read the jobs of every user
        - Slow    true when reading can take seconds. It then runs in the background on the
                  other PC (Get-BackgroundAnswer), so that PC doesn't look lost and a button
                  press doesn't have to wait for it

    .EXAMPLE
        $adapters = Get-DownloadSource | ForEach-Object { & $_.Local }
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    @{
        Name   = 'Bits'
        Title  = 'BITS'
        Local  = { New-BitsAdapter }
        Remote = {
            param($Latest, $ActionQueue, $ComputerName)
            New-BitsAdapter -Latest $Latest -ActionQueue $ActionQueue -ComputerName $ComputerName
        }
        Code   = "& { ${function:Get-BitsJobInfo} } -AllUsers"
        Slow   = $false
    }
    @{
        Name   = 'Steam'
        Title  = 'Steam'
        Local  = { New-SteamAdapter }
        Remote = $null
    }
    @{
        Name   = 'WindowsUpdate'
        Title  = 'Windows Update'
        Local  = { New-WindowsUpdateAdapter }
        Remote = {
            param($Latest, $ActionQueue, $ComputerName)
            $null = $ActionQueue
            New-WindowsUpdateAdapter -Latest $Latest -ComputerName $ComputerName
        }
        Code   = "& { ${function:Get-DeliveryOptimizationInfo} }"
        Slow   = $true
    }
}
