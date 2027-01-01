function Get-BitsJobInfo {
    <#
    .SYNOPSIS
        Reads the BITS jobs on this PC and returns them as plain values.

    .DESCRIPTION
        Only returns plain values (text and numbers), never the BITS job objects. What
        comes back over remoting is a copy of a job without a link to BITS, so the object
        would be of no use. This same function runs on the other PCs inside
        Invoke-Command. That is also why it is written for Windows PowerShell 5.1.

        BITS uses the largest UInt64 (18446744073709551615) as the total while the size
        is not known yet. That is returned as BytesTotal $null.

    .PARAMETER AllUsers
        Reads the jobs of every user. Needs admin rights.

    .EXAMPLE
        Get-BitsJobInfo -AllUsers
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [switch]$AllUsers
    )

    $jobs = if ($AllUsers) { Get-BitsTransfer -AllUsers } else { Get-BitsTransfer }

    foreach ($job in $jobs) {
        $total = $null
        if ($null -ne $job.BytesTotal -and [decimal]$job.BytesTotal -lt [decimal][uint64]::MaxValue) {
            $total = [long]$job.BytesTotal
        }

        $fileName = $null
        $firstFile = @($job.FileList) | Select-Object -First 1
        if ($firstFile -and $firstFile.LocalName) {
            $fileName = Split-Path -Path $firstFile.LocalName -Leaf
        }
        # The files of one job can go to different drives. A folder on the network has no drive
        $drives = @($job.FileList | ForEach-Object { if ($_.LocalName -match '^[A-Za-z]:') { $Matches[0].ToUpperInvariant() } } | Sort-Object -Unique)

        [pscustomobject]@{
            JobId            = [string]$job.JobId
            DisplayName      = [string]$job.DisplayName
            FileName         = $fileName
            State            = [string]$job.JobState
            BytesTransferred = [long]$job.BytesTransferred
            BytesTotal       = $total
            Owner            = [string]$job.OwnerAccount
            Drive            = $drives
        }
    }
}
