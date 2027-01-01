function Get-MicrophoneProcessId {
    <#
    .SYNOPSIS
        Returns the process ids of the programs that use a microphone now.

    .DESCRIPTION
        The work is done by the C# code in Microphone.cs, PowerShell can't talk to Core Audio
        itself. The first call compiles it, that takes about 50 ms. After that a call takes a
        few ms.

        When only some of the microphones can be read, it returns what it found and writes an
        error.

    .EXAMPLE
        Get-MicrophoneProcessId
    #>
    [CmdletBinding()]
    [OutputType([uint32])]
    param()

    if (-not ('ProgressRecord.Microphone' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'Microphone.cs')
    }
    [ProgressRecord.Microphone]::GetActiveProcessIds()
    if ([ProgressRecord.Microphone]::Problem) { Write-Error "A microphone can't be read: $([ProgressRecord.Microphone]::Problem)" }
}
