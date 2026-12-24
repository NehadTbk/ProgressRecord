function Start-PollerJob {
    <#
    .SYNOPSIS
        Starts one function in the background, in the pool.

    .DESCRIPTION
        Doesn't wait for it. Returns the job as a hashtable: Handle.IsCompleted tells
        whether it is ready, Receive-PollerJob then gets the answer.

    .PARAMETER Pool
        The pool from New-PollerPool.

    .PARAMETER Command
        The function to run, one of the functions the pool knows.

    .PARAMETER Parameters
        The parameters of that function.

    .EXAMPLE
        $job = Start-PollerJob -Pool $pool -Command 'Open-ComputerSession' -Parameters @{ ComputerName = 'PR-VM01' }
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only starts reading work inside this process, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$Pool,

        [Parameter(Mandatory)]
        [string]$Command,

        [Parameter(Mandatory)]
        [hashtable]$Parameters
    )

    $shell = [powershell]::Create()
    $shell.RunspacePool = $Pool
    [void]$shell.AddCommand($Command).AddParameters($Parameters)
    @{ Command = $Command; Shell = $shell; Handle = $shell.BeginInvoke() }
}
