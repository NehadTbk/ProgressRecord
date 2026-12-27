function Get-BackgroundAnswer {
    <#
    .SYNOPSIS
        Runs a slow read in the background on this PC and returns the last answer that is ready.

    .DESCRIPTION
        Never waits for the read. Every call picks up the answer when there is one and starts
        the read again, so the answer comes one call later. The read keeps running between
        two calls because the PSSession stays open, and it ends when the session closes.

        Returns one object with:

        - Ready  true when there is a new answer
        - Data   that answer
        - Error  why the last read failed, empty when it went well. It stays until a read
                 works again

        Runs on the other PCs inside Invoke-Command. That is also why it is written for
        Windows PowerShell 5.1.

    .PARAMETER Name
        The name of the read, each name has its own background work.

    .PARAMETER Code
        What to run, as text. It must return one object.

    .EXAMPLE
        Get-BackgroundAnswer -Name 'WindowsUpdate' -Code 'Get-Date'
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '',
        Justification = 'The only place that is kept between two calls in the same PSSession')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Code
    )

    if (-not $global:ProgressRecordBackground) { $global:ProgressRecordBackground = @{} }
    $work = $global:ProgressRecordBackground[$Name]
    if (-not $work) {
        # One runspace that stays open: the module of the read then only loads the first time.
        # Without the FileSystem provider, because opening it would check every drive and one
        # that doesn't answer takes seconds
        $initial = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
        [void]$initial.Providers.Remove('FileSystem', $null)
        $work = @{ Runspace = [runspacefactory]::CreateRunspace($initial); Shell = $null; Handle = $null; Error = '' }
        $work.Runspace.Open()
        $global:ProgressRecordBackground[$Name] = $work
    }

    $answer = [pscustomobject]@{ Ready = $false; Data = $null; Error = '' }
    if ($work.Shell -and $work.Handle.IsCompleted) {
        try {
            $answer.Data = $work.Shell.EndInvoke($work.Handle) | Select-Object -Last 1
            $answer.Ready = $true
            $work.Error = ''
        }
        catch {
            # Only the real error, without "Exception calling EndInvoke" around it
            $real = $_.Exception
            if ($real.InnerException) { $real = $real.InnerException }
            $work.Error = $real.Message
        }
        finally {
            $work.Shell.Dispose()
            $work.Shell = $null
        }
    }
    if (-not $work.Shell) {
        $work.Shell = [powershell]::Create()
        $work.Shell.Runspace = $work.Runspace
        # Without Stop an error would only be printed, and nobody sees that
        [void]$work.Shell.AddScript("`$ErrorActionPreference = 'Stop'; $Code")
        $work.Handle = $work.Shell.BeginInvoke()
    }
    $answer.Error = $work.Error
    $answer
}
