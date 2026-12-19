<#
.SYNOPSIS
    Starts a real test download that ProgressRecord can follow, or removes it again.

.DESCRIPTION
    Not part of the module. Used for the hand checks and the demo: it starts a BITS
    download of a public 1 GB test file, with the display name PR-test, into a temp
    folder. ProgressRecord then shows it and its buttons can pause, resume and cancel it.

    Run it again with -Remove to cancel the download and delete the file. Only the
    downloads named PR-test are touched, never other BITS jobs.

    When a PR-test download is already there, no second one is started.

.PARAMETER Source
    The file to download. The default is the OVH test file, the one that worked from
    Central-PC.

.PARAMETER Folder
    Where to save the file. The default is the temp folder.

.PARAMETER Remove
    Cancels the PR-test downloads and deletes the file instead of starting one.

.EXAMPLE
    .\tools\Start-TestDownload.ps1

.EXAMPLE
    .\tools\Start-TestDownload.ps1 -Remove
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateNotNullOrEmpty()]
    [string]$Source = 'https://proof.ovh.net/files/1Gb.dat',

    [ValidateNotNullOrEmpty()]
    [string]$Folder = $env:TEMP,

    [switch]$Remove
)

$displayName = 'PR-test'
$destination = Join-Path $Folder 'PR-test-1GB.dat'
$jobs = @(Get-BitsTransfer | Where-Object { $_.DisplayName -eq $displayName })

if ($Remove) {
    foreach ($job in $jobs) {
        if ($PSCmdlet.ShouldProcess("BITS job $displayName ($($job.JobId))", 'Cancel')) {
            Remove-BitsTransfer -BitsJob $job
        }
    }
    if ((Test-Path -LiteralPath $destination) -and $PSCmdlet.ShouldProcess($destination, 'Delete')) {
        Remove-Item -LiteralPath $destination
    }
    Write-Output "Removed $($jobs.Count) $displayName download(s)"
    return
}

if ($jobs) {
    Write-Output "A $displayName download is already there ($($jobs[0].JobState)), no new one started. Run it with -Remove first to start over"
    return
}

if ($PSCmdlet.ShouldProcess($destination, "Download $Source")) {
    if (Test-Path -LiteralPath $destination) {
        Remove-Item -LiteralPath $destination
    }
    $null = Start-BitsTransfer -Source $Source -Destination $destination -DisplayName $displayName -Asynchronous
    Write-Output "Started $displayName, saving to $destination. Remove it with: .\tools\Start-TestDownload.ps1 -Remove"
}
