function Get-RunningGame {
    <#
    .SYNOPSIS
        Returns the name of the game that runs now, or nothing.

    .DESCRIPTION
        - Steam writes the app ID of the running game in the registry, 0 means no game.
          This only counts while Steam itself runs: after a crash the last game stays there.
        - Other games are found by the name of their process.

    .PARAMETER Processes
        The running processes (Get-Process).

    .PARAMETER GameProcesses
        Process names of games while playing, not their launchers.

    .PARAMETER IgnoreSteamAppIds
        Steam app IDs that are not games, like Wallpaper Engine.

    .EXAMPLE
        Get-RunningGame -Processes (Get-Process) -GameProcesses 't6zm' -IgnoreSteamAppIds 431960
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Processes,

        [AllowNull()]
        [AllowEmptyCollection()]
        [string[]]$GameProcesses = @(),

        [AllowNull()]
        [AllowEmptyCollection()]
        [long[]]$IgnoreSteamAppIds = @()
    )

    $names = @($Processes | ForEach-Object { $_.ProcessName })

    if ('steam' -in $names) {
        $steamKey = 'HKCU:\Software\Valve\Steam'
        $appId = (Get-ItemProperty -Path $steamKey -ErrorAction SilentlyContinue).RunningAppID
        if ($appId -and $appId -notin $IgnoreSteamAppIds) {
            $name = (Get-ItemProperty -Path "$steamKey\Apps\$appId" -ErrorAction SilentlyContinue).Name
            if ($name) { return $name }
            return "Steam game $appId"
        }
    }

    @($GameProcesses) -replace '\.exe$' | Where-Object { $_ -and $_ -in $names } | Select-Object -First 1
}
