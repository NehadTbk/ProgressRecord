[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private", "$moduleFolder\Public" -Filter *.ps1 -Recurse |
        ForEach-Object { . $_.FullName }

    $pc = 'PC-A'

    function Get-TestLog {
        Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw
    }

    # An error with an error id, like New-CimSession and New-PSSession give
    function Get-TestError {
        param([string]$Id, [string]$Text = 'Windows text')
        [System.Management.Automation.ErrorRecord]::new([exception]::new($Text), $Id, 'OpenError', $null)
    }
}

Describe 'Update-ComputerStatus' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        Mock Write-Warning { }

        function Get-TestTarget {
            param([string]$Status = 'online', [string]$Download, [string]$Source = 'Bits')
            $items = @(if ($Download) { [pscustomobject]@{ Source = $Source; Status = $Download; BytesDone = 400; Speed = 50 } })
            @{
                Name   = 'PC-A'
                Status = $Status
                Items  = $items
                Adapters = @(@{ Name = 'Bits'; Supports = @('Pause') }, @{ Name = 'WindowsUpdate'; Supports = @() })
                Logged = [System.Collections.Generic.HashSet[string]]::new()
                State  = [ordered]@{
                    Status = 'downloading'; NetMbps = 100; DiskMBps = 5; Items = $items
                    TimeLeft = [timespan]::FromSeconds(9); Actions = @('Pause')
                }
            }
        }
    }

    It 'is off after the rule turned it off, and clears that when it answers again' {
        $target = Get-TestTarget -Download 'Done'
        $target.TurnedOff = Get-Date
        # The PC still answers for a few seconds
        Update-ComputerStatus -Target $target -Answered $true
        $target.TurnedOff | Should -Not -BeNullOrEmpty
        Update-ComputerStatus -Target $target -Answered $false -Reason 'x'
        $target.Status | Should -Be 'off'
        $target.State.Status | Should -Be 'off'
        Update-ComputerStatus -Target $target -Answered $false -Reason 'x'
        $target.Status | Should -Be 'off'
        Update-ComputerStatus -Target $target -Answered $true
        $target.Status | Should -Be 'online'
        $target.TurnedOff | Should -BeNullOrEmpty
    }

    It 'is off when the shutdown itself got no answer' {
        $target = Get-TestTarget
        $target.ActionQueue = [System.Collections.Generic.Queue[object]]::new()
        $target.ActionQueue.Enqueue(@{ Action = 'Shutdown'; Source = 'Rule'; Started = $true; OnEnd = { param($Result) if ($Result -eq 'Maybe') { $target.TurnedOff = Get-Date } }.GetNewClosure() })
        Update-ComputerStatus -Target $target -Answered $false -Reason 'x'
        $target.Status | Should -Be 'off'
        Get-TestLog | Should -Match 'Turned off'
    }

    It 'does not count as turned off when it still answers after 90 seconds' {
        $target = Get-TestTarget
        $target.TurnedOff = (Get-Date).AddSeconds(-91)
        Update-ComputerStatus -Target $target -Answered $true
        $target.TurnedOff | Should -BeNullOrEmpty
    }

    It 'goes from <From> to <To> when it <What> with a <Download> download' -ForEach @(
        @{ From = 'offline'; Answered = $true; What = 'answers'; Download = 'Downloading'; To = 'online' }
        @{ From = 'lost'; Answered = $true; What = 'answers'; Download = 'Downloading'; To = 'online' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = 'Downloading'; To = 'lost' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = 'Waiting'; To = 'lost' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = 'Paused'; To = 'lost' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = 'Done'; To = 'offline' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = 'Failed'; To = 'offline' }
        @{ From = 'online'; Answered = $false; What = 'stops'; Download = ''; To = 'offline' }
        @{ From = 'lost'; Answered = $false; What = 'stays away'; Download = 'Downloading'; To = 'lost' }
        @{ From = 'offline'; Answered = $false; What = 'stays away'; Download = 'Downloading'; To = 'offline' }
    ) {
        $target = Get-TestTarget -Status $From -Download $Download
        Update-ComputerStatus -Target $target -Answered $Answered -Reason 'x'
        $target.Status | Should -Be $To
    }

    It 'is <To> when it stops while Windows Update is <Download>' -ForEach @(
        @{ Download = 'Downloading'; To = 'lost' }
        @{ Download = 'Waiting'; To = 'offline' }
        @{ Download = 'Done'; To = 'offline' }
    ) {
        $target = Get-TestTarget -Download $Download -Source 'WindowsUpdate'
        Update-ComputerStatus -Target $target -Answered $false -Reason 'x'
        $target.Status | Should -Be $To
    }

    It 'logs each change once, with the reason' {
        $target = Get-TestTarget -Download 'Downloading'
        foreach ($answered in $true, $false, $false, $true, $true) {
            Update-ComputerStatus -Target $target -Answered $answered -Reason 'no answer for 10 seconds'
        }
        $log = Get-TestLog
        [regex]::Matches($log, '\[Warning\] \[Computer PC-A\] Lost during a download: no answer for 10 seconds') | Should -HaveCount 1
        [regex]::Matches($log, '\[Info\] \[Computer PC-A\] Online') | Should -HaveCount 1
    }

    It 'keeps the last downloads, without the old speeds, time left and buttons' {
        $target = Get-TestTarget -Download 'Downloading'
        Update-ComputerStatus -Target $target -Answered $false -Reason 'x'
        $target.State.Status | Should -Be 'lost'
        $target.State.Items[0].BytesDone | Should -Be 400
        $target.State.Items[0].Speed | Should -Be 0
        $target.State.NetMbps | Should -Be 0
        $target.State.DiskMBps | Should -Be 0
        $target.State.TimeLeft | Should -BeNullOrEmpty
        $target.State.Actions | Should -HaveCount 0
    }

    It 'works for a PC that never answered' {
        $target = Get-TestTarget -Status 'offline'
        $target.State = $null
        { Update-ComputerStatus -Target $target -Answered $false -Reason 'x' } | Should -Not -Throw
        Get-TestLog | Should -BeNullOrEmpty
    }

    It 'forgets the logged problems when the PC is online' {
        $target = Get-TestTarget -Status 'offline'
        [void]$target.Logged.Add('NotReachable')
        Update-ComputerStatus -Target $target -Answered $true
        $target.Logged | Should -HaveCount 0
    }
}

Describe 'Open-ComputerSession' {
    BeforeEach {
        $script:closed = 0
        Mock New-CimSession { [pscustomobject]@{ Name = 'cim' } | Add-Member ScriptMethod Dispose { $script:closed++ } -PassThru }
        Mock New-PSSession { 'pss' }
    }

    It 'returns both connections and keeps them open' {
        $answer = Open-ComputerSession -ComputerName $pc
        $answer.CimSession | Should -Not -BeNullOrEmpty
        $answer.PSSession | Should -Be 'pss'
        $answer.Problem | Should -BeNullOrEmpty
        $script:closed | Should -Be 0
    }

    It 'tells <Problem> from the code <Code> and says how to fix it' -ForEach @(
        @{ Code = '0x803381b9'; Problem = 'NameNotFound'; Text = '*name PC-A was not found*' }
        @{ Code = '0x80338126'; Problem = 'NotReachable'; Text = '*run Enable-PSRemoting*' }
        @{ Code = '0x80338012'; Problem = 'NotReachable'; Text = '*run Enable-PSRemoting*' }
        @{ Code = '0x80070005'; Problem = 'LoginRefused'; Text = '*Save-ProgressRecordCredential -ComputerName PC-A*' }
        @{ Code = '0x8009030c'; Problem = 'LoginRefused'; Text = '*Save-ProgressRecordCredential -ComputerName PC-A*' }
        @{ Code = '0x80331234'; Problem = 'Other'; Text = 'Windows text' }
    ) {
        $script:testError = Get-TestError -Id "HRESULT $Code,Microsoft.Management.Infrastructure.CimCmdlets.NewCimSessionCommand"
        Mock New-CimSession { throw $script:testError }
        $answer = Open-ComputerSession -ComputerName $pc
        $answer.Problem | Should -Be $Problem
        $answer.Message | Should -BeLike $Text
        $answer.CimSession | Should -BeNullOrEmpty
    }

    It 'keeps the text of an error without a code' {
        Mock New-CimSession { throw 'something else' }
        $answer = Open-ComputerSession -ComputerName $pc
        $answer.Problem | Should -Be 'Other'
        $answer.Message | Should -Be 'something else'
    }

    It 'closes the CimSession when the PSSession fails, and reads the code from the exception' {
        Mock New-PSSession {
            $exception = [System.Management.Automation.Remoting.PSRemotingTransportException]::new('refused')
            $exception.ErrorCode = 5
            throw [System.Management.Automation.ErrorRecord]::new($exception, 'AccessDenied,PSSessionOpenFailed', 'OpenError', $null)
        }
        $answer = Open-ComputerSession -ComputerName $pc
        $answer.Problem | Should -Be 'LoginRefused'
        $answer.CimSession | Should -BeNullOrEmpty
        $script:closed | Should -Be 1
    }
}

Describe 'Close-ComputerSession' {
    It 'really closes a CimSession that was opened in another runspace' {
        $session = [powershell]::Create().AddCommand('New-CimSession').Invoke()[0].PSObject.BaseObject
        { Get-CimInstance -CimSession $session -ClassName Win32_OperatingSystem -ErrorAction Stop } | Should -Not -Throw
        Close-ComputerSession -CimSession $session -PSSession $null
        { Get-CimInstance -CimSession $session -ClassName Win32_OperatingSystem -ErrorAction Stop } | Should -Throw
    }

    It 'still closes the PSSession when the CimSession fails' {
        Mock Remove-PSSession { } -RemoveParameterType Session
        $broken = [pscustomobject]@{} | Add-Member ScriptMethod Dispose { throw 'broken' } -PassThru
        { Close-ComputerSession -CimSession $broken -PSSession 'pss' } | Should -Throw
        Should -Invoke Remove-PSSession -Times 1 -Exactly -ParameterFilter { $Session -eq 'pss' }
    }
}
