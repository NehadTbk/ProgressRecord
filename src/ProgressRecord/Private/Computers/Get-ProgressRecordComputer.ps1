function Get-ProgressRecordComputer {
    <#
    .SYNOPSIS
        Builds the list of PCs the agent follows from the config.

    .DESCRIPTION
        The config holds the PCs (Computers) and the groups with their rules (Groups)
        apart from each other. This function brings them together: one hashtable per PC,
        the central PC first and the other PCs in the order of the config. Each one has:

        - Name             the computer name, as used for remoting
        - Group            the name of its group
        - Rules            the rules of that group. PCs in the same group share this one
                           object, so only read it: a change would count for all of them
        - IsCentral        true for the PC the agent runs on
        - IntervalSeconds  seconds between two reads: Agent.LocalIntervalSeconds for the
                           central PC, Agent.RemoteIntervalSeconds for the others

        The config must be checked already (Read-ProgressRecordConfig does that), so every
        group exists and exactly one PC is the central one.

    .PARAMETER Config
        The config from Read-ProgressRecordConfig.

    .EXAMPLE
        $config = Read-ProgressRecordConfig -Path .\config\settings.json
        $computers = @(Get-ProgressRecordComputer -Config $config)
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNull()]
        [object]$Config
    )

    $computers = foreach ($computer in $Config.Computers) {
        # IsCentral is optional in the config, a PC without it is not the central one
        $isCentral = [bool]$computer.IsCentral
        $group = $Config.Groups | Where-Object { $_.Name -eq $computer.Group } | Select-Object -First 1

        @{
            Name            = $computer.Name
            Group           = $computer.Group
            Rules           = $group.Rules
            IsCentral       = $isCentral
            IntervalSeconds = if ($isCentral) { $Config.Agent.LocalIntervalSeconds } else { $Config.Agent.RemoteIntervalSeconds }
        }
    }

    # Two filters instead of a sort, so the other PCs keep the order of the config
    @($computers | Where-Object { $_.IsCentral }) + @($computers | Where-Object { -not $_.IsCentral })
}
