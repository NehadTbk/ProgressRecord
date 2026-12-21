function Get-ProgressRecordCredentialPath {
    <#
    .SYNOPSIS
        Gives the path of the credential file of one PC.

    .DESCRIPTION
        One file per PC in %LOCALAPPDATA%\ProgressRecord\credentials, outside the config
        and the repo. Only builds the path, the file doesn't have to exist.

        The name has the same form as in the config schema, so it can never point to
        another folder.

    .PARAMETER ComputerName
        The computer name from the config.

    .EXAMPLE
        Get-ProgressRecordCredentialPath -ComputerName PR-VM01
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9-]{0,14}$')]
        [string]$ComputerName
    )

    Join-Path $env:LOCALAPPDATA "ProgressRecord\credentials\$ComputerName.xml"
}
