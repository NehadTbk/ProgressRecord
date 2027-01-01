function ConvertFrom-DisplayCommand {
    <#
    .SYNOPSIS
        Turns a command from a display into an action and the download or PC it is meant for.

    .DESCRIPTION
        A display sends PAUSE, RESUME or CANCEL followed by a space and the id of the
        download it shows (the "id" of the JSON line), for example "PAUSE 1f2e...". Spaces
        around it and the case of the word don't matter.

        The id makes sure a button press only reaches the download that was on the
        screen: when another download has become the focus in the meantime, the agent
        ignores the command instead of acting on the wrong download.

        SHOW followed by the name of a PC asks for the details of that PC, for example
        "SHOW PR-VM01". KEEP with the name of a PC stops the countdown of that PC, so it
        stays on.

        Returns an object with Action (Pause, Resume or Cancel, the action names of the
        adapter contract, Show or KeepOn) and Id (the download, or the name of the PC). Anything
        else (a broken serial line, a typo, a command without an id) returns nothing and
        is logged as a warning, so a bad command never reaches an adapter.

    .PARAMETER Command
        The text the display sent.

    .EXAMPLE
        ConvertFrom-DisplayCommand -Command 'PAUSE 1f2e3d4c-0000-0000-0000-000000000000'
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Command
    )

    $word, $id = $Command.Trim() -split '\s+', 2
    $action = switch ($word.ToUpperInvariant()) {
        'PAUSE' { 'Pause' }
        'RESUME' { 'Resume' }
        'CANCEL' { 'Cancel' }
        'SHOW' { 'Show' }
        'KEEP' { 'KeepOn' }
    }

    if (-not $action) {
        Write-ProgressRecordLog -Level Warning -Source 'Display' -Message "Unknown command ignored: '$Command'"
        return
    }
    if ([string]::IsNullOrWhiteSpace($id)) {
        Write-ProgressRecordLog -Level Warning -Source 'Display' -Message "Command without a download id or PC name ignored: '$Command'"
        return
    }

    [pscustomobject]@{ Action = $action; Id = $id.Trim() }
}
