function Test-ProgressRecordConfig {
    <#
    .SYNOPSIS
        Checks that a config is valid before the agent uses it.

    .DESCRIPTION
        Checks the config in three steps:

        1. The text is valid JSON.
        2. It matches settings.schema.json: required fields, types, allowed values and
           ranges. Unknown keys are refused, so a typo is caught instead of ignored.
        3. Checks a schema cannot do: every computer's group exists, group and computer
           names are unique, and exactly one computer is the central PC.

        Returns $true when the config is valid and $false when it is not. Every problem
        is written as a warning.

    .PARAMETER Json
        The config as JSON text.

    .PARAMETER SchemaPath
        Path to the schema. Defaults to the schema that comes with the module.

    .EXAMPLE
        Test-ProgressRecordConfig -Json (Get-Content .\config\settings.json -Raw)
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Json,

        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$SchemaPath = (Join-Path $PSScriptRoot '..\..\Config\settings.schema.json')
    )

    # Step 1: valid JSON
    try {
        $config = $Json | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        Write-Warning "Config: not valid JSON: $($_.Exception.Message)"
        return $false
    }
    if ($null -eq $config) {
        Write-Warning 'Config: the file is empty'
        return $false
    }

    # Step 2: the schema
    $schemaErrors = $null
    $matchesSchema = Test-Json -Json $Json -SchemaFile $SchemaPath -ErrorVariable schemaErrors -ErrorAction SilentlyContinue
    if (-not $matchesSchema) {
        foreach ($schemaError in $schemaErrors) {
            Write-Warning "Config: $($schemaError.Exception.Message)"
        }
        return $false
    }

    # Step 3: links between the parts
    $problems = [System.Collections.Generic.List[string]]::new()
    $groupNames = @($config.Groups.Name)
    $computerNames = @($config.Computers.Name)

    foreach ($duplicate in ($groupNames | Group-Object | Where-Object Count -gt 1)) {
        $problems.Add("group '$($duplicate.Name)' is listed more than once")
    }
    foreach ($duplicate in ($computerNames | Group-Object | Where-Object Count -gt 1)) {
        $problems.Add("computer '$($duplicate.Name)' is listed more than once")
    }
    foreach ($computer in $config.Computers) {
        if ($computer.Group -notin $groupNames) {
            $problems.Add("computer '$($computer.Name)' uses group '$($computer.Group)', which does not exist")
        }
    }

    $centralCount = @($config.Computers | Where-Object IsCentral -eq $true).Count
    if ($centralCount -ne 1) {
        $problems.Add("exactly one computer must have IsCentral set to true, found $centralCount")
    }

    foreach ($problem in $problems) {
        Write-Warning "Config: $problem"
    }

    $problems.Count -eq 0
}
