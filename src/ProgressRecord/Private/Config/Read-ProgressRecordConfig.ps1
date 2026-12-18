function Read-ProgressRecordConfig {
    <#
    .SYNOPSIS
        Reads the config, and falls back to the last valid config when it is broken.

    .DESCRIPTION
        Reads the config file and checks it with Test-ProgressRecordConfig.

        - Valid: returns it, remembers it, and saves a copy next to it as
          <name>.last-valid.json, so the last valid config also survives a restart.
        - Missing or invalid: writes a warning and returns the last valid config,
          from memory or else from the saved copy.
        - Invalid and there has never been a valid config: throws, so the agent does
          not start with a broken config.

    .PARAMETER Path
        Path to the config file, for example .\config\settings.json.

    .PARAMETER SchemaPath
        Path to the schema. Defaults to the schema that comes with the module.

    .EXAMPLE
        $config = Read-ProgressRecordConfig -Path .\config\settings.json
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string]$SchemaPath = (Join-Path $PSScriptRoot '..\..\Config\settings.schema.json')
    )

    $lastValidPath = [System.IO.Path]::ChangeExtension($Path, '.last-valid.json')

    $json = $null
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            $json = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
            if ($null -eq $json) { $json = '' }
        }
        catch {
            Write-Warning "Config: could not read ${Path}: $($_.Exception.Message)"
        }
    }
    else {
        Write-Warning "Config: $Path was not found"
    }

    if ($null -ne $json) {
        if (Test-ProgressRecordConfig -Json $json -SchemaPath $SchemaPath) {
            $config = $json | ConvertFrom-Json
            $script:LastValidConfig = $config
            Save-LastValidConfig -Json $json -Path $lastValidPath
            return $config
        }
        Write-Warning "Config: $Path is not valid, see the warnings above"
    }

    if ($script:LastValidConfig) {
        Write-Warning 'Config: keeping the last valid config'
        return $script:LastValidConfig
    }

    if (Test-Path -LiteralPath $lastValidPath -PathType Leaf) {
        $json = Get-Content -LiteralPath $lastValidPath -Raw -ErrorAction SilentlyContinue
        if ($json -and (Test-ProgressRecordConfig -Json $json -SchemaPath $SchemaPath)) {
            Write-Warning "Config: using the last valid copy $lastValidPath"
            $script:LastValidConfig = $json | ConvertFrom-Json
            return $script:LastValidConfig
        }
    }

    throw "Config: no valid config found. Fix $Path, see settings.example.json for a working example."
}
