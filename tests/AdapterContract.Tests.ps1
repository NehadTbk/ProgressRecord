BeforeAll {
    $adapterFolder = "$PSScriptRoot\..\src\ProgressRecord\Private\Adapters"
    . "$adapterFolder\Test-AdapterContract.ps1"
    . "$adapterFolder\New-ProgressItem.ps1"

    # A full adapter that follows the contract. Each test changes one part of a copy.
    function Get-ValidAdapter {
        @{
            Name        = 'Example'
            Supports    = @('Pause', 'Resume', 'Cancel')
            GetProgress = { }
            Pause       = { }
            Resume      = { }
            Cancel      = { }
        }
    }
}

Describe 'Test-AdapterContract' {
    Context 'valid adapters' {
        It 'accepts an adapter with every part' {
            Test-AdapterContract -Adapter (Get-ValidAdapter) | Should -BeTrue
        }

        It 'accepts an adapter that only reads progress' {
            $adapter = @{ Name = 'ReadOnly'; Supports = @(); GetProgress = { } }
            Test-AdapterContract -Adapter $adapter | Should -BeTrue
        }

        It 'accepts an adapter that supports only some actions' {
            $adapter = Get-ValidAdapter
            $adapter.Supports = @('Pause', 'Resume')
            $adapter.Remove('Cancel')
            Test-AdapterContract -Adapter $adapter | Should -BeTrue
        }
    }

    Context 'IsRead' {
        It 'refuses IsRead that is not a script block' {
            $adapter = Get-ValidAdapter
            $adapter.IsRead = $true
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue | Should -BeFalse
            $warnings -join "`n" | Should -Match 'IsRead must be a script block'
        }
    }

    Context 'Close' {
        It 'accepts an adapter with a script block for Close' {
            $adapter = Get-ValidAdapter
            $adapter.Close = { }
            Test-AdapterContract -Adapter $adapter | Should -BeTrue
        }

        It 'refuses Close that is not a script block' {
            $adapter = Get-ValidAdapter
            $adapter.Close = 'Dispose'
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Close must be a script block'
        }
    }

    Context 'invalid adapters' {
        It 'refuses something that is not a hashtable' {
            Test-AdapterContract -Adapter 'Bits' -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses $null' {
            Test-AdapterContract -Adapter $null -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses an adapter without a name' {
            $adapter = Get-ValidAdapter
            $adapter.Name = ' '
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Name is missing'
        }

        It 'refuses an adapter without GetProgress' {
            $adapter = Get-ValidAdapter
            $adapter.Remove('GetProgress')
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'GetProgress must be a script block'
        }

        It 'refuses GetProgress that is not a script block' {
            $adapter = Get-ValidAdapter
            $adapter.GetProgress = 'Get-BitsTransfer'
            Test-AdapterContract -Adapter $adapter -WarningAction SilentlyContinue | Should -BeFalse
        }

        It 'refuses an adapter without Supports' {
            $adapter = Get-ValidAdapter
            $adapter.Remove('Supports')
            $adapter.Remove('Pause'); $adapter.Remove('Resume'); $adapter.Remove('Cancel')
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Supports is missing'
        }

        It 'refuses an unknown action in Supports' {
            $adapter = Get-ValidAdapter
            $adapter.Supports = @('Pause', 'Resume', 'Cancel', 'Restart')
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match "unknown action 'Restart'"
        }

        It 'refuses an action listed in Supports without a script block' {
            $adapter = Get-ValidAdapter
            $adapter.Remove('Pause')
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Pause is listed in Supports but has no script block'
        }

        It 'refuses a script block for an action that is not in Supports' {
            $adapter = Get-ValidAdapter
            $adapter.Supports = @('Pause', 'Resume')
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings -join "`n" | Should -Match 'Cancel has a script block but is not listed in Supports'
        }

        It 'reports every problem at once' {
            $adapter = @{ Supports = @('Pause') }
            Test-AdapterContract -Adapter $adapter -WarningVariable warnings -WarningAction SilentlyContinue |
                Should -BeFalse
            $warnings.Count | Should -Be 3
        }
    }
}

Describe 'New-ProgressItem' {
    Context 'required fields' {
        It 'builds an item with only the required fields' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 100 -Speed 10 -IsDone $false
            $item.Status | Should -Be 'Downloading'
            $item.BytesDone | Should -Be 100
            $item.Speed | Should -Be 10
            $item.IsDone | Should -BeFalse
            $item.BytesTotal | Should -BeNullOrEmpty
            $item.Percent | Should -BeNullOrEmpty
        }

        It 'marks the item with its type name' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Done -BytesDone 100 -Speed 0 -IsDone $true
            $item.PSObject.TypeNames | Should -Contain 'ProgressRecord.ProgressItem'
        }

        It 'keeps the id and the source' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false
            $item.Id | Should -Be 'job1'
            $item.Source | Should -Be 'Test'
        }

        It 'refuses an empty id' {
            { New-ProgressItem -Id '' -Source 'Test' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false } | Should -Throw
        }

        It 'refuses an empty source' {
            { New-ProgressItem -Id 'job1' -Source '' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false } | Should -Throw
        }

        It 'refuses an unknown status' {
            { New-ProgressItem -Id 'job1' -Source 'Test' -Status Busy -BytesDone 0 -Speed 0 -IsDone $false } | Should -Throw
        }

        It 'refuses negative bytes' {
            { New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone -1 -Speed 0 -IsDone $false } | Should -Throw
        }

        It 'refuses a negative speed' {
            { New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 0 -Speed -5 -IsDone $false } | Should -Throw
        }
    }

    Context 'optional fields' {
        It 'works out the percentage from BytesTotal' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 25 -Speed 1 -IsDone $false -BytesTotal 200
            $item.Percent | Should -Be 12.5
        }

        It 'keeps a given percentage' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 25 -Speed 1 -IsDone $false -BytesTotal 200 -Percent 40
            $item.Percent | Should -Be 40
        }

        It 'never goes above 100 percent' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Done -BytesDone 210 -Speed 0 -IsDone $true -BytesTotal 200
            $item.Percent | Should -Be 100
        }

        It 'leaves the percentage empty when the total is 0' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Waiting -BytesDone 0 -Speed 0 -IsDone $false -BytesTotal 0
            $item.Percent | Should -BeNullOrEmpty
        }

        It 'refuses a percentage above 100' {
            { New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false -Percent 101 } | Should -Throw
        }

        It 'keeps the name and time left' {
            $item = New-ProgressItem -Id 'job1' -Source 'Test' -Status Downloading -BytesDone 0 -Speed 0 -IsDone $false -Name 'Update.cab' -TimeLeft ([timespan]::FromMinutes(3))
            $item.Name | Should -Be 'Update.cab'
            $item.TimeLeft.TotalMinutes | Should -Be 3
        }
    }
}
