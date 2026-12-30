function Get-SignedInUser {
    <#
    .SYNOPSIS
        Returns the names of the users that are signed in on this PC.

    .DESCRIPTION
        Every signed-in user has a desktop, so an explorer.exe. That also goes for someone who
        locked the screen. The text of quser depends on the language of Windows, this doesn't.

        This function runs on the other PCs inside Invoke-Command. That is why it is written
        for Windows PowerShell 5.1.

    .EXAMPLE
        Get-SignedInUser
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | ForEach-Object {
        # It can have ended in the meantime, and then it has no owner
        $owner = Invoke-CimMethod -InputObject $_ -MethodName GetOwner -ErrorAction SilentlyContinue
        if ($owner.User) { $owner.User }
    } | Sort-Object -Unique
}
