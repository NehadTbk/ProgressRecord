[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification = 'Only fake functions for the tests')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingComputerNameHardcoded', '',
    Justification = 'PC-A does not exist, it is only a name for the tests')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    function Get-TestLog {
        [string](Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw)
    }

    function Get-TestItem {
        param([string]$Id = 'a', [string]$Status = 'Downloading', [long]$Done = 100MB, [long]$Total = 1GB, [string]$Source = 'Bits')
        [pscustomobject]@{ Id = $Id; Name = "file-$Id"; Source = $Source; Status = $Status; BytesDone = $Done; BytesTotal = $Total; Speed = 10MB }
    }
}

Describe 'Update-GroupNotice' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $bits = @{ Name = 'Bits'; Supports = @('Pause', 'Resume', 'Cancel') }
        $start = [datetime]::new(2026, 12, 31, 12, 0, 0, [DateTimeKind]::Utc)
        $script:second = 0
        # The state of every PC, $null for one that never answered
        $script:states = @{ 'Central-PC' = $null; 'PC-A' = $null; 'PC-B' = $null }

        function New-TestEngine {
            param([hashtable]$Groups = @{ 'Central-PC' = 'Central'; 'PC-A' = 'Office'; 'PC-B' = 'Office' })
            New-RuleEngine -Computers @(foreach ($name in 'Central-PC', 'PC-A', 'PC-B') {
                    @{ Name = $name; Group = $Groups[$name]; IsCentral = $name -eq 'Central-PC'; Rules = @{} }
                }) -Targets @(foreach ($name in $script:states.Keys) { @{ Name = $name; Adapters = @($bits) } })
        }

        function Set-TestState {
            param([string]$Name, [string]$Status = 'downloading', [object[]]$Items = @(Get-TestItem), [string[]]$Unread = @())
            $script:states[$Name] = @{ Status = $Status; Items = $Items; Unread = $Unread }
        }

        # One download that runs and then finishes
        function Complete-TestDownload([string]$Name) {
            Set-TestState $Name
            $null = Step-Round
            Set-TestState $Name -Status 'done' -Items (Get-TestItem -Status 'Done' -Done 1GB)
        }

        # One round of the real engine, returns the text for the display
        function Step-Round {
            $script:second++
            $computers = foreach ($name in $script:states.Keys) { @{ Name = $name; State = $script:states[$name] } }
            Invoke-RuleRound -Engine $engine -Computers @($computers) -Now $start.AddSeconds($script:second)
            Update-GroupNotice -Engine $engine
        }

        $engine = New-TestEngine
        Set-TestState 'Central-PC' -Status 'idle' -Items @()
        Set-TestState 'PC-A' -Status 'idle' -Items @()
        Set-TestState 'PC-B' -Status 'idle' -Items @()
    }

    It 'says nothing while nobody downloaded anything' {
        Step-Round | Should -BeExactly ''
    }

    It 'says that the group is ready when the last PC is done, and logs that once' {
        Set-TestState 'PC-B'
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly ''
        Complete-TestDownload 'PC-B'
        1..3 | ForEach-Object { Step-Round | Should -BeExactly 'Office ready' }
        [regex]::Matches((Get-TestLog), '\[Groups\] Office ready') | Should -HaveCount 1
    }

    It 'does not wait for a PC that has nothing to download' {
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'goes away when a new download starts, and comes back after it' {
        Complete-TestDownload 'PC-A'
        $null = Step-Round
        Set-TestState 'PC-B' -Items (Get-TestItem -Id 'b')
        Step-Round | Should -BeExactly ''
        Set-TestState 'PC-B' -Status 'done' -Items (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'waits for a download that is paused' {
        Set-TestState 'PC-B' -Status 'paused' -Items (Get-TestItem -Id 'b' -Status 'Paused')
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly ''
    }

    It 'is held back by a failed download, also when that PC is off' {
        Set-TestState 'PC-B' -Items (Get-TestItem -Id 'b')
        Complete-TestDownload 'PC-A'
        $null = Step-Round
        Set-TestState 'PC-B' -Status 'failed' -Items (Get-TestItem -Id 'b' -Status 'Failed')
        Step-Round | Should -BeExactly ''
        $script:states['PC-B'].Status = 'off'
        Step-Round | Should -BeExactly ''
    }

    It 'is held back by a download that failed before the agent started' {
        Set-TestState 'PC-B' -Status 'failed' -Items (Get-TestItem -Id 'old' -Status 'Failed')
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly ''
        Set-TestState 'PC-B' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'is held back by a PC that is lost' {
        Set-TestState 'PC-B'
        Complete-TestDownload 'PC-A'
        $script:states['PC-B'].Status = 'lost'
        Step-Round | Should -BeExactly ''
    }

    It 'stays when a PC with a finished download is <Status>' -ForEach @(
        @{ Status = 'off' }
        @{ Status = 'offline' }
    ) {
        Complete-TestDownload 'PC-A'
        $null = Step-Round
        $script:states['PC-A'].Status = $Status
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'counts the PCs that are offline without a finished download' {
        $script:states['PC-B'] = $null
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly 'Office ready, 1 PC offline'
        # Another text is logged too
        Set-TestState 'PC-B' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly 'Office ready'
        Get-TestLog | Should -Match '(?s)\[Groups\] Office ready, 1 PC offline.*\[Groups\] Office ready\r?\n'

        $engine = New-TestEngine -Groups @{ 'Central-PC' = 'Office'; 'PC-A' = 'office'; 'PC-B' = 'Office' }
        $script:states['PC-A'] = $script:states['PC-B'] = $null
        Complete-TestDownload 'Central-PC'
        Step-Round | Should -BeExactly 'Office ready, 2 PCs offline'
    }

    It 'keeps the last text for at most 30 seconds while a PC can not be read' {
        Set-TestState 'PC-B' -Status 'idle' -Items @() -Unread 'Bits'
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly ''
        Set-TestState 'PC-B' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly 'Office ready'
        Set-TestState 'PC-B' -Status 'idle' -Items @() -Unread 'Bits'
        1..30 | ForEach-Object { Step-Round | Should -BeExactly 'Office ready' }
        Step-Round | Should -BeExactly ''
        Set-TestState 'PC-B' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'goes away when a new download starts while another source can not be read' {
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly 'Office ready'
        Set-TestState 'PC-B' -Items (Get-TestItem -Id 'b') -Unread 'WindowsUpdate'
        Step-Round | Should -BeExactly ''
        # A game that stays paused in Steam doesn't count
        Set-TestState 'PC-B' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly 'Office ready'
        Set-TestState 'PC-B' -Status 'paused' -Items (Get-TestItem -Status 'Paused' -Source 'Steam') -Unread 'WindowsUpdate'
        Step-Round | Should -BeExactly 'Office ready'
    }

    It 'does not count a download that was cancelled with the button, also when it was almost done' {
        Set-TestState 'PC-A' -Items (Get-TestItem -Done 1023MB)
        $null = Step-Round
        Send-RuleCommand -Engine $engine -ComputerName 'PC-A' -Action Cancel -Key 'Bits|a'
        Set-TestState 'PC-A' -Status 'idle' -Items @()
        Step-Round | Should -BeExactly ''
    }

    It 'says nothing about a group with only the central PC' {
        Complete-TestDownload 'Central-PC'
        Step-Round | Should -BeExactly ''
    }

    It 'names every group that is ready' {
        $engine = New-TestEngine -Groups @{ 'Central-PC' = 'Central'; 'PC-A' = 'Office'; 'PC-B' = 'Lab' }
        Complete-TestDownload 'PC-A'
        Step-Round | Should -BeExactly 'Office ready'
        Complete-TestDownload 'PC-B'
        Step-Round | Should -BeExactly 'Office ready; Lab ready'
    }
}
