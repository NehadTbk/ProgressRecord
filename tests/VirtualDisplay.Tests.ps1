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
        $line | ConvertTo-Json -Compress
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
