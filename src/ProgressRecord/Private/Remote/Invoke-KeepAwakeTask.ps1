function Invoke-KeepAwakeTask {
    <#
    .SYNOPSIS
        Keeps this PC awake for a while with a scheduled task, or stops that.

    .DESCRIPTION
        Windows only stays awake while the program that asked for it runs, and over remoting
        that program ends with the connection. So a scheduled task does it, as SYSTEM.

        - Start  runs the task, and makes it first when it isn't there. It ends by itself
                 after the given number of minutes, also when nobody stops it. Starting it
                 again before that adds a second run next to the first one, so there is no
                 moment without a request
        - Stop   ends every run and removes the task

        The code is inside the task itself. A script file on this PC could be replaced by
        someone else, and would then run as SYSTEM.

        This function runs on the other PCs inside Invoke-Command. That is why it is written
        for Windows PowerShell 5.1.

    .PARAMETER Action
        Start or Stop.

    .PARAMETER Minutes
        How long one run keeps the PC awake.

    .EXAMPLE
        Invoke-KeepAwakeTask -Action Start
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Start', 'Stop')]
        [string]$Action,

        [ValidateRange(1, 60)]
        [int]$Minutes = 15
    )

    $name = 'ProgressRecord KeepAwake'
    $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue

    if ($Action -eq 'Stop') {
        if ($task) {
            Stop-ScheduledTask -TaskName $name -ErrorAction Stop
            Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop
        }
        return
    }

    # The code goes between double quotes in the task, so it can't have any itself: 34 is ".
    # 2147483649 asks Windows to stay awake until 2147483648 ends that. The screen can turn off
    $code = "`$q = [string][char]34; " +
        "`$p = Add-Type -Namespace PR -Name Power -PassThru -MemberDefinition ('[DllImport(' + `$q + 'kernel32.dll' + `$q + ')] public static extern uint SetThreadExecutionState(uint esFlags);'); " +
        "[void]`$p::SetThreadExecutionState(2147483649); Start-Sleep -Seconds $($Minutes * 60); [void]`$p::SetThreadExecutionState(2147483648)"
    $arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -Command `"$code`""

    # Another version of the agent can have left another task behind
    if (-not $task -or @($task.Actions)[0].Arguments -ne $arguments) {
        $new = @{
            TaskName  = $name
            Action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
            Principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount
            # A laptop on its battery must stay awake too
            Settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances Parallel -ExecutionTimeLimit (New-TimeSpan -Hours 2)
        }
        $null = Register-ScheduledTask @new -Force -ErrorAction Stop
    }
    Start-ScheduledTask -TaskName $name -ErrorAction Stop
}
