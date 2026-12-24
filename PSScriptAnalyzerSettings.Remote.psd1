# Extra check for the code that runs on the other PCs (src\ProgressRecord\Private\Remote).
# Remoting lands in Windows PowerShell 5.1 there, so newer syntax or cmdlets would fail.
@{
    Severity     = @('Error', 'Warning')
    IncludeRules = @('PSUseCompatibleSyntax', 'PSUseCompatibleCmdlets')
    Rules        = @{
        PSUseCompatibleSyntax  = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
        PSUseCompatibleCmdlets = @{
            compatibility = @('desktop-5.1.14393.206-windows')
        }
    }
}
