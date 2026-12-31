function Get-SignedInUser {
    <#
    .SYNOPSIS
        Returns the names of the users that are signed in on this PC.

    .DESCRIPTION
        Every signed-in user has a desktop, so an explorer.exe. That also goes for someone who
        locked the screen. The text of quser depends on the language of Windows, this doesn't.

        The names look like 'PC\user', because an account of the domain can have the same name as
        one of the PC. It is an error when the user of a desktop can't be read, otherwise it looks
        as if nobody is there.

        This function runs on the other PCs inside Invoke-Command. That is why it is written
        for Windows PowerShell 5.1.

    .EXAMPLE
        Get-SignedInUser
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | ForEach-Object {
        $id = $_.ProcessId
        $owner = Invoke-CimMethod -InputObject $_ -MethodName GetOwner -ErrorAction SilentlyContinue
        if ($owner.User) { "$($owner.Domain)\$($owner.User)" }
        # It can have ended in the meantime, and then it has no owner
        elseif (Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe' AND ProcessId=$id" -ErrorAction Stop) {
            throw "Windows doesn't say whose desktop process $id is"
        }
    } | Sort-Object -Unique
}
