function Test-TrustedHost {
    <#
    .SYNOPSIS
        Checks whether a PC is in the TrustedHosts list of this PC.

    .DESCRIPTION
        In a workgroup, Windows only sends a username and password to a PC in
        TrustedHosts. Reads the list from the registry, because the WSMan: drive needs
        admin rights and a running WinRM service.

        The list can hold wildcards (PR-*, *) and <local>, which stands for every name
        without a dot. A list set by Group Policy is not read, so then the answer can be
        false for a PC that is trusted. The agent only uses it for a warning.

    .PARAMETER ComputerName
        The computer name from the config.

    .EXAMPLE
        Test-TrustedHost -ComputerName PR-VM01
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName
    )

    $key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WSMAN\Client'
    $value = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).trusted_hosts

    foreach ($entry in ([string]$value -split ',').Trim()) {
        if ($entry -eq '<local>' -and $ComputerName -notlike '*.*') { return $true }
        if ($entry -and $ComputerName -like $entry) { return $true }
    }
    $false
}
