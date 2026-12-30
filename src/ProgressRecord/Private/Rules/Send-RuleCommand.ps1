function Send-RuleCommand {
    <#
    .SYNOPSIS
        Tells the rules of a PC which button was pressed on the display.

    .DESCRIPTION
        A button for a download goes to its adapter (Invoke-DisplayCommand). Some rules also
        have to know it, for example that a download was cancelled and didn't just finish.

    .PARAMETER Engine
        The rules from New-RuleEngine.

    .PARAMETER ComputerName
        The PC the button was for.

    .PARAMETER Action
        KeepOn or Cancel.

    .PARAMETER Key
        The download, as 'source|id'. Empty for KeepOn.

    .EXAMPLE
        Send-RuleCommand -Engine $engine -ComputerName 'PR-VM01' -Action KeepOn
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '',
        Justification = 'Used in the script block of Invoke-Safely')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Engine,

        [Parameter(Mandatory)]
        [string]$ComputerName,

        [Parameter(Mandatory)]
        [ValidateSet('KeepOn', 'Cancel')]
        [string]$Action,

        [string]$Key = ''
    )

    $computer = $Engine.Computers | Where-Object { $_.Name -eq $ComputerName } | Select-Object -First 1
    foreach ($entry in $computer.Rules) {
        if ($entry.Rule.Command) {
            $null = Invoke-Safely -Source "Rule $($entry.Rule.Name)" -ScriptBlock { & $entry.Rule.Command $Action $Key }
        }
    }
}
