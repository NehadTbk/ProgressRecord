[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    $moduleFolder = "$PSScriptRoot\..\src\ProgressRecord"
    Get-ChildItem -Path "$moduleFolder\Private" -Filter *.ps1 -Recurse | ForEach-Object { . $_.FullName }

    $steamStarted = 1000000

    # One game, like Get-SteamDownloadInfo returns it. 1042 is what Steam has while it downloads
    function Get-TestApp {
        param(
            [string]$Id = '10', [string]$Name = 'Game', [int]$Flags = 1042, [int]$Result = 0,
            [long]$Total = 1000, [long]$Staged = 0, [long]$Updated = 0, [long]$Changed = 1
        )
        [pscustomobject]@{
            AppId = $Id; Readable = $true; Name = $Name; StateFlags = $Flags; UpdateResult = $Result
            BytesToStage = $Total; BytesStaged = $Staged; Updated = $Updated; Changed = $Changed
        }
    }

    # One read of Steam, a second after the one before, turned into items
    function Read-TestSteam {
        param([object[]]$Apps = @(), [long]$Written = 0, [object]$Started = $steamStarted)
        $script:now = $script:now.AddSeconds(1)
        $info = [pscustomobject]@{ Installed = $true; ProcessStarted = $Started; Written = $Written; Apps = $Apps }
        ConvertTo-SteamProgressItem -Info $info -Memory $memory -Now $script:now
    }
}

Describe 'ConvertTo-SteamProgressItem' {
    BeforeEach {
        $script:now = [datetime]'2026-12-26T12:00:00'
        $memory = @{}
    }

    Context 'a normal download' {
        It 'adds what steam.exe writes between two reads' {
            $null = Read-TestSteam -Written 5000
            $null = Read-TestSteam -Apps (Get-TestApp) -Written 5000
            $item = Read-TestSteam -Apps (Get-TestApp) -Written 5250
            $item.Id | Should -Be '10'
            $item.Source | Should -Be 'Steam'
            $item.Name | Should -Be 'Game'
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 250
            $item.BytesTotal | Should -Be 1000
            $item.Speed | Should -Be 250
            $item.IsDone | Should -BeFalse
        }

        It 'never goes over the total' {
            $null = Read-TestSteam
            $null = Read-TestSteam -Apps (Get-TestApp)
            (Read-TestSteam -Apps (Get-TestApp) -Written 1200).BytesDone | Should -Be 1000
        }

        It 'follows the number in the file when that is higher' {
            $null = Read-TestSteam
            $null = Read-TestSteam -Apps (Get-TestApp)
            (Read-TestSteam -Apps (Get-TestApp -Staged 600) -Written 100).BytesDone | Should -Be 600
        }

        It 'shows it as done once it is installed, also when the game runs (<_>)' -ForEach 4, 68, 8196 {
            $null = Read-TestSteam -Apps (Get-TestApp)
            $item = Read-TestSteam -Apps (Get-TestApp -Flags $_ -Staged 1000 -Updated ($steamStarted + 50)) -Written 990
            $item.Status | Should -Be 'Done'
            $item.IsDone | Should -BeTrue
            $item.BytesDone | Should -Be 1000
        }

        It 'does not show a game that was finished before the agent started' {
            Read-TestSteam -Apps (Get-TestApp -Flags 4 -Staged 1000 -Updated ($steamStarted + 50)) | Should -BeNullOrEmpty
        }

        It 'starts at 0 again when a finished game gets another update' {
            $null = Read-TestSteam -Apps (Get-TestApp)
            $null = Read-TestSteam -Apps (Get-TestApp -Flags 4 -Staged 1000) -Written 1000
            $item = Read-TestSteam -Apps (Get-TestApp -Flags 1030 -Total 500) -Written 1000
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 0
            $item.BytesTotal | Should -Be 500
        }

        It 'forgets a download that was cancelled' {
            $null = Read-TestSteam -Apps (Get-TestApp)
            Read-TestSteam | Should -BeNullOrEmpty
            $memory.Apps.Count | Should -Be 0
        }

        It 'uses the number of the game when it has no name' {
            (Read-TestSteam -Apps (Get-TestApp -Name '')).Name | Should -Be 'Steam app 10'
        }
    }

    Context 'what is not a download' {
        It 'leaves out a game with only an update waiting' {
            Read-TestSteam -Apps (Get-TestApp -Flags 6) | Should -BeNullOrEmpty
        }

        It 'leaves out a shared game without a size, its bytes are in the other game' {
            $items = @(Read-TestSteam -Apps (Get-TestApp -Id '1' -Flags 1094 -Total 0), (Get-TestApp -Id '2'))
            $items.Id | Should -Be @('2')
        }
    }

    Context 'pause' {
        It 'shows it as paused, with the number Steam saved' {
            $null = Read-TestSteam
            $null = Read-TestSteam -Apps (Get-TestApp)
            $null = Read-TestSteam -Apps (Get-TestApp) -Written 410
            $item = Read-TestSteam -Apps (Get-TestApp -Result 4 -Staged 400) -Written 415
            $item.Status | Should -Be 'Paused'
            $item.BytesDone | Should -Be 400
            $item.Speed | Should -Be 0
        }

        It 'goes on counting from there after a resume' {
            $null = Read-TestSteam -Apps (Get-TestApp -Result 4 -Staged 400) -Written 9000
            $null = Read-TestSteam -Apps (Get-TestApp -Staged 400) -Written 9000
            $item = Read-TestSteam -Apps (Get-TestApp -Staged 400) -Written 9100
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 500
        }

        It 'shows it as paused when Steam is closed, and goes on when Steam is back' {
            $null = Read-TestSteam
            $null = Read-TestSteam -Apps (Get-TestApp)
            $null = Read-TestSteam -Apps (Get-TestApp) -Written 300
            $item = Read-TestSteam -Apps (Get-TestApp -Staged 200) -Started $null
            $item.Status | Should -Be 'Paused'
            $item.BytesDone | Should -Be 300

            # The new steam.exe already wrote 50 before the first read, that is not counted
            $null = Read-TestSteam -Apps (Get-TestApp -Staged 300) -Written 50 -Started ($steamStarted + 500)
            (Read-TestSteam -Apps (Get-TestApp -Staged 300) -Written 80 -Started ($steamStarted + 500)).BytesDone | Should -Be 330
        }
    }

    Context 'the agent starts halfway' {
        It 'uses everything steam.exe has written since it started' {
            $item = Read-TestSteam -Apps (Get-TestApp -Staged 100) -Written 450
            $item.BytesDone | Should -Be 450
            $item.Speed | Should -Be 0
        }

        It 'uses the number Steam saved when another game was updated since Steam started' {
            $other = Get-TestApp -Id '2' -Flags 4 -Staged 1000 -Updated ($steamStarted + 50)
            (Read-TestSteam -Apps (Get-TestApp -Staged 100), $other -Written 1450).BytesDone | Should -Be 100
        }

        It 'uses the number Steam saved when another download is waiting' {
            $other = Get-TestApp -Id '2' -Result 4 -Staged 300
            $items = Read-TestSteam -Apps (Get-TestApp -Staged 100), $other -Written 1450
            ($items | Where-Object Id -EQ '10').BytesDone | Should -Be 100
        }

        It 'uses the number Steam saved when steam.exe has written more than the total' {
            (Read-TestSteam -Apps (Get-TestApp -Staged 100) -Written 9000).BytesDone | Should -Be 100
        }

        It 'does not mind the shared part of the same game' {
            $part = Get-TestApp -Id '228980' -Flags 1030 -Total 50
            (Read-TestSteam -Apps (Get-TestApp -Staged 100), $part -Written 450).BytesDone | Should -Be 450
        }

        It 'does not mind a game that was updated before Steam started' {
            $other = Get-TestApp -Id '2' -Flags 4 -Staged 1000 -Updated ($steamStarted - 50)
            (Read-TestSteam -Apps (Get-TestApp -Staged 100), $other -Written 450).BytesDone | Should -Be 450
        }
    }

    Context 'more than one download' {
        It 'only counts for the one Steam changed last, the other one waits' {
            $first = Get-TestApp -Id '1' -Staged 100 -Changed 10
            $second = Get-TestApp -Id '2' -Staged 200 -Changed 20
            $null = Read-TestSteam -Apps $first, $second
            $items = Read-TestSteam -Apps $first, $second -Written 50
            $items[0].Status | Should -Be 'Waiting'
            $items[0].BytesDone | Should -Be 100
            $items[1].Status | Should -Be 'Downloading'
            $items[1].BytesDone | Should -Be 250
        }

        It 'keeps counting for the running one when another game is added after it' {
            $runs = Get-TestApp -Id '1' -Changed 10
            $null = Read-TestSteam -Apps $runs
            $added = Get-TestApp -Id '2' -Changed 20
            $null = Read-TestSteam -Apps $runs, $added -Written 100
            $items = Read-TestSteam -Apps $runs, $added -Written 300
            $items.Status | Should -Be @('Downloading', 'Waiting')
            $items.BytesDone | Should -Be @(300, 0)
        }

        It 'goes to the other one when that is moved to the front, and back when it is done' {
            # Steam gives the first one the same reason as a pause
            $first = Get-TestApp -Id '1' -Changed 10
            $null = Read-TestSteam -Apps $first
            $null = Read-TestSteam -Apps $first -Written 300
            $stopped = Get-TestApp -Id '1' -Result 4 -Staged 300 -Changed 20
            $second = Get-TestApp -Id '2' -Changed 20
            $null = Read-TestSteam -Apps $stopped, $second -Written 300
            $items = Read-TestSteam -Apps $stopped, $second -Written 700
            $items.Status | Should -Be @('Paused', 'Downloading')
            $items.BytesDone | Should -Be @(300, 400)

            $done = Get-TestApp -Id '2' -Flags 4 -Staged 1000 -Updated ($steamStarted + 50) -Changed 30
            $resumed = Get-TestApp -Id '1' -Staged 300 -Changed 30
            $null = Read-TestSteam -Apps $resumed, $done -Written 1300
            $items = Read-TestSteam -Apps $resumed, $done -Written 1350
            $items.Status | Should -Be @('Downloading', 'Done')
            $items[0].BytesDone | Should -Be 350
        }

        It 'leaves out shared parts that download with a game (app <Id>, flags <Flags>)' -ForEach @(
            @{ Id = '228980'; Flags = 1030 }
            @{ Id = '7'; Flags = 1094 }
        ) {
            # The part is written first, so it can be alone for one read
            $part = Get-TestApp -Id $Id -Flags $Flags -Total 50 -Changed 20
            $game = Get-TestApp -Id '1' -Changed 20
            $null = Read-TestSteam -Apps $part
            $null = Read-TestSteam -Apps $part, $game
            $items = @(Read-TestSteam -Apps $part, $game -Written 400)
            $items.Id | Should -Be @('1')
            $items.BytesDone | Should -Be 400
            $partDone = Get-TestApp -Id $Id -Flags 4 -Total 50 -Staged 50 -Updated ($steamStarted + 9)
            @(Read-TestSteam -Apps $partDone, $game -Written 500).Id | Should -Be @('1')
        }

        It 'shows the shared part when it is updated alone' {
            (Read-TestSteam -Apps (Get-TestApp -Id '228980' -Flags 1030)).Status | Should -Be 'Downloading'
        }

        It 'does not count for a paused one that Steam changed last' {
            $runs = Get-TestApp -Id '1' -Changed 10
            $paused = Get-TestApp -Id '2' -Result 4 -Staged 200 -Changed 20
            $null = Read-TestSteam -Apps $runs, $paused
            $items = Read-TestSteam -Apps $runs, $paused -Written 50
            $items.Status | Should -Be @('Downloading', 'Paused')
            $items.BytesDone | Should -Be @(50, 200)
        }
    }

    It 'shows reason <Result> of Steam as <Status>' -ForEach @(
        @{ Result = 2; Status = 'Paused' }
        @{ Result = 6; Status = 'Waiting' }
        @{ Result = 11; Status = 'Failed' }
        @{ Result = 99; Status = 'Failed' }
    ) {
        (Read-TestSteam -Apps (Get-TestApp -Result $Result)).Status | Should -Be $Status
    }

    It 'keeps a download when its file cannot be read for a moment' {
        $null = Read-TestSteam
        $null = Read-TestSteam -Apps (Get-TestApp)
        $busy = Get-TestApp -Name '' -Flags 0 -Total 0
        $busy.Readable = $false
        $item = Read-TestSteam -Apps $busy -Written 100
        $item.Name | Should -Be 'Game'
        $item.BytesDone | Should -Be 100
        (Read-TestSteam -Apps (Get-TestApp) -Written 150).BytesDone | Should -Be 150
    }
}

Describe 'Get-SteamDownloadInfo' {
    BeforeAll {
        # The start of a real appmanifest file, with a value of a depot that has the same name
        function Add-TestManifest {
            param([string]$Library, [string]$Id = '10', [int]$Flags = 1042, [long]$Updated = 0, [string]$Name = 'Game')
            $null = New-Item -Path "$Library\steamapps" -ItemType Directory -Force
            $lines = '"AppState"', '{', "`t`"appid`"`t`t`"$Id`"", "`t`"name`"`t`t`"$Name`"",
            "`t`"StateFlags`"`t`t`"$Flags`"", "`t`"lastupdated`"`t`t`"$Updated`"", "`t`"UpdateResult`"`t`t`"4`"",
            "`t`"BytesToDownload`"`t`t`"11`"", "`t`"BytesDownloaded`"`t`t`"12`"",
            "`t`"BytesToStage`"`t`t`"5000000000`"", "`t`"BytesStaged`"`t`t`"3000000000`"",
            "`t`"InstalledDepots`"", "`t{", "`t`t`"name`"`t`t`"Wrong`"", "`t}", '}'
            Set-Content -Path "$Library\steamapps\appmanifest_$Id.acf" -Value $lines
        }
    }

    BeforeEach {
        $steam = Join-Path $TestDrive ([guid]::NewGuid())
        $null = New-Item -Path "$steam\steamapps" -ItemType Directory
        $started = (Get-Date).AddHours(-2)
        $script:steamFolder = $steam
        $script:steamProcess = [pscustomobject]@{ CreationDate = $started; WriteTransferCount = [uint64]123456 }
        Mock Get-ItemProperty { [pscustomobject]@{ InstallPath = $script:steamFolder } }
        Mock Get-CimInstance { $script:steamProcess }
        $startedSeconds = ([DateTimeOffset]$started).ToUnixTimeSeconds()
    }

    It 'says so when Steam is not installed' {
        Mock Get-ItemProperty { }
        $info = Get-SteamDownloadInfo
        $info.Installed | Should -BeFalse
        @($info.Apps) | Should -HaveCount 0
        Should -Invoke Get-CimInstance -Times 0 -Exactly
    }

    It 'says so when only the registry key is left' {
        $script:steamFolder = Join-Path $TestDrive 'gone'
        (Get-SteamDownloadInfo).Installed | Should -BeFalse
    }

    It 'reads a download and what steam.exe has written' {
        Add-TestManifest -Library $steam
        $info = Get-SteamDownloadInfo
        $info.Installed | Should -BeTrue
        $info.ProcessStarted | Should -Be $startedSeconds
        $info.Written | Should -Be 123456
        $app = $info.Apps[0]
        $app.AppId | Should -Be '10'
        $app.Readable | Should -BeTrue
        $app.Name | Should -Be 'Game'
        $app.StateFlags | Should -Be 1042
        $app.UpdateResult | Should -Be 4
        $app.BytesToStage | Should -Be 5000000000
        $app.BytesStaged | Should -Be 3000000000
        $app.Drive | Should -Be (Split-Path -Path $steam -Qualifier)
    }

    It 'has no process when Steam is closed' {
        $script:steamProcess = $null
        Add-TestManifest -Library $steam
        $info = Get-SteamDownloadInfo
        $info.ProcessStarted | Should -BeNullOrEmpty
        $info.Apps | Should -HaveCount 1
    }

    It 'only returns games that download or were updated since Steam started' {
        Add-TestManifest -Library $steam -Id '1'
        Add-TestManifest -Library $steam -Id '2' -Flags 4 -Updated ([DateTimeOffset]::UtcNow.AddDays(-9).ToUnixTimeSeconds())
        Add-TestManifest -Library $steam -Id '3' -Flags 4 -Updated ($startedSeconds + 60)
        (Get-SteamDownloadInfo).Apps.AppId | Sort-Object | Should -Be @('1', '3')
    }

    It 'reads the other libraries too, each one once, and skips a drive that is gone' {
        $second = Join-Path $TestDrive ([guid]::NewGuid())
        Add-TestManifest -Library $steam -Id '1'
        Add-TestManifest -Library $second -Id '2'
        $paths = $steam, $second, 'Q:\Not here' | ForEach-Object { "`t`t`"path`"`t`t`"$($_ -replace '\\', '\\')`"" }
        Set-Content -Path "$steam\steamapps\libraryfolders.vdf" -Value (@('"libraryfolders"', '{') + $paths + '}')
        (Get-SteamDownloadInfo).Apps.AppId | Sort-Object | Should -Be @('1', '2')
    }

    It 'reads quotes and letters with accents in a name' {
        $accent = [char]0xE9
        Add-TestManifest -Library $steam -Name "Pok$($accent)mon \`"Red\`""
        (Get-SteamDownloadInfo).Apps[0].Name | Should -Be "Pok$($accent)mon `"Red`""
    }

    It 'marks a file that is locked or still empty as not readable' {
        Add-TestManifest -Library $steam -Id '1'
        Set-Content -Path "$steam\steamapps\appmanifest_2.acf" -Value ''
        $lock = [IO.File]::Open("$steam\steamapps\appmanifest_1.acf", 'Open', 'ReadWrite', 'None')
        try { $apps = (Get-SteamDownloadInfo).Apps }
        finally { $lock.Dispose() }
        $apps | Should -HaveCount 2
        $apps.Readable | Should -Be @($false, $false)
    }

    It 'can read a file that Steam has open for writing' {
        Add-TestManifest -Library $steam
        $writer = [IO.File]::Open("$steam\steamapps\appmanifest_10.acf", 'Open', 'Write', 'ReadWrite')
        try { (Get-SteamDownloadInfo).Apps[0].Readable | Should -BeTrue }
        finally { $writer.Dispose() }
    }
}

Describe 'New-SteamAdapter' {
    BeforeEach {
        $script:ProgressRecordLogFolder = Join-Path $TestDrive ([guid]::NewGuid())
        $script:steamInfo = [pscustomobject]@{
            Installed = $true; ProcessStarted = $steamStarted; Written = 0; Apps = @(Get-TestApp)
        }
        # The adapter keeps the function itself, so a Mock would not be used
        function Get-SteamDownloadInfo { $script:steamInfo }
    }

    It 'follows the contract and has no buttons' {
        $adapter = New-SteamAdapter
        Test-AdapterContract -Adapter $adapter | Should -BeTrue
        $adapter.Supports | Should -HaveCount 0
    }

    It 'remembers the reads before, and each adapter has its own memory' {
        $first = New-SteamAdapter
        $null = & $first.GetProgress
        $script:steamInfo.Written = 400
        (& $first.GetProgress).BytesDone | Should -Be 400
        $script:steamInfo.Written = 500
        $script:steamInfo.Apps = @((Get-TestApp), (Get-TestApp -Id '2' -Result 4))
        (& (New-SteamAdapter).GetProgress)[0].BytesDone | Should -Be 0
        (& $first.GetProgress)[0].BytesDone | Should -Be 500
    }

    It 'gives nothing on a PC without Steam, and logs that once' {
        $script:steamInfo = [pscustomobject]@{ Installed = $false; ProcessStarted = $null; Written = 0; Apps = @() }
        $adapter = New-SteamAdapter
        & $adapter.GetProgress | Should -BeNullOrEmpty
        & $adapter.GetProgress | Should -BeNullOrEmpty
        $log = Get-ChildItem -Path $script:ProgressRecordLogFolder -Filter *.log | Get-Content -Raw
        [regex]::Matches($log, 'Steam is not installed') | Should -HaveCount 1
    }
}
