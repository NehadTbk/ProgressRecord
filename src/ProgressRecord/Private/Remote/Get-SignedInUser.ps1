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

    # The whole list first, so the owners are not read while Windows still sends the list
    $desktops = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)
    $names = foreach ($desktop in $desktops) {
        $id = $desktop.ProcessId
        $owner = Invoke-CimMethod -InputObject $desktop -MethodName GetOwner -ErrorAction SilentlyContinue
        if ($owner.User) { "$($owner.Domain)\$($owner.User)" }
        # It can have ended in the meantime, and then it has no owner
        elseif (Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe' AND ProcessId=$id" -ErrorAction Stop) {
            throw "Windows doesn't say whose desktop process $id is"
        }
    }
    $names | Sort-Object -Unique
}
