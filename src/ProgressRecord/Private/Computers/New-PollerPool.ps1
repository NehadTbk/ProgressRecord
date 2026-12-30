function New-PollerPool {
    <#
    .SYNOPSIS
        Opens a RunspacePool for the reads that run in the background.

    .DESCRIPTION
        One pool reads the other PCs, and Windows Update on this PC has a small one of its
        own, so a slow PC and a slow read here can't hold up each other.

        The runspaces in the pool don't load the module, they only get CimCmdlets and the
        few functions that run there.

        They also don't get the FileSystem provider. Opening a runspace checks every
        drive, and one drive that doesn't answer made that take 4 seconds per runspace
        on Central-PC (11 ms without it). That was the reason for the slow first rounds
        in M0 test 5. So code in the pool can't use files.

        All runspaces stay open until the pool closes. Otherwise PowerShell closes the ones
        that are free after 15 minutes, and with them the connections opened in them, while
        the agent still uses those.

    .PARAMETER Size
        How many runspaces the pool has, so how much work can run at the same time.

    .EXAMPLE
        $pool = New-PollerPool -Size 4
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only opens runspaces inside this process, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([System.Management.Automation.Runspaces.RunspacePool])]
    param(
        [Parameter(Mandatory)]
        [ValidateRange(1, 1000)]
        [int]$Size
    )

    $initial = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
    $initial.Providers.Remove('FileSystem', $null)
    $initial.ImportPSModule('CimCmdlets')

    $functions = @{
        'Open-ComputerSession'         = ${function:Open-ComputerSession}
        'Close-ComputerSession'        = ${function:Close-ComputerSession}
        'Read-ComputerSample'          = ${function:Read-ComputerSample}
        'Get-NetworkBytesPerSecond'    = ${function:Get-NetworkBytesPerSecond}
        'Get-DiskWriteBytesPerSecond'  = ${function:Get-DiskWriteBytesPerSecond}
        'Get-DriveFreeSpace'           = ${function:Get-DriveFreeSpace}
        'Get-BackgroundAnswer'         = ${function:Get-BackgroundAnswer}
        'Get-DeliveryOptimizationInfo' = ${function:Get-DeliveryOptimizationInfo}
        'Invoke-ComputerAction'        = ${function:Invoke-ComputerAction}
        'Get-SignedInUser'             = ${function:Get-SignedInUser}
        'Invoke-PcShutdown'            = ${function:Invoke-PcShutdown}
        'Send-PcMessage'               = ${function:Send-PcMessage}
        'Invoke-BitsJobAction'         = ${function:Invoke-BitsJobAction}
        'Invoke-KeepAwakeTask'         = ${function:Invoke-KeepAwakeTask}
    }
    foreach ($name in $functions.Keys) {
        $initial.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($name, [string]$functions[$name]))
    }

    $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool($Size, $Size, $initial, $Host)
    $pool.Open()
    # The comma keeps PowerShell from trying to unroll the pool
    , $pool
}
