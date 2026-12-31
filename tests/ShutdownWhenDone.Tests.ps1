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

    # The rule keeps the function itself, so a Mock would not be used and the PC that runs
    # the tests would turn off. This one replaces it for the whole file
    function Invoke-PcShutdown {
        param([string]$Action)
        $script:calls.Add($Action)
        if ($script:refuse) { throw 'refused' }
    }

    function Get-TestLog {
        [string](Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw)
    }

    function Get-TestItem {
        param([string]$Id = 'a', [string]$Status = 'Downloading', [long]$Done = 100MB, [long]$Total = 1GB, [string]$Source = 'Bits', [double]$Speed = 10MB)
        [pscustomobject]@{ Id = $Id; Name = "file-$Id"; Source = $Source; Status = $Status; BytesDone = $Done; BytesTotal = $Total; Speed = $Speed }
    }

    function Get-TestSetting {
        param([hashtable]$Change = @{})
        $settings = @{ Enabled = $true; Action = 'Shutdown'; CountdownSeconds = [long]60; DiskQuietMinutes = [long]3; OnFailure = 'StayOn'; WhenSignedIn = 'Skip' }
        foreach ($key in $Change.Keys) { $settings[$key] = $Change[$key] }
        $settings
    }
}

Describe 'Update-DoneMemory' {
    BeforeEach {
        $memory = @{}
        function Step-Item {
            param([object[]]$Items = @())
            Update-DoneMemory -State @{ Items = $Items } -Memory $memory -WithButtons 'Bits'
        }
    }

    It 'counts a download that finishes, but not one that was done before the start' {
        Step-Item (Get-TestItem -Status 'Done' -Done 1GB)
        $memory.Finished | Should -BeFalse
        Step-Item (Get-TestItem -Id 'b')
        $memory.Busy | Should -BeTrue
        Step-Item (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        $memory.Finished | Should -BeTrue
        $memory.Busy | Should -BeFalse
    }

    It 'does not count a small one' {
        Step-Item (Get-TestItem -Done 1MB -Total 49MB)
        Step-Item (Get-TestItem -Status 'Done' -Done 49MB -Total 49MB)
        $memory.Finished | Should -BeFalse
    }

    It 'is <Busy> busy with <Status> in <Source>' -ForEach @(
        @{ Status = 'Waiting'; Source = 'Bits'; Busy = $true }
        @{ Status = 'Paused'; Source = 'Bits'; Busy = $true }
        @{ Status = 'Paused'; Source = 'Steam'; Busy = $false }
        @{ Status = 'Waiting'; Source = 'WindowsUpdate'; Busy = $true }
        @{ Status = 'Done'; Source = 'Bits'; Busy = $false }
    ) {
        Step-Item (Get-TestItem -Status $Status -Source $Source)
        $memory.Busy | Should -Be $Busy
    }

    It 'counts a download that is gone only when it was almost done' {
        Step-Item (Get-TestItem -Done 950MB)
        Step-Item
        $memory.Finished | Should -BeTrue
        # Cancelled, also when another one finished before that
        Step-Item (Get-TestItem -Id 'b' -Done 200MB)
        Step-Item
        $memory.Finished | Should -BeFalse
    }

    It 'does not mind a small one that is gone, unless it was cancelled with the button' {
        $big = Get-TestItem -Status 'Done' -Done 1GB
        Step-Item (Get-TestItem)
        Step-Item $big, (Get-TestItem -Id 'small' -Status 'Waiting' -Done 0 -Total 5MB)
        $memory.Busy | Should -BeTrue
        Step-Item $big
        $memory.Finished | Should -BeTrue
        Step-Item $big, (Get-TestItem -Id 'small' -Done 0 -Total 5MB)
        $memory.Cancelled['Bits|small'] = $true
        Step-Item $big
        $memory.Finished | Should -BeFalse
    }

    It 'does not count one that was cancelled with the button at the end' {
        Step-Item (Get-TestItem -Done 1020MB)
        $memory.Cancelled['Bits|a'] = $true
        Step-Item
        $memory.Finished | Should -BeFalse
        $memory.Cancelled.Count | Should -Be 0
    }

    It 'stays on when one is cancelled and another one finishes in the same read' {
        # Many, because the order of a hashtable differs
        $items = 1..8 | ForEach-Object { Get-TestItem -Id "end$_" -Done 1020MB; Get-TestItem -Id "cancel$_" }
        Step-Item $items
        Step-Item
        $memory.Finished | Should -BeFalse
    }

    It 'remembers a download that failed, until it runs again or is gone' {
        Step-Item (Get-TestItem -Id 'old' -Status 'Failed')
        $memory.Failed.Count | Should -Be 0
        Step-Item (Get-TestItem)
        Step-Item (Get-TestItem -Status 'Failed')
        Step-Item (Get-TestItem -Status 'Failed')
        $memory.Failed.Keys | Should -Be 'Bits|a'
        Step-Item (Get-TestItem)
        $memory.Failed.Count | Should -Be 0
        Step-Item (Get-TestItem -Status 'Failed')
        Step-Item
        $memory.Failed.Count | Should -Be 0
    }
}

Describe 'Test-PcQuiet' {
    BeforeEach {
        $memory = @{}
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        # The first second at which it is quiet, -1 when that never happens
        function Get-QuietSecond {
            param([scriptblock]$Speeds, [int]$Until = 400, [int]$Minutes = 3)
            foreach ($second in 0..$Until) {
                $state = @{ DiskMBps = 0.5; NetMbps = 0.1; SpeedsRead = $true }
                $change = & $Speeds $second
                if ($change) { foreach ($key in $change.Keys) { $state[$key] = $change[$key] } }
                if ($change.Skip) { continue }
                if (Test-PcQuiet -State $state -Memory $memory -Now $start.AddSeconds($second) -Minutes $Minutes) { return $second }
            }
            -1
        }
    }

    It 'is quiet after 3 quiet minutes, or right away with 0 minutes' {
        Get-QuietSecond { } | Should -Be 180
        $memory = @{}
        Get-QuietSecond { } -Minutes 0 | Should -Be 0
        Test-PcQuiet -State @{ SpeedsRead = $false } -Memory @{} -Now $start -Minutes 0 | Should -BeTrue
    }

    It 'does not mind a short peak' {
        Get-QuietSecond { param($s) if ($s % 60 -eq 5) { @{ DiskMBps = 200 } } } | Should -Be 180
    }

    It 'starts again after a busy <What>' -ForEach @(
        @{ What = 'disk'; Busy = @{ DiskMBps = 12 } }
        @{ What = 'network'; Busy = @{ NetMbps = 40 } }
    ) {
        $second = Get-QuietSecond { param($s) if ($s -ge 90 -and $s -lt 150) { $Busy } }
        $second | Should -BeGreaterThan 300
        $second | Should -BeLessThan 340
    }

    It 'is never quiet when the speeds can not be read' {
        Get-QuietSecond { @{ SpeedsRead = $false; DiskMBps = 0; NetMbps = 0 } } | Should -Be -1
    }

    It 'skips one failed read, and starts again after a gap' {
        Get-QuietSecond { param($s) if ($s -eq 90) { @{ SpeedsRead = $false } } } | Should -Be 180
        $memory = @{}
        Get-QuietSecond { param($s) if ($s -ge 90 -and $s -lt 130) { @{ Skip = $true } } } | Should -Be 310
    }
}

Describe 'Get-ShutdownBlocker' {
    BeforeEach {
        $now = [datetime]::UtcNow
        function Get-TestOther {
            param([string]$Status = 'done', [object[]]$Items = @(), [bool]$Pending = $false, [bool]$Ready = $true)
            @{ Name = 'PC-A'; IsCentral = $false; Ready = $Ready; Pending = $Pending; State = @{ Status = $Status; Items = $Items } }
        }
    }

    It 'lets this PC wait for another one that <What>' -ForEach @(
        @{ What = 'downloads'; Other = { Get-TestOther -Items (Get-TestItem) } }
        @{ What = 'has a paused BITS download'; Other = { Get-TestOther -Items (Get-TestItem -Status 'Paused') } }
        @{ What = 'still has to be turned off'; Other = { Get-TestOther -Pending $true } }
        @{ What = 'is lost'; Other = { Get-TestOther -Status 'lost' -Ready $false } }
        @{ What = 'can not be read'; Other = { Get-TestOther -Ready $false } }
    ) {
        Get-ShutdownBlocker -State @{ Activity = @{} } -Computers @(& $Other) -IsCentral -WithButtons 'Bits' -Now $now | Should -Be 'PC-A is done'
    }

    It 'does not wait for another PC that <What>' -ForEach @(
        @{ What = 'is done'; Other = { Get-TestOther -Items (Get-TestItem -Status 'Done') } }
        @{ What = 'has a paused Steam game'; Other = { Get-TestOther -Items (Get-TestItem -Status 'Paused' -Source 'Steam') } }
        @{ What = 'is off'; Other = { Get-TestOther -Status 'off' -Ready $false -Items (Get-TestItem) } }
        @{ What = 'is offline'; Other = { Get-TestOther -Status 'offline' -Ready $false } }
        @{ What = 'never answered'; Other = { @{ Name = 'PC-A'; State = $null; Ready = $false } } }
    ) {
        Get-ShutdownBlocker -State @{ Activity = @{} } -Computers @(& $Other) -IsCentral -WithButtons 'Bits' -Now $now | Should -BeNullOrEmpty
    }

    It 'waits for a game or a call on this PC' {
        Get-ShutdownBlocker -State @{ Activity = @{ Game = 't6zm' } } -IsCentral -Now $now | Should -Be 't6zm is closed'
        Get-ShutdownBlocker -State @{ Activity = @{ Call = 'Discord' } } -IsCentral -Now $now | Should -Be 'the call in Discord ends'
    }

    It 'waits when a game or call can not be checked' {
        Get-ShutdownBlocker -State @{ Activity = @{ Unknown = $true } } -IsCentral -Now $now | Should -Be 'it is known whether a game or call is running'
        Get-ShutdownBlocker -State @{} -IsCentral -Now $now | Should -Not -BeNullOrEmpty
    }

    It 'gives <Expected> for another PC with <What> and <When>' -ForEach @(
        @{ What = 'nobody'; Users = @(); When = 'Skip'; Age = 1; Expected = $null }
        @{ What = 'someone'; Users = @('PC-A\tom'); When = 'Skip'; Age = 1; Expected = 'tom signs out' }
        @{ What = 'someone'; Users = @('tom'); When = 'Warn'; Age = 1; Expected = $null }
        @{ What = 'an old answer'; Users = @(); When = 'Warn'; Age = 31; Expected = 'it is known who is signed in' }
    ) {
        $state = @{ SignedIn = @{ Users = $Users; Time = $now.AddSeconds(-$Age) } }
        Get-ShutdownBlocker -State $state -WhenSignedIn $When -Now $now | Should -Be $Expected
    }

    It 'waits until it is known who is signed in' {
        Get-ShutdownBlocker -State @{ SignedIn = $null } -WhenSignedIn 'Skip' -Now $now | Should -Not -BeNullOrEmpty
    }
}

Describe 'New-ShutdownWhenDoneRule' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:refuse = $false
        $start = [datetime]::new(2026, 12, 29, 12, 0, 0, [DateTimeKind]::Utc)
        $script:users = @()
        $bits = @{ Name = 'Bits'; Supports = @('Pause', 'Resume', 'Cancel') }
        if (${function:Invoke-PcShutdown} -notmatch 'script:calls') { throw 'The real shutdown would run' }

        function New-TestEngine {
            param([hashtable]$Change = @{}, [switch]$Remote)
            $script:queue = [System.Collections.Generic.Queue[object]]::new()
            $script:target = @{ Name = 'PC'; Adapters = @($bits); ActionQueue = $script:queue; TurnedOff = $null }
            New-RuleEngine -Computers @(@{ Name = 'PC'; IsCentral = -not $Remote; Rules = @{ ShutdownWhenDone = Get-TestSetting $Change } }) -Targets @($script:target)
        }

        # Rounds of the real engine. The download runs in the first one
        function Step-Second {
            param([int[]]$Seconds, [object[]]$Items = @(Get-TestItem -Status 'Done' -Done 1GB), [hashtable]$Activity = @{}, [switch]$DryRun)
            foreach ($second in $Seconds) {
                $now = $start.AddSeconds($second)
                $script:state = @{
                    Status = 'done'; Items = $Items; Unread = @(); DiskMBps = 0.1; NetMbps = 0.1; SpeedsRead = $true; Activity = $Activity
                    SignedIn = @{ Users = $script:users; Time = $now }
                }
                Invoke-RuleRound -Engine $engine -Computers @(@{ Name = 'PC'; State = $script:state }) -DryRun:$DryRun -Now $now -WarningAction SilentlyContinue
            }
        }
    }

    It 'turns this PC off once, after the quiet minutes and the countdown' {
        $engine = New-TestEngine
        Step-Second 0 (Get-TestItem)
        $script:state.Notices | Should -HaveCount 0
        Step-Second (1..180)
        $script:state.Notices | Should -Be 'Shuts down when the disk and network are quiet'
        Step-Second (181..200)
        $script:state.Countdown | Should -Be 41
        $script:state.Notices | Should -Be 'Shutting down in 41 seconds'
        Step-Second (201..240)
        $script:calls | Should -HaveCount 0
        Step-Second (241..600)
        $script:calls | Should -Be @('Shutdown')
        $script:state.Notices | Should -HaveCount 0
    }

    It 'puts it to sleep, and not again after it wakes up' {
        $engine = New-TestEngine @{ Action = 'Sleep'; DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem)
        Step-Second 1
        $script:state.Notices | Should -Be 'Going to sleep in 60 seconds'
        Step-Second (2..61)
        $script:calls | Should -Be @('Sleep')
        Step-Second (4000..4200)
        $script:calls | Should -HaveCount 1
    }

    It 'stops for a new download, and starts from the beginning after that' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem)
        Step-Second (1..50)
        Step-Second 51 (Get-TestItem -Id 'b')
        $script:state.Countdown | Should -Be $null
        Step-Second (52..111) (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        $script:calls | Should -HaveCount 0
        Step-Second 112 (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        $script:calls | Should -Be @('Shutdown')
    }

    It 'stays on after the Keep on button, until another download has finished' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem)
        Step-Second (1..30)
        Invoke-DisplayCommand -Command 'KEEP pc' -Computers @(@{ Name = 'PC'; State = $script:state }) -Selection @{ Name = 'PC' } -Source 'Display Test' -RuleEngine $engine
        Step-Second (31..200)
        $script:calls | Should -HaveCount 0
        $script:state.Notices | Should -HaveCount 0
        Step-Second 201 (Get-TestItem -Id 'b')
        Step-Second (202..262) (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        $script:calls | Should -Be @('Shutdown')
    }

    It 'does nothing after the last download was cancelled with the button' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem -Done 1020MB)
        Send-RuleCommand -Engine $engine -ComputerName 'PC' -Action Cancel -Key 'Bits|a'
        Step-Second (1..100) @()
        $script:calls | Should -HaveCount 0
    }

    It 'still turns it off when the cancel failed and the download finished' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        $item = Get-TestItem -Done 1020MB
        Step-Second 0 $item
        $adapter = @{ Name = 'Bits'; Supports = @('Cancel'); Cancel = { throw 'Access is denied' } }
        $computer = @{ Name = 'PC'; Adapters = @($adapter); State = @{ Status = 'downloading'; Focus = $item; Actions = @('Cancel') } }
        Invoke-DisplayCommand -Command 'CANCEL a' -Computers @($computer) -Selection @{ Name = 'PC' } -Source 'Display Test' -RuleEngine $engine
        Step-Second (1..61) @()
        $script:calls | Should -Be @('Shutdown')
    }

    It 'with OnFailure <OnFailure> turns it off <Times> times after a failed download' -ForEach @(
        @{ OnFailure = 'StayOn'; Times = 0 }
        @{ OnFailure = 'Shutdown'; Times = 1 }
    ) {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0; OnFailure = $OnFailure }
        Step-Second 0 (Get-TestItem), (Get-TestItem -Id 'b')
        Step-Second (1..200) (Get-TestItem -Status 'Failed'), (Get-TestItem -Id 'b' -Status 'Done' -Done 1GB)
        $script:calls | Should -HaveCount $Times
    }

    It 'waits for the end of a game' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem)
        Step-Second (1..100) -Activity @{ Game = 't6zm' }
        $script:state.Notices | Should -Be 'Shuts down when t6zm is closed'
        Step-Second (101..161)
        $script:calls | Should -Be @('Shutdown')
    }

    It 'tries again after a minute with a new countdown when Windows refuses, and logs that once' {
        $script:refuse = $true
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem)
        Step-Second (1..120)
        $script:calls | Should -HaveCount 1
        Step-Second (121..181)
        $script:calls | Should -HaveCount 2
        [regex]::Matches((Get-TestLog), 'Action failed: refused') | Should -HaveCount 1
    }

    It 'only logs it in a dry run, and lets nobody wait for it' {
        $engine = New-TestEngine @{ DiskQuietMinutes = 0 }
        Step-Second 0 (Get-TestItem) -DryRun
        Step-Second (1..200) -DryRun
        $script:calls | Should -HaveCount 0
        [regex]::Matches((Get-TestLog), 'Dry run, would run Action') | Should -HaveCount 1
    }

    It 'lets this PC wait from the first second that another one is done, without a countdown before that' {
        $steam = @{ Name = 'Steam'; Supports = @() }
        $rules = @{ ShutdownWhenDone = Get-TestSetting @{ DiskQuietMinutes = 0 } }
        $queue = [System.Collections.Generic.Queue[object]]::new()
        $engine = New-RuleEngine -Computers @(
            @{ Name = 'Central-PC'; IsCentral = $true; Rules = $rules }
            @{ Name = 'PC-A'; IsCentral = $false; Rules = $rules }
        ) -Targets @(@{ Name = 'Central-PC'; Adapters = @($bits, $steam) }, @{ Name = 'PC-A'; Adapters = @($bits); ActionQueue = $queue })
        $finished = Get-TestItem -Status 'Done' -Done 1GB
        foreach ($second in 0..20) {
            $now = $start.AddSeconds($second)
            $items = @{ 'Central-PC' = if ($second -eq 0) { Get-TestItem } else { $finished }; 'PC-A' = if ($second -lt 10) { Get-TestItem } else { $finished } }
            $computers = foreach ($name in 'Central-PC', 'PC-A') {
                @{ Name = $name; State = @{ Status = 'done'; Items = @($items[$name]); Unread = @(); DiskMBps = 0.1; NetMbps = 0.1; SpeedsRead = $true; Activity = @{}; SignedIn = @{ Users = @(); Time = $now } } }
            }
            Invoke-RuleRound -Engine $engine -Computers $computers -Now $now -WarningAction SilentlyContinue
        }
        $computers[0].State.Notices | Should -Be 'Shuts down when PC-A is done'
        Get-TestLog | Should -Match '\[Rule ShutdownWhenDone on PC-A\] Countdown of 60 seconds started'
        Get-TestLog | Should -Not -Match '\[Rule ShutdownWhenDone\] Countdown'
    }

    Context 'another PC' {
        It 'does not send it when a new download starts at the last moment' {
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..61)
            $script:target.Items = @(Get-TestItem -Status 'Done')
            & $script:queue.Peek().Blocker | Should -BeNullOrEmpty
            $script:target.Items = @((Get-TestItem -Status 'Done'), (Get-TestItem -Id 'b'))
            & $script:queue.Peek().Blocker | Should -Be 'a new download started'
        }

        It 'goes to sleep with Warn only after everyone got the message (<Shown>)' -ForEach @(
            @{ Shown = 'Done'; After = 'Sleep' }
            @{ Shown = 'Failed'; After = 'Message' }
            @{ Shown = 'Maybe'; After = 'Message' }
        ) {
            $script:users = @('tom')
            $engine = New-TestEngine @{ Action = 'Sleep'; DiskQuietMinutes = 0; WhenSignedIn = 'Warn' } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second 1
            & $script:queue.Dequeue().OnEnd $Shown
            # Without the message a new countdown starts a minute later
            Step-Second (2..125)
            $script:queue.Action | Should -Be $After
        }

        It 'sends one shutdown when nobody is signed in' {
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..200)
            $script:queue | Should -HaveCount 1
            $action = $script:queue.Dequeue()
            $action.Action | Should -Be 'Shutdown'
            & $action.OnEnd 'Done'
            $script:target.TurnedOff | Should -Not -BeNullOrEmpty
            Step-Second (201..400)
            $script:queue | Should -HaveCount 0
            $script:calls | Should -HaveCount 0
        }

        It 'waits with Skip until the user signs out' {
            $script:users = @('tom')
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..500)
            $script:state.Notices | Should -Be 'Shuts down when tom signs out'
            $script:queue | Should -HaveCount 0
            $script:users = @()
            Step-Second (501..561)
            $script:queue.Action | Should -Be 'Shutdown'
        }

        It 'stops with Skip when someone signs in during the countdown' {
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..59)
            $script:users = @('tom')
            Step-Second (60..100)
            $script:queue | Should -HaveCount 0
        }

        It 'sends with Warn a message first, and closes everything after the countdown' {
            $script:users = @('tom')
            $engine = New-TestEngine @{ DiskQuietMinutes = 0; WhenSignedIn = 'Warn' } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second 1
            $message = $script:queue.Dequeue()
            $message.Action | Should -Be 'Message'
            $message.Seconds | Should -Be 60
            $message.Message | Should -Match 'shuts down in 60 seconds, and work that isn''t saved will be lost'
            & $message.OnEnd 'Done'
            Step-Second (2..61)
            $script:queue.Action | Should -Be 'ForceShutdown'
        }

        It 'never closes everything for someone who <What>' -ForEach @(
            @{ What = 'did not get the message'; Before = @('tom'); After = @('tom'); Shown = 'Failed' }
            @{ What = 'maybe did not get it, because the connection broke'; Before = @('tom'); After = @('tom'); Shown = 'Maybe' }
            @{ What = 'signs in after the message'; Before = @('tom'); After = @('ann', 'tom'); Shown = 'Done' }
            @{ What = 'signs in when nobody was there'; Before = @(); After = @('ann'); Shown = 'Failed' }
        ) {
            $script:users = $Before
            $engine = New-TestEngine @{ DiskQuietMinutes = 0; WhenSignedIn = 'Warn' } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..30)
            if ($Before) { & $script:queue.Dequeue().OnEnd $Shown }
            $script:users = $After
            Step-Second (31..61)
            # Windows refuses this one while someone is signed in
            $script:queue.Action | Should -Be 'Shutdown'
        }

        It 'drops a shutdown that was not sent yet after the Keep on button, but no other action' {
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            Step-Second (1..61)
            $script:queue.Enqueue(@{ Action = 'Pause'; Source = 'Adapter Bits on PC'; Started = $false })
            $script:queue | Should -HaveCount 2
            Send-RuleCommand -Engine $engine -ComputerName 'PC' -Action KeepOn
            $script:queue.Action | Should -Be 'Pause'
            Step-Second (62..200)
            $script:queue | Should -HaveCount 1
        }

        It 'tries again with a new countdown when it was refused' {
            $engine = New-TestEngine @{ DiskQuietMinutes = 0 } -Remote
            Step-Second 0 (Get-TestItem)
            # Until the answer is there, it isn't asked again
            Step-Second (1..70)
            $script:queue | Should -HaveCount 1
            & $script:queue.Dequeue().OnEnd 'Failed'
            $script:target.TurnedOff | Should -BeNullOrEmpty
            # The rounds of the test are in the future, so the minute is over
            $start = [datetime]::UtcNow.AddSeconds(120)
            Step-Second (0..59) | Should -BeNullOrEmpty
            $script:queue | Should -HaveCount 0
            Step-Second (60..61)
            $script:queue.Action | Should -Be 'Shutdown'
        }

        It 'is made without a queue as an error' {
            { New-ShutdownWhenDoneRule -Settings (Get-TestSetting) -Adapters @() -Target @{} -ComputerName 'PC-A' } | Should -Throw '*no connection to PC-A*'
        }
    }
}
