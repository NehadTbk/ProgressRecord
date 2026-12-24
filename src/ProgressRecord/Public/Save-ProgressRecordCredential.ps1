function Save-ProgressRecordCredential {
    <#
    .SYNOPSIS
        Saves the username and password the agent uses to connect to another PC.

    .DESCRIPTION
        Asks for the username and password and saves them in
        %LOCALAPPDATA%\ProgressRecord\credentials, one file per PC. An older file of the
        same PC is replaced.

        Windows encrypts the password (DPAPI), so only the user who saved it can read it
        back, and only on this PC. Run this command as the same user as the agent. The
        username in the file is not encrypted.

        The credential is not tried out here: a wrong password shows up when the agent
        connects.

    .PARAMETER ComputerName
        The name of the PC, the same as in the config.

    .PARAMETER Credential
        The credential to save. Without it, the command asks for one.

    .EXAMPLE
        Save-ProgressRecordCredential -ComputerName PR-VM01

    .EXAMPLE
        Save-ProgressRecordCredential -ComputerName PR-VM01 -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory, Position = 0)]
        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9-]{0,14}$')]
        [string]$ComputerName,

        [ValidateNotNull()]
        [pscredential]$Credential
    )

    $path = Get-ProgressRecordCredentialPath -ComputerName $ComputerName
    # Before the question, so -WhatIf doesn't ask for a password it won't use
    if (-not $PSCmdlet.ShouldProcess($path, "Save the credential for $ComputerName")) {
        return
    }

    # Its own variable: an empty answer in $Credential would break the check of the parameter
    $toSave = $Credential
    if (-not $toSave) {
        $toSave = Get-Credential -Message "Username and password for $ComputerName"
        if (-not $toSave) {
            throw "No credential given for $ComputerName, nothing was saved"
        }
    }

    $folder = Split-Path -Path $path -Parent
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        $null = New-Item -Path $folder -ItemType Directory -Force -Confirm:$false -ErrorAction Stop
    }
    # First to a file next to it: when writing fails halfway, the older credential still works
    $newPath = "$path.new"
    try {
        $toSave | Export-Clixml -LiteralPath $newPath -Force -Confirm:$false -ErrorAction Stop
        # Not Move-Item: that one first deletes the older file, so it could still be lost
        [System.IO.File]::Move($newPath, $path, $true)
    }
    finally {
        Remove-Item -LiteralPath $newPath -Force -Confirm:$false -ErrorAction SilentlyContinue
    }
    Write-ProgressRecordLog -Source 'Credentials' -Message "Credential saved for $ComputerName"
}
