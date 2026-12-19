function Test-IsAdministrator {
    <#
    .SYNOPSIS
        Checks if the current PowerShell runs as administrator.

    .DESCRIPTION
        Some things only work in an admin window, like seeing the BITS jobs of every
        user. Returns $true when the current user runs with admin rights.

    .EXAMPLE
        if (Test-IsAdministrator) { Get-BitsTransfer -AllUsers }
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
