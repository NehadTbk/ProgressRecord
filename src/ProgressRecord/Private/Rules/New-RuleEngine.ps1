function New-RuleEngine {
    <#
    .SYNOPSIS
        Makes the rules of every PC, with the settings of its group.

    .DESCRIPTION
        Only the rules that are enabled in the group of a PC are made. A rule that fails or
        that breaks the contract is logged and skipped, the others still run.

        Returns a hashtable for Invoke-RuleRound and Stop-RuleEngine. LastRound is the time of
        the last round, Groups what Update-GroupNotice remembers per group, and Computers
        holds one hashtable per PC:

        - Name       the name of the PC
        - Group      the name of its group
        - IsCentral  true for the PC the agent runs on
        - State      the last state the rules looked at, $null before the first one
        - Ready      whether the PC and all its download sources could be read in the last round
        - Done       whether its downloads are done, for Update-GroupNotice (Update-DoneMemory).
                     The rule ShutdownWhenDone has its own, that starts again after Keep on
        - WithButtons  the names of its adapters that can pause and resume
        - Rules      one hashtable per rule:
          - Rule       the rule itself
          - Wanted     what the condition said the last time
          - Active     true when the action ran and the condition is still true
          - Undo       true when there is something to undo with Revert
          - DueAt      when the countdown ends, $null when none is running
          - HeldAt     since when the countdown can't be checked, $null when it can
          - NextTry    not before this time, after an action or a revert that failed
          - RepeatAt   when an action with RepeatSeconds runs again
          - Problem    the last error of the condition, so it is logged once
          - Failed     the last error of the action and of Revert, for the same reason

    .PARAMETER Computers
        The PCs from Get-ProgressRecordComputer.

    .PARAMETER Targets
        What a rule needs to do something on a PC: hashtables with Name, Adapters
        and Collector. For the other PCs these are the Targets of New-ComputerPoller. Without a
        Collector the rules keep their own memory of the paused downloads.

    .EXAMPLE
        $engine = New-RuleEngine -Computers $computers
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds the rules in memory, their actions run through Invoke-RuleAction')]
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Computers,

        [AllowNull()]
        [AllowEmptyCollection()]
        [object[]]$Targets = @()
    )

    $definitions = @(Get-RuleDefinition)
    @{
        LastRound = $null
        Groups    = @{}
        Computers = @(foreach ($computer in $Computers) {
                $target = $Targets | Where-Object { $_.Name -eq $computer.Name } | Select-Object -First 1
                $pauses = if ($target.Collector.Pauses) { $target.Collector.Pauses } else { @{ Paused = @{}; LeftAlone = @{} } }
                $rules = foreach ($definition in $definitions) {
                    $settings = $computer.Rules.($definition.Name)
                    if (-not $settings.Enabled) { continue }

                    $source = "Rule $($definition.Name)"
                    if (-not $computer.IsCentral) { $source += " on $($computer.Name)" }
                    $rule = Invoke-Safely -Source $source -ScriptBlock { & $definition.New $settings $computer $target $pauses }
                    # Nothing came back: that was logged already
                    if ($null -eq $rule) { continue }
                    if (-not (Test-RuleContract -Rule $rule)) {
                        Write-ProgressRecordLog -Level Error -Source $source -Message 'Skipped, it does not follow the rule contract'
                        continue
                    }
                    if (-not $computer.IsCentral) { $rule.Computer = $computer.Name }

                    @{
                        Rule     = $rule
                        Wanted   = $false
                        Active   = $false
                        Undo     = $false
                        DueAt    = $null
                        HeldAt   = $null
                        NextTry  = [datetime]::MinValue
                        RepeatAt = [datetime]::MinValue
                        Problem  = $null
                        Failed   = @{}
                    }
                }
                $rules = @($rules)
                if ($rules) {
                    Write-ProgressRecordLog -Source 'Rules' -Message "Rules on $($computer.Name): $($rules.Rule.Name -join ', ')"
                }
                @{
                    Name        = $computer.Name
                    Group       = [string]$computer.Group
                    IsCentral   = [bool]$computer.IsCentral
                    State       = $null
                    Ready       = $false
                    Done        = @{}
                    WithButtons = @((Get-PausableAdapter -Adapters $target.Adapters).Keys)
                    Rules       = $rules
                }
            })
    }
}
