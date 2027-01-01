[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    . "$PSScriptRoot\..\src\ProgressRecord\Private\Display\Get-VirtualDisplayView.ps1"

    # A line like ConvertTo-ProgressRecordLine builds, with one value changed per test
    function Get-TestLine {
        param([hashtable]$Change = @{})
        $line = [ordered]@{
            net = 149.6; peak = 149.8; disk = 1.7; dlDone = 125.2; dlTotal = 1024.0; install = -1; eta = 51
            status = 'downloading'; name = 'PR-test'; id = 'job1'; actions = @('Pause', 'Cancel'); dryRun = $false
        }
        foreach ($key in $Change.Keys) { $line[$key] = $Change[$key] }
        $line | ConvertTo-Json -Compress -Depth 3
    }
}

Describe 'Get-VirtualDisplayView' {
    It 'shows the speeds' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine)
        $view.Valid | Should -BeTrue
        $view.NetText | Should -Be '149.6 Mbps'
        $view.PeakText | Should -Be 'Peak 149.8 Mbps'
        $view.DiskText | Should -Be 'Disk 1.7 MB/s'
        $view.NetMbps | Should -Be 149.6
    }

    It 'shows the download in MB and GB with its bar' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine)
        $view.DownloadText | Should -Be '125 MB of 1.0 GB'
        $view.DownloadPercent | Should -Be 12
        $view.Name | Should -Be 'PR-test'
        $view.StatusText | Should -Be 'Downloading'
    }

    It 'shows an unknown total' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ dlTotal = -1 })
        $view.DownloadText | Should -Be '125 MB of unknown'
        $view.DownloadPercent | Should -Be -1
    }

    It 'shows the install bar only when the install progress is known' {
        (Get-VirtualDisplayView -Line (Get-TestLine)).InstallText | Should -Be 'Install unknown'
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ install = 30 })
        $view.InstallText | Should -Be 'Install 30 %'
        $view.InstallPercent | Should -Be 30
    }

    It 'shows the time left in minutes and hours' {
        (Get-VirtualDisplayView -Line (Get-TestLine)).EtaText | Should -Be '0:51 left'
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ eta = 3725 })).EtaText | Should -Be '1:02:05 left'
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ eta = -1 })).EtaText | Should -Be 'Time left unknown'
    }

    It 'shows the notice, in the details and in the overview' {
        $rows = @(@{ name = 'PC-A'; status = 'idle'; net = 0; notice = 'Low disk space on C: 4.2 GB free' }, @{ name = 'PC-B'; status = 'idle'; net = 0; notice = '' })
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ notice = 'Low disk space on D: 1.0 GB free'; pcs = $rows })
        $view.NoticeText | Should -Be 'Low disk space on D: 1.0 GB free'
        $view.Computers.NoticeText | Should -Be @('Low disk space on C: 4.2 GB free', '')
        (Get-VirtualDisplayView -Line (Get-TestLine)).NoticeText | Should -BeExactly ''
    }

    It 'shows which groups are ready' {
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ ready = 'Office ready' })).ReadyText | Should -BeExactly 'Office ready'
        (Get-VirtualDisplayView -Line (Get-TestLine)).ReadyText | Should -BeExactly ''
    }

    It 'shows the Keep on button only during a countdown' {
        $rows = @(@{ name = 'PC-A'; status = 'done'; net = 0; countdown = 0 }, @{ name = 'PC-B'; status = 'done'; net = 0; countdown = -1 })
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ countdown = 45; pcs = $rows })
        $view.ShowKeepOn | Should -BeTrue
        $view.Computers.ShowKeepOn | Should -Be @($true, $false)
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ countdown = -1 })).ShowKeepOn | Should -BeFalse
        (Get-VirtualDisplayView -Line (Get-TestLine)).ShowKeepOn | Should -BeFalse
    }

    It 'counts the total hours for a time over a day' {
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ eta = 90061 })).EtaText | Should -Be '25:01:01 left'
    }

    It 'keeps the id of the download for the buttons' {
        (Get-VirtualDisplayView -Line (Get-TestLine)).Id | Should -Not -BeNullOrEmpty
    }

    It 'shows Pause and Cancel while downloading' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine)
        $view.ShowPause | Should -BeTrue
        $view.ShowResume | Should -BeFalse
        $view.ShowCancel | Should -BeTrue
    }

    It 'shows Resume instead of Pause when paused' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ status = 'paused'; actions = @('Resume', 'Cancel') })
        $view.StatusText | Should -Be 'Paused'
        $view.ShowPause | Should -BeFalse
        $view.ShowResume | Should -BeTrue
    }

    It 'hides every button when there are no actions' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ status = 'done'; actions = @() })
        $view.ShowPause | Should -BeFalse
        $view.ShowResume | Should -BeFalse
        $view.ShowCancel | Should -BeFalse
    }

    It 'shows the DRY RUN label in a dry run' {
        (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ dryRun = $true })).DryRun | Should -BeTrue
        (Get-VirtualDisplayView -Line (Get-TestLine)).DryRun | Should -BeFalse
    }

    It 'shows no download texts while idle' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ status = 'idle'; dlDone = -1; dlTotal = -1; eta = -1; name = ''; actions = @() })
        $view.StatusText | Should -Be 'No downloads'
        $view.DownloadText | Should -BeExactly ''
        $view.InstallText | Should -BeExactly ''
        $view.EtaText | Should -BeExactly ''
    }

    It 'gives one row per PC for the overview' {
        $pcs = @(
            @{ name = 'Central-PC'; group = 'Main'; status = 'downloading'; net = 149.6; dlDone = 512.0; dlTotal = 1024.0; eta = 51 }
            @{ name = 'PC-A'; group = 'VMs'; status = 'idle'; net = 0.1; dlDone = -1; dlTotal = -1; eta = -1 }
        )
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ pc = 'Central-PC'; pcs = $pcs })
        $view.Pc | Should -Be 'Central-PC'
        $view.Computers.Name | Should -Be @('Central-PC', 'PC-A')
        $row = $view.Computers[0]
        $row.StatusText | Should -Be 'Downloading'
        $row.NetText | Should -Be '149.6 Mbps'
        $row.NetMbps | Should -Be 149.6
        $row.DownloadText | Should -Be '512 MB of 1.0 GB'
        $row.DownloadPercent | Should -Be 50
        $row.EtaText | Should -Be '0:51 left'
        $view.Computers[1].StatusText | Should -Be 'No downloads'
        $view.Computers[1].DownloadText | Should -BeExactly ''
        $view.Computers[1].EtaText | Should -BeExactly ''
    }

    It 'shows a <Status> PC with its last download but without a speed' -ForEach @(
        @{ Status = 'lost'; Text = 'Lost' }
        @{ Status = 'off'; Text = 'Turned off' }
        @{ Status = 'offline'; Text = 'Offline' }
    ) {
        $change = @{ status = $Status; net = 0; dlDone = 512.0; dlTotal = 1024.0; eta = -1; actions = @() }
        $row = @{ name = 'PC-A'; group = 'VMs' } + $change
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change ($change + @{ pc = 'PC-A'; pcs = @($row) }))
        foreach ($shown in $view, $view.Computers[0]) {
            $shown.StatusText | Should -Be $Text
            $shown.NetText | Should -Be '-'
            $shown.DownloadPercent | Should -Be 50
            $shown.EtaText | Should -BeExactly ''
        }
        $view.ShowPause | Should -BeFalse
        $view.ShowCancel | Should -BeFalse
    }

    It 'shows no download texts for a PC that never answered' {
        $view = Get-VirtualDisplayView -Line (Get-TestLine -Change @{ status = 'offline'; dlDone = -1; dlTotal = -1; eta = -1; name = ''; id = ''; actions = @() })
        $view.DownloadText | Should -BeExactly ''
        $view.InstallText | Should -BeExactly ''
    }

    It 'gives <Status> a colour that exists' -ForEach @(
        'idle', 'waiting', 'downloading', 'paused', 'done', 'failed', 'offline', 'lost' | ForEach-Object { @{ Status = $_ } }
    ) {
        $color = (Get-VirtualDisplayView -Line (Get-TestLine -Change @{ status = $Status })).StatusColor
        [System.Drawing.Color]::FromName($color).IsKnownColor | Should -BeTrue
    }

    It 'shows No data for a broken line instead of throwing' {
        $view = Get-VirtualDisplayView -Line '{"net":14'
        $view.Valid | Should -BeFalse
        $view.StatusText | Should -Be 'No data'
        $view.ShowPause | Should -BeFalse
    }

    It 'shows No data for an empty line' {
        (Get-VirtualDisplayView -Line '').StatusText | Should -Be 'No data'
    }

    It 'writes a decimal point on a Dutch Windows' {
        $oldCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = 'nl-BE'
            $view = Get-VirtualDisplayView -Line (Get-TestLine)
        }
        finally {
            [cultureinfo]::CurrentCulture = $oldCulture
        }
        $view.NetText | Should -Be '149.6 Mbps'
        $view.DownloadText | Should -Be '125 MB of 1.0 GB'
    }
}
