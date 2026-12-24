function Get-ProgressRecordCredential {
    <#
    .SYNOPSIS
        Reads the saved credential of one PC.

    .DESCRIPTION
        Returns the credential that Save-ProgressRecordCredential saved, or nothing when
        there is no file for this PC. The agent then connects with the Windows login it
        runs under, which is enough in a domain.

        Throws when there is a file but it can't be used: it is damaged, or it was saved
        by another user or on another PC (Windows can only decrypt it for the user and
        the PC that saved it).

    .PARAMETER ComputerName
        The computer name from the config.

    .EXAMPLE
        $credential = Get-ProgressRecordCredential -ComputerName PR-VM01
    #>
    [CmdletBinding()]
    [OutputType([pscredential])]
    param(
        [Parameter(Mandatory)]
        [string]$ComputerName
    )

    $path = Get-ProgressRecordCredentialPath -ComputerName $ComputerName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return
    }

    $credential = $null
    $reason = 'it holds no credential'
    try {
        $credential = Import-Clixml -LiteralPath $path -ErrorAction Stop
    }
    catch {
        $reason = $_.Exception.Message
    }

    if ($credential -isnot [pscredential]) {
        throw "The credential file of $ComputerName can't be used ($reason). Save it again with Save-ProgressRecordCredential -ComputerName $ComputerName"
    }
    $credential
}
