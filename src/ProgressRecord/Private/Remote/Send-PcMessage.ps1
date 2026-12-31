function Send-PcMessage {
    <#
    .SYNOPSIS
        Shows a message on the screen of everyone who is signed in on this PC.

    .DESCRIPTION
        Uses WTSSendMessage. A normal window from a remote session would open on a screen that
        nobody can see. The message closes by itself, and nothing waits for an answer. It is an
        error when nobody is signed in, because then nobody saw it.

        This function runs on the other PCs inside Invoke-Command. That is why it is written
        for Windows PowerShell 5.1.

    .PARAMETER Text
        The message.

    .PARAMETER Seconds
        After this time the message closes by itself.

    .EXAMPLE
        Send-PcMessage -Text 'This PC shuts down in 60 seconds'
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [string]$Text,

        [ValidateRange(1, 3600)]
        [int]$Seconds = 60
    )

    if (-not ('ProgressRecord.Message' -as [type])) {
        Add-Type -Namespace ProgressRecord -Name Message -MemberDefinition @"
[DllImport("wtsapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool WTSSendMessage(IntPtr server, int session, string title, int titleBytes, string text, int textBytes, int style, int timeout, out int answer, bool wait);
"@
    }
    $title = 'ProgressRecord'
    # A warning icon, on top of the other windows
    $style = 0x40030
    $sessions = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | ForEach-Object { $_.SessionId } | Sort-Object -Unique)
    if ($sessions.Count -eq 0) { throw 'Nobody is signed in to show the message to' }
    foreach ($session in $sessions) {
        $answer = 0
        # The lengths are in bytes
        if (-not [ProgressRecord.Message]::WTSSendMessage([IntPtr]::Zero, $session, $title, 2 * $title.Length, $Text, 2 * $Text.Length, $style, $Seconds, [ref]$answer, $false)) {
            throw (New-Object ComponentModel.Win32Exception ([Runtime.InteropServices.Marshal]::GetLastWin32Error()))
        }
    }
}
