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
        }
    }

    function Get-TestComputer {
        param([object]$State = (Get-TestState))
        , @(@{ Name = 'Central-PC'; Group = 'Main'; State = $State })
    }
}

Describe 'ConvertTo-ProgressRecordLine' {
    It 'builds the exact line for a known state' {
        $expected = '{"net":133.9,"peak":140.1,"disk":29.2,"dlDone":399.5,"dlTotal":1740.0,"install":-1,"eta":80,"status":"downloading","name":"PR-test","id":"job1","actions":["Pause","Cancel"],"dryRun":false,"notice":"","countdown":-1,"ready":"","pc":"Central-PC","pcs":[{"name":"Central-PC","group":"Main","status":"downloading","net":133.9,"dlDone":399.5,"dlTotal":1740.0,"eta":80,"notice":"","countdown":-1}]}'
        ConvertTo-ProgressRecordLine -Computers (Get-TestComputer) | Should -BeExactly $expected
    }

    It 'writes a decimal point on a Dutch Windows' {
        $oldCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = 'nl-BE'
            $line = ConvertTo-ProgressRecordLine -Computers (Get-TestComputer)
        }
        finally {
            [cultureinfo]::CurrentCulture = $oldCulture
        }
        $line | Should -Match '"net":133\.9,'
        $line | Should -Not -Match '133,9'
    }

    It 'writes -1 for unknown values and empty texts without a download' {
        $state = [ordered]@{ NetMbps = 0; PeakMbps = 0; DiskMBps = 0; Focus = $null; Status = 'idle'; TimeLeft = $null; Actions = @() }
        $line = ConvertTo-ProgressRecordLine -Computers (Get-TestComputer -State $state) -DryRun | ConvertFrom-Json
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
        (ConvertTo-ProgressRecordLine -Computers (Get-TestComputer -State $state) | ConvertFrom-Json).dlTotal | Should -Be -1
    }

    It 'keeps one action as a list' {
        $state = Get-TestState
        $state.Actions = @('Resume')
        ConvertTo-ProgressRecordLine -Computers (Get-TestComputer -State $state) | Should -Match '"actions":\["Resume"\]'
    }

    It 'keeps the line on one line, also with a line break in the name' {
        $state = Get-TestState
        $state.Focus = New-ProgressItem -Id 'job1' -Source 'Bits' -Name "two`nlines" -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false
        ConvertTo-ProgressRecordLine -Computers (Get-TestComputer -State $state) | Should -Not -Match "`n"
    }

    It 'always has the keys in the same order' {
        $keys = (ConvertTo-ProgressRecordLine -Computers (Get-TestComputer) | ConvertFrom-Json).PSObject.Properties.Name
        $keys | Should -Be @('net', 'peak', 'disk', 'dlDone', 'dlTotal', 'install', 'eta', 'status', 'name', 'id', 'actions', 'dryRun', 'notice', 'countdown', 'ready', 'pc', 'pcs')
    }

    Context 'several PCs' {
        BeforeEach {
            $other = Get-TestState
            $other.Status = 'paused'
            $other.Focus.Id = 'job2'
            $other.TimeLeft = $null
            $other.Actions = @('Resume', 'Cancel')
            $computers = @(
                @{ Name = 'Central-PC'; Group = 'Main'; State = Get-TestState }
                @{ Name = 'PC-B'; Group = 'VMs'; State = $other }
                # Never answered
                @{ Name = 'PC-A'; Group = 'VMs'; State = $null }
            )
        }

        It 'lists every PC in the order it gets them' {
            $line = ConvertTo-ProgressRecordLine -Computers $computers | ConvertFrom-Json
            $line.pcs.name | Should -Be @('Central-PC', 'PC-B', 'PC-A')
            $line.pcs.status | Should -Be @('downloading', 'paused', 'offline')
            $line.pcs[1].PSObject.Properties.Name | Should -Be @('name', 'group', 'status', 'net', 'dlDone', 'dlTotal', 'eta', 'notice', 'countdown')
            $line.pcs[2].dlDone | Should -Be -1
            $line.pcs[2].eta | Should -Be -1
        }

        It 'gives the notices of every PC, and those of the chosen one in the details' {
            $computers[1].State.Notices = @('Low disk space on C: 4.2 GB free', 'Second')
            $line = ConvertTo-ProgressRecordLine -Computers $computers -Selected 'PC-B' | ConvertFrom-Json
            $line.notice | Should -Be 'Low disk space on C: 4.2 GB free, Second'
            $line.pcs.notice | Should -Be @('', 'Low disk space on C: 4.2 GB free, Second', '')
        }

        It 'gives the groups that are ready, whatever PC is chosen' {
            $line = ConvertTo-ProgressRecordLine -Computers $computers -Selected 'PC-B' -Ready 'Office ready, 1 PC offline' | ConvertFrom-Json
            $line.ready | Should -BeExactly 'Office ready, 1 PC offline'
        }

        It 'gives the seconds left of a countdown' {
            $computers[1].State.Countdown = 45
            $line = ConvertTo-ProgressRecordLine -Computers $computers | ConvertFrom-Json
            $line.countdown | Should -Be -1
            $line.pcs.countdown | Should -Be @(-1, 45, -1)
        }

        It 'gives the details of the chosen PC' {
            $line = ConvertTo-ProgressRecordLine -Computers $computers -Selected 'pc-b' | ConvertFrom-Json
            $line.pc | Should -BeExactly 'PC-B'
            $line.id | Should -Be 'job2'
            $line.status | Should -Be 'paused'
            $line.actions | Should -Be @('Resume', 'Cancel')
        }

        It 'gives a PC that never answered no download and no buttons' {
            $line = ConvertTo-ProgressRecordLine -Computers $computers -Selected 'PC-A' -DryRun | ConvertFrom-Json
            $line.status | Should -Be 'offline'
            $line.id | Should -BeExactly ''
            @($line.actions) | Should -HaveCount 0
            $line.net | Should -Be 0
            $line.dryRun | Should -BeTrue
        }

        It 'gives the first PC without a choice or with an unknown one' {
            (ConvertTo-ProgressRecordLine -Computers $computers | ConvertFrom-Json).pc | Should -Be 'Central-PC'
            (ConvertTo-ProgressRecordLine -Computers $computers -Selected 'PC-X' | ConvertFrom-Json).pc | Should -Be 'Central-PC'
        }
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

    It 'reads SHOW with the name of a PC' {
        $parsed = ConvertFrom-DisplayCommand -Command 'SHOW PR-VM01'
        $parsed.Action | Should -BeExactly 'Show'
        $parsed.Id | Should -BeExactly 'PR-VM01'
    }

    It 'keeps the case of the id' {
        (ConvertFrom-DisplayCommand -Command 'PAUSE 1F2e-AbC').Id | Should -BeExactly '1F2e-AbC'
    }

    It 'ignores and logs a command without a download id' {
        ConvertFrom-DisplayCommand -Command 'PAUSE' -WarningAction SilentlyContinue | Should -BeNullOrEmpty
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw | Should -Match "Command without a download id or PC name ignored: 'PAUSE'"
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
