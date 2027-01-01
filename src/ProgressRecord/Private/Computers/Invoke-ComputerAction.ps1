function Invoke-ComputerAction {
    <#
    .SYNOPSIS
        Pauses, resumes or cancels one BITS download on another PC, keeps that PC awake,
        turns it off or shows a message there.

    .DESCRIPTION
        Runs in the background (see New-PollerPool). Returns a hashtable with:

        - Done    whether the action ran without an error
        - Error   the text of the error, empty when it went well
        - Broken  true when the connection is gone, so the PC must be connected again

        Tries it once. When the connection breaks halfway, nobody knows whether the action
        still happened, and the next read shows that anyway.

    .PARAMETER PSSession
        The open PSSession to that PC. It may not be busy with something else, because
        it runs one command at a time.

    .PARAMETER Id
        The JobId of the download. Only for Pause, Resume and Cancel.

    .PARAMETER Action
        Pause, Resume or Cancel. KeepAwake keeps the PC awake for a while and LetSleep stops
        that (Invoke-KeepAwakeTask). Shutdown, ForceShutdown and Sleep turn it off
        (Invoke-PcShutdown). Message shows a text to who is signed in (Send-PcMessage).

    .PARAMETER Message
        The text, only for Message.

    .PARAMETER Seconds
        How long the message stays on the screen, only for Message.

    .PARAMETER Users
        Who got the message, only for ForceShutdown and Sleep. When someone else is signed in by
        now, ForceShutdown becomes a normal shutdown, and Windows refuses that. Windows never
        refuses Sleep, so that one fails here.

    .EXAMPLE
        $answer = Invoke-ComputerAction -PSSession $sessions.PSSession -Id $jobId -Action Pause
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [object]$PSSession,

        [string]$Id = '',

        [Parameter(Mandatory)]
        [ValidateSet('Pause', 'Resume', 'Cancel', 'KeepAwake', 'LetSleep', 'Shutdown', 'ForceShutdown', 'Sleep', 'Message')]
        [string]$Action,

        [string]$Message = '',

        [int]$Seconds = 60,

        [string[]]$Users = @()
    )

    $answer = @{ Done = $false; Error = ''; Broken = $false }
    try {
        # The text of the function goes along, the other PC doesn't have the module.
        # Remoting runs as administrator there, so it can also act on the jobs of other users.
        if ($Action -in 'KeepAwake', 'LetSleep') {
            $code = [scriptblock]::Create("param(`$Action) `$ErrorActionPreference = 'Stop'; & { ${function:Invoke-KeepAwakeTask} } -Action `$Action")
            $arguments = @(if ($Action -eq 'KeepAwake') { 'Start' } else { 'Stop' })
        }
        elseif ($Action -eq 'Message') {
            $code = [scriptblock]::Create("param(`$Text, `$Seconds) `$ErrorActionPreference = 'Stop'; & { ${function:Send-PcMessage} } -Text `$Text -Seconds `$Seconds")
            $arguments = $Message, $Seconds
        }
        elseif ($Action -eq 'ForceShutdown') {
            $code = [scriptblock]::Create("param(`$Users) `$ErrorActionPreference = 'Stop'; `$new = & { ${function:Get-SignedInUser} } | Where-Object { `$_ -notin `$Users }; & { ${function:Invoke-PcShutdown} } -Action `$(if (`$new) { 'Shutdown' } else { 'ForceShutdown' })")
            # The comma keeps it one argument
            $arguments = , $Users
        }
        elseif ($Action -eq 'Sleep') {
            $code = [scriptblock]::Create("param(`$Users) `$ErrorActionPreference = 'Stop'; `$new = @(& { ${function:Get-SignedInUser} } | Where-Object { `$_ -notin `$Users }); if (`$new) { throw `"`$(`$new -join ' and ') is signed in now`" }; & { ${function:Invoke-PcShutdown} } -Action Sleep")
            $arguments = , $Users
        }
        elseif ($Action -eq 'Shutdown') {
            $code = [scriptblock]::Create("`$ErrorActionPreference = 'Stop'; & { ${function:Invoke-PcShutdown} } -Action Shutdown")
            $arguments = @()
        }
        else {
            $code = [scriptblock]::Create("param(`$Id, `$Action) `$ErrorActionPreference = 'Stop'; & { ${function:Invoke-BitsJobAction} } -Id `$Id -Action `$Action -AllUsers")
            $arguments = $Id, $Action
        }
        $null = Invoke-Command -Session $PSSession -ScriptBlock $code -ArgumentList $arguments -ErrorAction Stop
        $answer.Done = $true
    }
    catch {
        $answer.Error = $_.Exception.Message
        $answer.Broken = $PSSession.State -ne 'Opened'
    }
    $answer
}
