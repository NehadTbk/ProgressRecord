function Receive-PollerJob {
    <#
    .SYNOPSIS
        Gets the answer of a finished background job and cleans it up.

    .DESCRIPTION
        Throws when the job failed. Only call it when Handle.IsCompleted is true,
        otherwise it waits until the job is ready.

        Only an error that stops the job counts as failed. Other errors and warnings of the
        job are not looked at, so a function for the pool must throw (ErrorAction Stop).

    .PARAMETER Job
        The job from Start-PollerJob.

    .EXAMPLE
        if ($job.Handle.IsCompleted) { $sample = Receive-PollerJob -Job $job }
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Job
    )

    try {
        $Job.Shell.EndInvoke($Job.Handle) | Select-Object -Last 1
    }
    catch [System.Management.Automation.MethodInvocationException] {
        # Only the real error, without "Exception calling EndInvoke" around it
        throw $_.Exception.InnerException.Message
    }
    finally {
        $Job.Shell.Dispose()
    }
}
