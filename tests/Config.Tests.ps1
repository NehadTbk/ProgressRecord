[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $configFolder = "$PSScriptRoot\..\src\ProgressRecord\Private\Config"
    . "$configFolder\Test-ProgressRecordConfig.ps1"
    . "$configFolder\Read-ProgressRecordConfig.ps1"
    . "$configFolder\Save-LastValidConfig.ps1"

    $examplePath = "$PSScriptRoot\..\config\settings.example.json"

    # The example config as a hashtable, so a test can break one part of it
    function Get-ExampleConfig {
        Get-Content -Path $examplePath -Raw | ConvertFrom-Json -AsHashtable
    }

    # Runs the check and gives back the result and all warnings as one text
    function Test-Config {
        param([Parameter(Mandatory)][AllowEmptyString()][string]$Json)
        $warnings = $null
        $valid = Test-ProgressRecordConfig -Json $Json -WarningVariable warnings -WarningAction SilentlyContinue
        [pscustomobject]@{ Valid = $valid; Warnings = $warnings -join "`n" }
    }
}

Describe 'Test-ProgressRecordConfig' {
    It 'accepts the example config' {
        $result = Test-Config -Json (Get-Content -Path $examplePath -Raw)
        $result.Warnings | Should -BeNullOrEmpty
        $result.Valid | Should -BeTrue
    }

    It 'accepts a computer without IsCentral when another one is central' {
        $config = Get-ExampleConfig
        $config.Computers[1].Remove('IsCentral')
        (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeTrue
    }

    It 'accepts a config without IgnoreMicProcesses, that setting is optional' {
        $config = Get-ExampleConfig
        $config.Groups[0].Rules.PauseOnGameOrCall.Remove('IgnoreMicProcesses')
        (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeTrue
    }

    Context 'broken files' {
        It 'refuses text that is not JSON' {
            $result = Test-Config -Json '{ "Agent": '
            $result.Valid | Should -BeFalse
            $result.Warnings | Should -Match 'not valid JSON'
        }

        It 'refuses an empty file' {
            (Test-Config -Json '').Valid | Should -BeFalse
        }
    }

    Context 'schema' {
        It 'refuses a missing required field' {
            $config = Get-ExampleConfig
            $config.Agent.Remove('DryRun')
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses a wrong type' {
            $config = Get-ExampleConfig
            $config.Agent.DryRun = 'yes'
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses a value out of range' {
            $config = Get-ExampleConfig
            $config.Agent.RemoteIntervalSeconds = 1
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses a value that is not allowed' {
            $config = Get-ExampleConfig
            $config.Groups[0].Rules.ShutdownWhenDone.Action = 'Reboot'
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses a typo in a key' {
            $config = Get-ExampleConfig
            $config.Groups[0].Rules.KeepAwake = @{ Enabeld = $true }
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses an invalid computer name' {
            $config = Get-ExampleConfig
            $config.Computers[1].Name = 'PR VM01'
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }

        It 'refuses a config without computers' {
            $config = Get-ExampleConfig
            $config.Computers = @()
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }
    }

    Context 'links between the parts' {
        It 'refuses a computer in a group that does not exist' {
            $config = Get-ExampleConfig
            $config.Computers[1].Group = 'Lab'
            $result = Test-Config -Json ($config | ConvertTo-Json -Depth 10)
            $result.Valid | Should -BeFalse
            $result.Warnings | Should -Match "group 'Lab', which does not exist"
        }

        It 'refuses the same computer twice, also in other letter case' {
            $config = Get-ExampleConfig
            $config.Computers[1].Name = 'central-pc'
            $result = Test-Config -Json ($config | ConvertTo-Json -Depth 10)
            $result.Valid | Should -BeFalse
            $result.Warnings | Should -Match 'listed more than once'
        }

        It 'refuses the same group twice' {
            $config = Get-ExampleConfig
            $config.Groups[1].Name = 'Central'
            $result = Test-Config -Json ($config | ConvertTo-Json -Depth 10)
            $result.Valid | Should -BeFalse
            $result.Warnings | Should -Match "group 'Central' is listed more than once"
        }

        It 'refuses a config without a central PC' {
            $config = Get-ExampleConfig
            $config.Computers[0].IsCentral = $false
            $result = Test-Config -Json ($config | ConvertTo-Json -Depth 10)
            $result.Valid | Should -BeFalse
            $result.Warnings | Should -Match 'found 0'
        }

        It 'refuses two central PCs' {
            $config = Get-ExampleConfig
            $config.Computers[1].IsCentral = $true
            (Test-Config -Json ($config | ConvertTo-Json -Depth 10)).Valid | Should -BeFalse
        }
    }
}

Describe 'Read-ProgressRecordConfig' {
    BeforeEach {
        $script:LastValidConfig = $null
        $path = Join-Path $TestDrive 'settings.json'
        $lastValidPath = Join-Path $TestDrive 'settings.last-valid.json'
        Remove-Item -Path $path, $lastValidPath -ErrorAction SilentlyContinue
        $validJson = Get-Content -Path $examplePath -Raw
    }

    It 'reads a valid config and saves a last valid copy' {
        Set-Content -Path $path -Value $validJson
        $config = Read-ProgressRecordConfig -Path $path
        $config.Computers[0].Name | Should -Be 'Central-PC'
        $lastValidPath | Should -Exist
    }

    It 'keeps the last valid config in memory when the file breaks' {
        Set-Content -Path $path -Value $validJson
        $null = Read-ProgressRecordConfig -Path $path
        Remove-Item -Path $lastValidPath

        Set-Content -Path $path -Value '{ broken'
        $config = Read-ProgressRecordConfig -Path $path -WarningVariable warnings -WarningAction SilentlyContinue
        $config.Computers[0].Name | Should -Be 'Central-PC'
        $warnings -join "`n" | Should -Match 'keeping the last valid config'
    }

    It 'uses the saved copy after a restart when the file is broken' {
        Set-Content -Path $lastValidPath -Value $validJson
        Set-Content -Path $path -Value '{ broken'
        $config = Read-ProgressRecordConfig -Path $path -WarningVariable warnings -WarningAction SilentlyContinue
        $config.Computers[1].Name | Should -Be 'PR-VM01'
        $warnings -join "`n" | Should -Match 'using the last valid copy'
    }

    It 'does not overwrite the saved copy with a broken config' {
        Set-Content -Path $lastValidPath -Value $validJson
        Set-Content -Path $path -Value '{ broken'
        $null = Read-ProgressRecordConfig -Path $path -WarningAction SilentlyContinue
        Get-Content -Path $lastValidPath -Raw | Should -Be ($validJson + [Environment]::NewLine)
    }

    It 'refuses to start when there was never a valid config' {
        Set-Content -Path $path -Value '{ broken'
        { Read-ProgressRecordConfig -Path $path -WarningAction SilentlyContinue } |
            Should -Throw '*no valid config found*'
    }

    It 'refuses to start when the file is missing and there is no copy' {
        { Read-ProgressRecordConfig -Path $path -WarningAction SilentlyContinue } |
            Should -Throw '*no valid config found*'
    }

    It 'reads a config whose path has square brackets' {
        $bracketPath = Join-Path $TestDrive 'settings[1].json'
        Set-Content -LiteralPath $bracketPath -Value $validJson
        $config = Read-ProgressRecordConfig -Path $bracketPath
        $config.Computers[0].Name | Should -Be 'Central-PC'
        Test-Path -LiteralPath (Join-Path $TestDrive 'settings[1].last-valid.json') | Should -BeTrue
    }

    It 'falls back to the last valid config when the file is locked' {
        Set-Content -Path $path -Value $validJson
        $null = Read-ProgressRecordConfig -Path $path

        $lock = [System.IO.File]::Open($path, 'Open', 'Read', 'None')
        try {
            $config = Read-ProgressRecordConfig -Path $path -WarningVariable warnings -WarningAction SilentlyContinue
        }
        finally {
            $lock.Dispose()
        }
        $config.Computers[0].Name | Should -Be 'Central-PC'
        $warnings -join "`n" | Should -Match 'could not read'
    }
}

Describe 'Save-LastValidConfig' {
    It 'keeps the old copy when writing the new one fails' {
        $copyPath = Join-Path $TestDrive 'copy.last-valid.json'
        Set-Content -Path $copyPath -Value 'old copy'
        # A folder where the temporary file should go makes the write fail
        $null = New-Item -Path "$copyPath.tmp" -ItemType Directory

        Save-LastValidConfig -Json 'new copy' -Path $copyPath -WarningVariable warnings -WarningAction SilentlyContinue
        Get-Content -Path $copyPath | Should -Be 'old copy'
        $warnings -join "`n" | Should -Match 'could not save the last valid copy'
    }

    It 'replaces the old copy when the write works' {
        $copyPath = Join-Path $TestDrive 'ok.last-valid.json'
        Set-Content -Path $copyPath -Value 'old copy'
        Save-LastValidConfig -Json 'new copy' -Path $copyPath
        Get-Content -Path $copyPath | Should -Be 'new copy'
        "$copyPath.tmp" | Should -Not -Exist
    }
}
