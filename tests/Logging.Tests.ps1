[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $loggingFolder = "$PSScriptRoot\..\src\ProgressRecord\Private\Logging"
    . "$loggingFolder\Write-ProgressRecordLog.ps1"
    . "$loggingFolder\Clear-ProgressRecordLog.ps1"
    . "$loggingFolder\Invoke-Safely.ps1"
}

Describe 'Write-ProgressRecordLog' {
    BeforeEach {
        $logFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:ProgressRecordLogFolder = $logFolder
        $script:ProgressRecordLogCleanedOn = $null
        $logFile = Join-Path $logFolder ('ProgressRecord_{0}.log' -f [datetime]::Now.ToString('yyyy-MM-dd'))
    }

    It 'creates the folder and a file for today' {
        Write-ProgressRecordLog -Source 'Test' -Message 'hello'
        $logFile | Should -Exist
    }

    It 'writes time, level, source and message on one line' {
        Write-ProgressRecordLog -Source 'Adapter Bits' -Message 'Job paused'
        $line = Get-Content -Path $logFile
        $line | Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}[+-]\d{2}:\d{2} \[Info\] \[Adapter Bits\] Job paused$'
    }

    It 'adds one line per entry' {
        Write-ProgressRecordLog -Source 'Test' -Message 'one'
        Write-ProgressRecordLog -Source 'Test' -Message 'two'
        Get-Content -Path $logFile | Should -HaveCount 2
    }

    It 'writes data as Name=Value and quotes values with spaces' {
        Write-ProgressRecordLog -Source 'Test' -Message 'speed' -Data ([ordered]@{ PC = 'PR-VM01'; Name = 'Big Game' })
        Get-Content -Path $logFile | Should -Match 'speed PC=PR-VM01 Name="Big Game"$'
    }

    It 'writes numbers with a decimal point on a Dutch Windows' {
        $oldCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = 'nl-BE'
            Write-ProgressRecordLog -Source 'Test' -Message 'speed' -Data @{ Speed = 1234.5 }
        }
        finally {
            [cultureinfo]::CurrentCulture = $oldCulture
        }
        $line = Get-Content -Path $logFile
        $line | Should -Match 'Speed=1234\.5$'
        $line | Should -Not -Match '1234,5'
    }

    It 'shows a warning in the console for warnings and errors' {
        Write-ProgressRecordLog -Level Warning -Source 'Config' -Message 'not valid' -WarningVariable warnings -WarningAction SilentlyContinue
        Write-ProgressRecordLog -Level Error -Source 'PR-VM01' -Message 'offline' -WarningVariable +warnings -WarningAction SilentlyContinue
        $warnings[0] | Should -Be '[Config] not valid'
        $warnings[1] | Should -Be 'ERROR [PR-VM01] offline'
    }

    It 'still writes the log in a dry run, -WhatIf only applies to actions' {
        # This is what a caller running with -WhatIf passes on
        $WhatIfPreference = $true
        Write-ProgressRecordLog -Source 'Test' -Message 'dry run'
        $logFile | Should -Exist
    }

    It 'gives a warning instead of failing when the log cannot be written' {
        # A file in place of the folder makes writing impossible
        Set-Content -Path $logFolder -Value 'not a folder'
        { Write-ProgressRecordLog -Source 'Test' -Message 'hello' -WarningAction SilentlyContinue } | Should -Not -Throw
        Write-ProgressRecordLog -Source 'Test' -Message 'hello' -WarningVariable warnings -WarningAction SilentlyContinue
        $warnings -join "`n" | Should -Match 'Log: could not write'
    }

    It 'removes old log files on the first entry of the day' {
        $null = New-Item -Path $logFolder -ItemType Directory
        $oldFile = Join-Path $logFolder 'ProgressRecord_2000-01-01.log'
        Set-Content -Path $oldFile -Value 'old'
        (Get-Item $oldFile).LastWriteTime = [datetime]::Now.AddDays(-30)

        Write-ProgressRecordLog -Source 'Test' -Message 'hello'
        $oldFile | Should -Not -Exist
    }

    It 'keeps an entry with line breaks on one line' {
        Write-ProgressRecordLog -Source 'Test' -Message "first`nsecond" -Data @{ Error = "a`r`nb" }
        $lines = Get-Content -Path $logFile
        $lines | Should -HaveCount 1
        $lines | Should -Match 'first\\nsecond Error=a\\r\\nb$'
    }

    It 'does not throw when warnings are set to stop' {
        { Write-ProgressRecordLog -Level Error -Source 'Test' -Message 'boom' -WarningAction Stop 3>$null } | Should -Not -Throw
        Get-Content -Path $logFile | Should -Match '\[Error\] \[Test\] boom'
    }

    It 'writes to a log folder with square brackets in its name' {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive 'logs[1]'
        Write-ProgressRecordLog -Source 'Test' -Message 'hello'
        Get-ChildItem -LiteralPath $script:ProgressRecordLogFolder -Filter '*.log' | Should -HaveCount 1
    }

    It 'cleans up every log folder it writes to' {
        Write-ProgressRecordLog -Source 'Test' -Message 'first folder'

        $secondFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $null = New-Item -Path $secondFolder -ItemType Directory
        $oldFile = Join-Path $secondFolder 'ProgressRecord_2000-01-01.log'
        Set-Content -Path $oldFile -Value 'old'
        (Get-Item $oldFile).LastWriteTime = [datetime]::Now.AddDays(-30)

        Write-ProgressRecordLog -Source 'Test' -Message 'second folder' -LogFolder $secondFolder
        $oldFile | Should -Not -Exist
    }

    It 'removes no old log files in a dry run' {
        $null = New-Item -Path $logFolder -ItemType Directory
        $oldFile = Join-Path $logFolder 'ProgressRecord_2000-01-01.log'
        Set-Content -Path $oldFile -Value 'old'
        (Get-Item $oldFile).LastWriteTime = [datetime]::Now.AddDays(-30)

        $WhatIfPreference = $true
        Write-ProgressRecordLog -Source 'Test' -Message 'dry run'
        $oldFile | Should -Exist
        $logFile | Should -Exist
    }
}

Describe 'Clear-ProgressRecordLog' {
    BeforeEach {
        $logFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $null = New-Item -Path $logFolder -ItemType Directory
        $oldLog = Join-Path $logFolder 'ProgressRecord_2000-01-01.log'
        $newLog = Join-Path $logFolder 'ProgressRecord_2000-01-02.log'
        $otherFile = Join-Path $logFolder 'notes.txt'
        foreach ($file in $oldLog, $newLog, $otherFile) {
            Set-Content -Path $file -Value 'x'
        }
        (Get-Item $oldLog).LastWriteTime = [datetime]::Now.AddDays(-20)
        (Get-Item $otherFile).LastWriteTime = [datetime]::Now.AddDays(-20)
    }

    It 'removes only log files older than the limit' {
        Clear-ProgressRecordLog -LogFolder $logFolder -Days 14
        $oldLog | Should -Not -Exist
        $newLog | Should -Exist
        $otherFile | Should -Exist
    }

    It 'removes nothing with -WhatIf' {
        Clear-ProgressRecordLog -LogFolder $logFolder -Days 14 -WhatIf
        $oldLog | Should -Exist
    }

    It 'removes an old file with square brackets and not a newer file with a similar name' {
        $bracketLog = Join-Path $logFolder 'ProgressRecord_[1].log'
        $similarLog = Join-Path $logFolder 'ProgressRecord_1.log'
        Set-Content -LiteralPath $bracketLog -Value 'old'
        Set-Content -LiteralPath $similarLog -Value 'new'
        (Get-Item -LiteralPath $bracketLog).LastWriteTime = [datetime]::Now.AddDays(-20)

        Clear-ProgressRecordLog -LogFolder $logFolder -Days 14
        Test-Path -LiteralPath $bracketLog | Should -BeFalse
        Test-Path -LiteralPath $similarLog | Should -BeTrue
    }
}

Describe 'Invoke-Safely' {
    BeforeEach {
        $logFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:ProgressRecordLogFolder = $logFolder
        $logFile = Join-Path $logFolder ('ProgressRecord_{0}.log' -f [datetime]::Now.ToString('yyyy-MM-dd'))
    }

    It 'returns what the work returns' {
        Invoke-Safely -Source 'Test' -ScriptBlock { 1 + 1 } | Should -Be 2
    }

    It 'returns the default when the work throws' {
        $result = Invoke-Safely -Source 'Adapter Bits' -ScriptBlock { throw 'BITS not running' } -Default 'nothing' -WarningAction SilentlyContinue
        $result | Should -Be 'nothing'
    }

    It 'does not throw itself' {
        { Invoke-Safely -Source 'Test' -ScriptBlock { throw 'boom' } -WarningAction SilentlyContinue } | Should -Not -Throw
    }

    It 'logs the error with source, message and line number' {
        $null = Invoke-Safely -Source 'Adapter Bits' -ScriptBlock { throw 'BITS not running' } -WarningAction SilentlyContinue
        Get-Content -Path $logFile | Should -Match '\[Error\] \[Adapter Bits\] BITS not running \(line \d+\)$'
    }

    It 'counts an error that only prints a message as a failure' {
        $result = Invoke-Safely -Source 'Test' -ScriptBlock { Write-Error 'half done'; 'finished' } -Default 'failed' -WarningAction SilentlyContinue
        $result | Should -Be 'failed'
    }

    It 'lets the next piece of work run after a failure' {
        $results = foreach ($work in { throw 'first fails' }, { 'second works' }) {
            Invoke-Safely -Source 'Test' -ScriptBlock $work -Default 'failed' -WarningAction SilentlyContinue
        }
        $results | Should -Be 'failed', 'second works'
    }

    It 'returns only the default when the work fails after giving some output' {
        $result = Invoke-Safely -Source 'Test' -ScriptBlock { 'partial'; throw 'boom' } -Default 'failed' -WarningAction SilentlyContinue
        $result | Should -Be 'failed'
        $result | Should -HaveCount 1
    }

    It 'passes on every output object when the work succeeds' {
        $result = Invoke-Safely -Source 'Test' -ScriptBlock { 1; 2; 3 }
        $result | Should -Be 1, 2, 3
    }

    It 'returns nothing when the work succeeds without output' {
        @(Invoke-Safely -Source 'Test' -ScriptBlock { $null = 1 }) | Should -HaveCount 0
    }

    It 'counts a program that ends with an error code as a failure' {
        $result = Invoke-Safely -Source 'Test' -ScriptBlock { cmd.exe /c exit 3 } -Default 'failed' -WarningAction SilentlyContinue
        $result | Should -Be 'failed'
    }
}
