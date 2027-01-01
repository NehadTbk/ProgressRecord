function Get-MicrophoneProgram {
    <#
    .SYNOPSIS
        Returns the names of the programs that use a microphone now.

    .DESCRIPTION
        Asks Windows Core Audio for the active recordings, on every microphone. Discord shows
        up here during a call, also while it is muted. The registry, where Windows keeps its
        own microphone icon, doesn't show Discord.

        Windows itself doesn't count. With "Listen to this device" on, the Windows Audio service
        records all the time.

        When a microphone can't be read and no program is found on the others, that is an error:
        the call can be on that one.

        Only names are returned, no sound is read.

    .PARAMETER Processes
        The running processes (Get-Process), to turn the ids into names.

    .PARAMETER IgnoreProcesses
        Process names of programs that use the microphone without a call.

    .EXAMPLE
        Get-MicrophoneProgram -Processes (Get-Process)
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Processes,

        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$IgnoreProcesses = @()
    )

    # svchost runs the services of Windows, also Windows Audio
    $ignore = @(@($IgnoreProcesses) -replace '\.exe$') + 'svchost'
    # 0 can mean that Windows can't name one program, and Get-Process calls id 0 'Idle'
    $ids = @(Get-MicrophoneProcessId -ErrorAction SilentlyContinue -ErrorVariable problems | Where-Object { $_ -ne 0 })
    $names = @($Processes | Where-Object { $_.Id -in $ids -and $_.ProcessName -notin $ignore } |
            ForEach-Object { $_.ProcessName } | Sort-Object -Unique)
    if (-not $names -and $problems) { throw $problems[0] }
    $names
}
