[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '',
    Justification = 'Pester shares variables from BeforeEach with the It blocks')]
param()

BeforeAll {
    . "$PSScriptRoot\..\src\ProgressRecord\Private\Computers\Get-ProgressRecordComputer.ps1"

    $examplePath = "$PSScriptRoot\..\config\settings.example.json"
}

Describe 'Get-ProgressRecordComputer' {
    BeforeEach {
        # The example config: Central-PC in Central, PR-VM01 in Classroom
        $config = Get-Content -Path $examplePath -Raw | ConvertFrom-Json
    }

    It 'returns every PC of the config with its name and group' {
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers | Should -HaveCount 2
        $computers.Name | Should -Be @('Central-PC', 'PR-VM01')
        $computers.Group | Should -Be @('Central', 'Classroom')
    }

    It 'gives every PC the rules of its own group' {
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers[0].Rules.ShutdownWhenDone.Enabled | Should -BeFalse
        $computers[0].Rules.PauseOnGameOrCall.Enabled | Should -BeTrue
        $computers[1].Rules.ShutdownWhenDone.Enabled | Should -BeTrue
        $computers[1].Rules.PauseOnGameOrCall.Enabled | Should -BeFalse
    }

    It 'gives two PCs in the same group the same rules' {
        $config.Computers += [pscustomobject]@{ Name = 'PR-VM02'; Group = 'Classroom' }
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers[2].Name | Should -Be 'PR-VM02'
        $computers[2].Rules | Should -Be $computers[1].Rules
    }

    It 'puts the central PC first and keeps the order of the others' {
        $config.Computers = @(
            [pscustomobject]@{ Name = 'PC-C'; Group = 'Classroom' }
            [pscustomobject]@{ Name = 'PC-A'; Group = 'Classroom'; IsCentral = $false }
            [pscustomobject]@{ Name = 'Central-PC'; Group = 'Central'; IsCentral = $true }
            [pscustomobject]@{ Name = 'PC-B'; Group = 'Classroom' }
        )
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers.Name | Should -Be @('Central-PC', 'PC-C', 'PC-A', 'PC-B')
    }

    It 'counts a PC without IsCentral as not central' {
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers[0].IsCentral | Should -BeTrue
        $computers[1].IsCentral | Should -BeOfType [bool]
        $computers[1].IsCentral | Should -BeFalse
    }

    It 'uses the local interval for the central PC and the remote one for the others' {
        $config.Agent.LocalIntervalSeconds = 2
        $config.Agent.RemoteIntervalSeconds = 5
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers[0].IntervalSeconds | Should -Be 2
        $computers[1].IntervalSeconds | Should -Be 5
    }

    It 'works with only the central PC' {
        $config.Computers = @($config.Computers[0])
        $computers = @(Get-ProgressRecordComputer -Config $config)
        $computers | Should -HaveCount 1
        $computers[0].Name | Should -Be 'Central-PC'
    }
}
