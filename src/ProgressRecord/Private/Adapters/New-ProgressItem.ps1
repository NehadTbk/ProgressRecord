function New-ProgressItem {
    <#
    .SYNOPSIS
        Builds one progress item, the shape every adapter returns for each download.

    .DESCRIPTION
        Every adapter returns its downloads as progress items, so the agent loop and
        the displays can treat all sources the same way.

        Id, Source, Status, BytesDone, Speed and IsDone are required, because every source
        can give them while a download runs. Id and Source tell the agent which download a
        pause, resume or cancel is for. Name, BytesTotal, Percent, TimeLeft, Owner and
        Drive are optional, because some sources (like a browser) only give the minimum.

        When BytesTotal is known and Percent is not given, Percent is worked out from
        BytesDone and BytesTotal.

    .PARAMETER Id
        Identifies the download within its source, for example the BITS JobId.

    .PARAMETER Source
        Name of the adapter the download comes from, for example 'Bits'.

    .PARAMETER Status
        Downloading, Waiting, Paused, Done or Failed.

    .PARAMETER BytesDone
        Bytes downloaded so far.

    .PARAMETER Speed
        Current speed in bytes per second.

    .PARAMETER IsDone
        True when the download is finished.

    .PARAMETER Name
        Name of the download, for example the game or the file name.

    .PARAMETER BytesTotal
        Total size in bytes, when the source knows it.

    .PARAMETER Percent
        Progress from 0 to 100.

    .PARAMETER TimeLeft
        Time left until the download is finished.

    .PARAMETER Owner
        The user the download belongs to, for example 'PC\user'.

    .PARAMETER Drive
        The drive it is saved on, for example 'C:'. Can be more than one.

    .EXAMPLE
        New-ProgressItem -Id 'a1b2' -Source 'Bits' -Status Downloading -BytesDone 1MB -Speed 250KB -IsDone $false -BytesTotal 4MB
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
        Justification = 'Only builds an object in memory, changes nothing on the system')]
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Id,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Source,

        [Parameter(Mandatory)]
        [ValidateSet('Downloading', 'Waiting', 'Paused', 'Done', 'Failed')]
        [string]$Status,

        [Parameter(Mandatory)]
        [ValidateRange(0, [long]::MaxValue)]
        [long]$BytesDone,

        [Parameter(Mandatory)]
        [ValidateRange(0, [double]::MaxValue)]
        [double]$Speed,

        [Parameter(Mandatory)]
        [bool]$IsDone,

        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [ValidateRange(0, [long]::MaxValue)]
        [Nullable[long]]$BytesTotal,

        [ValidateRange(0, 100)]
        [Nullable[double]]$Percent,

        [Nullable[timespan]]$TimeLeft,

        [string]$Owner,

        [string[]]$Drive
    )

    if ($null -eq $Percent -and $BytesTotal -gt 0) {
        $Percent = [math]::Min(100.0, [math]::Round($BytesDone / $BytesTotal * 100, 1))
    }

    [pscustomobject]@{
        PSTypeName = 'ProgressRecord.ProgressItem'
        Id         = $Id
        Source     = $Source
        Status     = $Status
        BytesDone  = $BytesDone
        Speed      = $Speed
        IsDone     = $IsDone
        Name       = $Name
        BytesTotal = $BytesTotal
        Percent    = $Percent
        TimeLeft   = $TimeLeft
        Owner      = $Owner
        Drive      = $Drive
    }
}
