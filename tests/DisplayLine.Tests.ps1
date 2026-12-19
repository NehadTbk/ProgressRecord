[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $srcFolder = "$PSScriptRoot\..\src\ProgressRecord\Private"
    . "$srcFolder\Logging\Write-ProgressRecordLog.ps1"
    . "$srcFolder\Logging\Clear-ProgressRecordLog.ps1"
    . "$srcFolder\Adapters\New-ProgressItem.ps1"
    . "$srcFolder\Display\ConvertTo-ProgressRecordLine.ps1"
    . "$srcFolder\Display\ConvertFrom-DisplayCommand.ps1"
    . "$srcFolder\Display\New-ConsoleDisplay.ps1"

    function Get-TestState {
        $focus = New-ProgressItem -Id 'job1' -Source 'Bits' -Name 'PR-test' -Status Downloading `
            -BytesDone ([long](399.5 * 1MB)) -BytesTotal ([long](1740 * 1MB)) -Speed 0 -IsDone $false
        [ordered]@{
            NetMbps  = 133.94
            PeakMbps = 140.06
            DiskMBps = 29.16
            Focus    = $focus
            Status   = 'downloading'
            TimeLeft = [timespan]::FromSeconds(79.2)
            Actions  = @('Pause', 'Cancel')
            DryRun   = $false
        }
    }
}

Describe 'ConvertTo-ProgressRecordLine' {
    It 'builds the exact line for a known state' {
        $expected = '{"net":133.9,"peak":140.1,"disk":29.2,"dlDone":399.5,"dlTotal":1740.0,"install":-1,"eta":80,"status":"downloading","name":"PR-test","id":"job1","actions":["Pause","Cancel"],"dryRun":false}'
        ConvertTo-ProgressRecordLine -State (Get-TestState) | Should -BeExactly $expected
    }

    It 'writes a decimal point on a Dutch Windows' {
        $oldCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = 'nl-BE'
            $line = ConvertTo-ProgressRecordLine -State (Get-TestState)
        }
        finally {
            [cultureinfo]::CurrentCulture = $oldCulture
        }
        $line | Should -Match '"net":133\.9,'
        $line | Should -Not -Match '133,9'
    }

    It 'writes -1 for unknown values and empty texts without a download' {
        $state = [ordered]@{ NetMbps = 0; PeakMbps = 0; DiskMBps = 0; Focus = $null; Status = 'idle'; TimeLeft = $null; Actions = @(); DryRun = $true }
        $line = ConvertTo-ProgressRecordLine -State $state | ConvertFrom-Json
        $line.dlDone | Should -Be -1
        $line.dlTotal | Should -Be -1
        $line.eta | Should -Be -1
        $line.install | Should -Be -1
        $line.name | Should -BeExactly ''
        $line.status | Should -Be 'idle'
        @($line.actions) | Should -HaveCount 0
        $line.dryRun | Should -BeTrue
    }

    It 'writes -1 as total when the size is unknown' {
        $state = Get-TestState
        $state.Focus = New-ProgressItem -Id 'job1' -Source 'Bits' -Status Downloading -BytesDone 1MB -Speed 0 -IsDone $false
        (ConvertTo-ProgressRecordLine -State $state | ConvertFrom-Json).dlTotal | Should -Be -1
    }

    It 'keeps one action as a list' {
        $state = Get-TestState
        $state.Actions = @('Resume')
        ConvertTo-ProgressRecordLine -State $state | Should -Match '"actions":\["Resume"\]'
    }

    It 'keeps the line on one line, also with a line break in the name' {
        $state = Get-TestState
        $state.Focus = New-ProgressItem -Id 'job1' -Source 'Bits' -Name "two`nlines" -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false
        ConvertTo-ProgressRecordLine -State $state | Should -Not -Match "`n"
    }

    It 'always has the keys in the same order' {
        $keys = (ConvertTo-ProgressRecordLine -State (Get-TestState) | ConvertFrom-Json).PSObject.Properties.Name
        $keys | Should -Be @('net', 'peak', 'disk', 'dlDone', 'dlTotal', 'install', 'eta', 'status', 'name', 'id', 'actions', 'dryRun')
    }
}

Describe 'ConvertFrom-DisplayCommand' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
    }

    It 'reads <Command> as <Action> for job1' -ForEach @(
        @{ Command = 'PAUSE job1'; Action = 'Pause' }
        @{ Command = 'RESUME job1'; Action = 'Resume' }
        @{ Command = 'CANCEL job1'; Action = 'Cancel' }
        @{ Command = ' pause  job1 '; Action = 'Pause' }
        @{ Command = "Cancel job1`r"; Action = 'Cancel' }
    ) {
        $parsed = ConvertFrom-DisplayCommand -Command $Command
        $parsed.Action | Should -BeExactly $Action
        $parsed.Id | Should -BeExactly 'job1'
    }

    It 'keeps the case of the id' {
        (ConvertFrom-DisplayCommand -Command 'PAUSE 1F2e-AbC').Id | Should -BeExactly '1F2e-AbC'
    }

    It 'ignores and logs a command without a download id' {
        ConvertFrom-DisplayCommand -Command 'PAUSE' -WarningAction SilentlyContinue | Should -BeNullOrEmpty
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match "Command without a download id ignored: 'PAUSE'"
    }

    It 'ignores and logs an unknown command' {
        ConvertFrom-DisplayCommand -Command 'REBOOT' -WarningAction SilentlyContinue | Should -BeNullOrEmpty
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        $log | Should -Match "Unknown command ignored: 'REBOOT'"
    }

    It 'ignores an empty command' {
        ConvertFrom-DisplayCommand -Command '' -WarningAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'New-ConsoleDisplay' {
    It 'has a name, Send and Receive' {
        $display = New-ConsoleDisplay
        $display.Name | Should -Be 'Console'
        $display.Send | Should -BeOfType [scriptblock]
        @(& $display.Receive) | Should -HaveCount 0
    }
}
