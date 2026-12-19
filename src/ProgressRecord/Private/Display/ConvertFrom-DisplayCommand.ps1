function ConvertFrom-DisplayCommand {
    <#
    .SYNOPSIS
        Turns a command from a display into an adapter action.

    .DESCRIPTION
        A display sends PAUSE, RESUME or CANCEL when a button is pressed. Spaces around it
        and the case don't matter. Returns Pause, Resume or Cancel, the action names of the
        adapter contract.

        Anything else (a broken serial line, a typo) returns nothing and is logged as a
        warning, so a bad command never reaches an adapter.

    .PARAMETER Command
        The text the display sent.

    .EXAMPLE
        ConvertFrom-DisplayCommand -Command 'PAUSE'
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [AllowNull()]
        [string]$Command
    )

    switch ($Command.Trim().ToUpperInvariant()) {
        'PAUSE' { return 'Pause' }
        'RESUME' { return 'Resume' }
        'CANCEL' { return 'Cancel' }
    }

    Write-ProgressRecordLog -Level Warning -Source 'Display' -Message "Unknown command ignored: '$Command'"
}
