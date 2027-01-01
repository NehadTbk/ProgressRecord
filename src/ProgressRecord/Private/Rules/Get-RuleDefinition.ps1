function Get-RuleDefinition {
    <#
    .SYNOPSIS
        The list of rules the agent knows.

    .DESCRIPTION
        A new rule gets one entry here. Each entry is a hashtable with:

        - Name  the name of the rule, the same as its settings in the config
        - New   makes the rule for one PC, see Test-RuleContract. It gets the settings of
                that rule for the group of the PC, the PC itself (one of
                Get-ProgressRecordComputer) and its target: a hashtable with its Adapters,
                for another PC one of the Targets of New-ComputerPoller. Every PC gets its own
                rule, so a rule can keep its own memory. The last argument is the memory of
                the paused downloads (Update-PauseMemory), shared by the rules of that PC. A
                rule that doesn't work on that PC logs that and returns nothing

    .EXAMPLE
        Get-RuleDefinition | ForEach-Object { $_.Name }
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    @{
        Name = 'KeepAwake'
        New  = {
            param($Settings, $Computer, $Target)
            $null = $Settings
            if ($Computer.IsCentral) { New-KeepAwakeRule }
            else { New-KeepAwakeRule -ActionQueue $Target.ActionQueue -ComputerName $Computer.Name }
        }
    }
    @{
        Name = 'LowDiskSpace'
        New  = {
            param($Settings, $Computer, $Target, $Pauses)
            $name = if (-not $Computer.IsCentral) { $Computer.Name }
            New-LowDiskSpaceRule -MinFreeGB $Settings.MinFreeGB -Adapters $Target.Adapters -Pauses $Pauses -ComputerName $name
        }
    }
    @{
        Name = 'ShutdownWhenDone'
        New  = {
            param($Settings, $Computer, $Target)
            if ($Computer.IsCentral) { New-ShutdownWhenDoneRule -Settings $Settings -Adapters $Target.Adapters }
            else { New-ShutdownWhenDoneRule -Settings $Settings -Adapters $Target.Adapters -Target $Target -ComputerName $Computer.Name }
        }
    }
    @{
        Name = 'PauseOnGameOrCall'
        New  = {
            param($Settings, $Computer, $Target, $Pauses)
            $null = $Settings
            if ($Computer.IsCentral) { New-PauseOnGameOrCallRule -Adapters $Target.Adapters -Pauses $Pauses }
            else { Write-ProgressRecordLog -Level Warning -Source "Rule PauseOnGameOrCall on $($Computer.Name)" -Message 'Ignored, this rule only works on the central PC' }
        }
    }
}
