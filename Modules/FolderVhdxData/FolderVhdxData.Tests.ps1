$modulePath = Join-Path $PSScriptRoot 'FolderVhdxData.psd1'
Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'FolderVhdx\FolderVhdx.psd1') -Force -ErrorAction Stop
Import-Module $modulePath -Force -ErrorAction Stop

Describe 'FolderVhdxData packaging' {
    It 'Exports the reader and executor from a valid manifest' {
        $manifest = Test-ModuleManifest -Path $modulePath -ErrorAction Stop
        @($manifest.ExportedFunctions.Keys).Count | Should Be 2
        ('Import-FolderVhdxPlan' -in $manifest.ExportedFunctions.Keys) | Should Be $true
        ('Invoke-FolderVhdxPlan' -in $manifest.ExportedFunctions.Keys) | Should Be $true
    }
}

InModuleScope FolderVhdxData {
    Describe 'Provider-independent migration records' {
        BeforeEach {
            $record = [pscustomobject]@{
                SourcePath = 'C:\Downloads\Library'
                VhdxPath = 'E:\VirtualDisks\Library.vhdx'
                Ready = $true
            }
            Mock ConvertTo-FolderVhdx -ModuleName FolderVhdxData {
                [pscustomobject]@{
                    SourcePath = $SourcePath
                    VhdxPath = $VhdxPath
                    SizeBytes = $SizeBytes
                    VolumeLabel = $VolumeLabel
                    BackupPath = "$SourcePath.backup-test"
                    BackupRemoved = [bool]$RemoveSourceBackup
                }
            }
            Mock ConvertTo-FolderVhdx -ModuleName FolderVhdxData -ParameterFilter {
                $PSBoundParameters['WhatIf']
            } {}
        }

        It 'Delegates records to FolderVhdx and preserves recovery results' {
            $result = $record | Invoke-FolderVhdxPlan -Confirm:$false
            $result.SourcePath | Should Be $record.SourcePath
            $result.VhdxPath | Should Be $record.VhdxPath
            $result.SizeBytes | Should Be (1TB)
            $result.VolumeLabel | Should Be 'FolderVhdx'
            $result.BackupPath | Should Be "$($record.SourcePath).backup-test"
            $result.BackupRemoved | Should Be $false
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $PSBoundParameters.ContainsKey('Confirm') -and
                -not $PSBoundParameters['Confirm'] -and -not $PSBoundParameters['WhatIf'] -and
                -not $RemoveSourceBackup
            }
        }

        It 'Forwards WhatIf and explicit backup removal to the engine' {
            $null = $record | Invoke-FolderVhdxPlan -WhatIf -RemoveSourceBackup
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $PSBoundParameters['WhatIf'] -and $RemoveSourceBackup
            }
        }

        It 'Forces preview for false Ready values even when WhatIf is explicitly disabled' {
            $values = @($false, 'false', ' FALSE ', 0, '0', 'No')
            foreach ($value in $values) {
                $row = @{
                    SourcePath = $record.SourcePath
                    VhdxPath = $record.VhdxPath
                    Ready = $value
                }
                $result = @($row | Invoke-FolderVhdxPlan -WhatIf:$false -Confirm:$false -RemoveSourceBackup)
                $result.Count | Should Be 0
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times $values.Count -Exactly -Scope It -ParameterFilter {
                $PSBoundParameters['WhatIf'] -and -not $PSBoundParameters['Confirm'] -and $RemoveSourceBackup
            }
        }

        It 'Previews missing or blank Ready values instead of migrating' {
            $withoutReady = @{ SourcePath = $record.SourcePath; VhdxPath = $record.VhdxPath }
            @($withoutReady | Invoke-FolderVhdxPlan -Confirm:$false).Count | Should Be 0
            foreach ($value in @($null, '', '   ')) {
                $row = @{
                    SourcePath = $record.SourcePath
                    VhdxPath = $record.VhdxPath
                    Ready = $value
                }
                @($row | Invoke-FolderVhdxPlan -Confirm:$false).Count | Should Be 0
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 4 -Exactly -Scope It -ParameterFilter {
                $PSBoundParameters['WhatIf']
            }
        }

        It 'Executes explicitly true Ready values without forcing WhatIf' {
            $values = @($true, 'true', ' TRUE ', 1, '1', 'Yes')
            foreach ($value in $values) {
                $row = @{
                    SourcePath = $record.SourcePath
                    VhdxPath = $record.VhdxPath
                    Ready = $value
                }
                $result = @($row | Invoke-FolderVhdxPlan -Confirm:$false)
                $result.Count | Should Be 1
                $result[0].SourcePath | Should Be $record.SourcePath
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times $values.Count -Exactly -Scope It -ParameterFilter {
                -not $PSBoundParameters['WhatIf'] -and -not $PSBoundParameters['Confirm']
            }
        }

        It 'Rejects invalid Ready values before executing any record' {
            foreach ($value in @('maybe', '2', '-1', 'false-ish')) {
                $bad = @{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx'; Ready = $value }
                { Invoke-FolderVhdxPlan -InputObject @($record, $bad) -Confirm:$false } |
                    Should Throw 'Record 2: Ready must'
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Previews and executes the appropriate records in a mixed pipeline' {
            $preview = @{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx'; Ready = $false }
            $result = @(@($preview, $record) | Invoke-FolderVhdxPlan -Confirm:$false)
            $result.Count | Should Be 1
            $result[0].SourcePath | Should Be $record.SourcePath
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $SourcePath -eq 'C:\Other' -and $PSBoundParameters['WhatIf']
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $SourcePath -eq 'C:\Downloads\Library' -and -not $PSBoundParameters['WhatIf']
            }
        }

        It 'Accepts arrays and normalizes explicit values' {
            $result = Invoke-FolderVhdxPlan -InputObject @{
                SourcePath = ' C:\Downloads\Library\ '
                VhdxPath = ' E:\VirtualDisks\Library.vhdx '
                SizeBytes = '2147483648'
                VolumeLabel = ' Library '
                Ready = $true
            } -Confirm:$false
            $result.SourcePath | Should Be 'C:\Downloads\Library'
            $result.SizeBytes | Should Be (2GB)
            $result.VolumeLabel | Should Be 'Library'
        }

        It 'Validates all pipeline rows before executing any migration' {
            $bad = [pscustomobject]@{ SourcePath = 'C:\Other'; VhdxPath = '' }
            { @($record, $bad) | Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'VhdxPath is required'
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Rejects spreadsheet control columns instead of enabling deletion' {
            $record | Add-Member -NotePropertyName RemoveSourceBackup -NotePropertyValue 'true'
            { $record | Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'unsupported columns'
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Rejects fractional units negative and out-of-range sizes' {
            foreach ($value in @('1TB', '1.5', '-1', '1073741823', '70368744177665', '18446744073709551616')) {
                $bad = [pscustomobject]@{
                    SourcePath = $record.SourcePath
                    VhdxPath = $record.VhdxPath
                    SizeBytes = $value
                }
                { $bad | Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'SizeBytes must be'
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Accepts both size boundaries and blank defaults' {
            foreach ($value in @('1073741824', '70368744177664', '')) {
                $row = [pscustomobject]@{
                    SourcePath = $record.SourcePath
                    VhdxPath = $record.VhdxPath
                    SizeBytes = $value
                    VolumeLabel = ''
                    Ready = $true
                }
                $result = $row | Invoke-FolderVhdxPlan -Confirm:$false
                $expected = 1TB
                if ($value -ne '') { $expected = [UInt64]$value }
                $result.SizeBytes | Should Be $expected
                $result.VolumeLabel | Should Be 'FolderVhdx'
            }
        }

        It 'Rejects invalid paths labels and missing columns before invoking the engine' {
            foreach ($source in @('relative', 'C:\', 'C:\Downloads\*', '\\server\share\Library')) {
                $bad = [pscustomobject]@{ SourcePath = $source; VhdxPath = $record.VhdxPath }
                { $bad | Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw
            }
            { @{ SourcePath = $record.SourcePath; VhdxPath = 'E:\Library.vhd' } |
                Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'must end in .vhdx'
            { @{ SourcePath = $record.SourcePath; VhdxPath = $record.VhdxPath; VolumeLabel = ('a' * 33) } |
                Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'VolumeLabel'
            { @{ VhdxPath = $record.VhdxPath } |
                Invoke-FolderVhdxPlan -Confirm:$false } | Should Throw 'SourcePath is required'
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Rejects duplicate destinations overlapping sources and cross-record storage conflicts' {
            foreach ($other in @(
                @{ SourcePath = 'C:\Other'; VhdxPath = 'e:\virtualdisks\LIBRARY.vhdx' }
                @{ SourcePath = 'c:\downloads\library\Child'; VhdxPath = 'E:\Other.vhdx' }
                @{ SourcePath = 'C:\Other'; VhdxPath = 'C:\Downloads\Library\Other.vhdx' }
                @{ SourcePath = 'c:\downloads\library'; VhdxPath = 'E:\Other.vhdx' }
            )) {
                { Invoke-FolderVhdxPlan -InputObject @($record, $other) -Confirm:$false } | Should Throw
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }

        It 'Stops on an engine failure without executing later records' {
            Mock ConvertTo-FolderVhdx { throw 'Migration failed; inspect backup.' }
            $other = @{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx' }
            { Invoke-FolderVhdxPlan -InputObject @($record, $other) -Confirm:$false } |
                Should Throw 'Migration failed; inspect backup.'
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It
        }

        It 'Preserves the order of independent migrations' {
            $other = @{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx'; Ready = $true }
            $results = @(Invoke-FolderVhdxPlan -InputObject @($record, $other) -Confirm:$false)
            $results.Count | Should Be 2
            $results[0].SourcePath | Should Be $record.SourcePath
            $results[1].SourcePath | Should Be 'C:\Other'
        }

        It 'Loads a mixed workbook and delegates each record with its Ready mode' -Skip:(-not (Get-Module -ListAvailable -Name ImportExcel)) {
            Import-Module ImportExcel -ErrorAction Stop
            $path = Join-Path $TestDrive 'execute.xlsx'
            $preview = [pscustomobject]@{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx'; Ready = $false }
            @($preview, $record) | Export-Excel -Path $path -WorksheetName 'FolderVhdx'
            $result = @(Invoke-FolderVhdxPlan -Path $path -Confirm:$false)
            $result.Count | Should Be 1
            $result[0].SourcePath | Should Be $record.SourcePath
            $result[0].BackupPath | Should Be "$($record.SourcePath).backup-test"
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $SourcePath -eq 'C:\Other' -and $PSBoundParameters['WhatIf']
            }
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $SourcePath -eq 'C:\Downloads\Library' -and -not $PSBoundParameters['WhatIf']
            }
        }

        It 'Previews an existing workbook with no Ready column' -Skip:(-not (Get-Module -ListAvailable -Name ImportExcel)) {
            Import-Module ImportExcel -ErrorAction Stop
            $path = Join-Path $TestDrive 'legacy.xlsx'
            [pscustomobject]@{
                SourcePath = $record.SourcePath
                VhdxPath = $record.VhdxPath
            } | Export-Excel -Path $path -WorksheetName 'FolderVhdx'
            $loaded = Import-FolderVhdxPlan -Path $path
            $loaded.Ready | Should Be $false
            $loaded.Ready.GetType().FullName | Should Be 'System.Boolean'
            @(Invoke-FolderVhdxPlan -Path $path -Confirm:$false).Count | Should Be 0
            Assert-MockCalled ConvertTo-FolderVhdx -Times 1 -Exactly -Scope It -ParameterFilter {
                $PSBoundParameters['WhatIf']
            }
        }

        It 'Rejects invalid Ready in a workbook before any ready row executes' -Skip:(-not (Get-Module -ListAvailable -Name ImportExcel)) {
            Import-Module ImportExcel -ErrorAction Stop
            $path = Join-Path $TestDrive 'invalid-ready.xlsx'
            $bad = [pscustomobject]@{ SourcePath = 'C:\Other'; VhdxPath = 'E:\Other.vhdx'; Ready = 'maybe' }
            @($record, $bad) | Export-Excel -Path $path -WorksheetName 'FolderVhdx'
            { Invoke-FolderVhdxPlan -Path $path -Confirm:$false } | Should Throw 'Record 2: Ready must'
            Assert-MockCalled ConvertTo-FolderVhdx -Times 0 -Exactly -Scope It
        }
    }
}

Describe 'XLSX reader integration' {
    $hasExcel = [bool](Get-Module -ListAvailable -Name ImportExcel)

    It 'Loads a real XLSX workbook into the new record definition' -Skip:(-not $hasExcel) {
        Import-Module ImportExcel -ErrorAction Stop
        $path = Join-Path $TestDrive 'plan.xlsx'
        @(
            [pscustomobject]@{
                SourcePath = 'C:\Downloads\Library'
                VhdxPath = 'E:\VirtualDisks\Library.vhdx'
                SizeBytes = 2147483648
                VolumeLabel = 'Library'
                Ready = $true
            }
            [pscustomobject]@{
                SourcePath = 'C:\Other'
                VhdxPath = 'E:\Other.vhdx'
                SizeBytes = $null
                VolumeLabel = $null
                Ready = $null
            }
            [pscustomobject]@{
                SourcePath = 'C:\Third'
                VhdxPath = 'E:\Third.vhdx'
                SizeBytes = $null
                VolumeLabel = $null
                Ready = $false
            }
        ) | Export-Excel -Path $path -WorksheetName 'Downloads'
        $rows = @(Import-FolderVhdxPlan -Path $path -WorksheetName 'Downloads')
        $rows.Count | Should Be 3
        $rows[0].SourcePath | Should Be 'C:\Downloads\Library'
        $rows[0].VhdxPath | Should Be 'E:\VirtualDisks\Library.vhdx'
        $rows[0].SizeBytes | Should Be (2GB)
        $rows[0].SizeBytes.GetType().FullName | Should Be 'System.UInt64'
        $rows[0].VolumeLabel | Should Be 'Library'
        $rows[0].Ready | Should Be $true
        $rows[0].Ready.GetType().FullName | Should Be 'System.Boolean'
        $rows[1].SizeBytes | Should Be (1TB)
        $rows[1].VolumeLabel | Should Be 'FolderVhdx'
        $rows[1].Ready | Should Be $false
        $rows[2].Ready | Should Be $false
        { Import-FolderVhdxPlan -Path $path } | Should Throw 'Worksheet'
    }

    It 'Rejects malformed real XLSX rows without returning a partial plan' -Skip:(-not $hasExcel) {
        Import-Module ImportExcel -ErrorAction Stop
        $path = Join-Path $TestDrive 'invalid.xlsx'
        @(
            [pscustomobject]@{ SourcePath = 'C:\Library'; VhdxPath = 'E:\Library.vhdx' }
            [pscustomobject]@{ SourcePath = ''; VhdxPath = 'E:\Other.vhdx' }
        ) | Export-Excel -Path $path -WorksheetName 'FolderVhdx'
        { Import-FolderVhdxPlan -Path $path } | Should Throw 'Record 2: SourcePath is required'
    }

    It 'Rejects an empty worksheet' -Skip:(-not $hasExcel) {
        Import-Module ImportExcel -ErrorAction Stop
        $path = Join-Path $TestDrive 'empty.xlsx'
        $package = Open-ExcelPackage -Path $path -Create
        $sheet = $package.Workbook.Worksheets.Add('FolderVhdx')
        $sheet.Cells[1, 1].Value = 'SourcePath'
        $sheet.Cells[1, 2].Value = 'VhdxPath'
        Close-ExcelPackage -ExcelPackage $package
        { Import-FolderVhdxPlan -Path $path } | Should Throw 'contains no migration records'
    }

    Describe 'Real FolderVhdx preview' {
        It 'Runs WhatIf through the real engine without creating a disk or renaming the source' {
            $root = (Get-Item -LiteralPath $TestDrive).FullName
            $source = Join-Path $root 'source'
            $storage = Join-Path $root 'storage'
            $null = New-Item -ItemType Directory -Path $source, $storage
            $content = Join-Path $source 'keep.txt'
            Set-Content -LiteralPath $content -Value 'Keep the original data'
            $vhdx = Join-Path $storage 'preview.vhdx'
            $result = @(Invoke-FolderVhdxPlan -InputObject @{
                SourcePath = $source
                VhdxPath = $vhdx
                Ready = $true
            } -WhatIf -RemoveSourceBackup)
            $result.Count | Should Be 0
            (Test-Path -LiteralPath $vhdx) | Should Be $false
            (Get-Content -LiteralPath $content) | Should Be 'Keep the original data'
            @(Get-ChildItem -LiteralPath $root -Directory).Count | Should Be 2
        }

        It 'Previews Ready false through the real engine and lets Ready true reach its guarded execution path' {
            $root = (Get-Item -LiteralPath $TestDrive).FullName
            $source = Join-Path $root 'source-ready'
            $storage = Join-Path $root 'storage-ready'
            $null = New-Item -ItemType Directory -Path $source, $storage
            $content = Join-Path $source 'keep.txt'
            Set-Content -LiteralPath $content -Value 'Keep the original data'
            $vhdx = Join-Path $storage 'preview.vhdx'

            Mock Assert-FolderVhdxPrerequisite -ModuleName FolderVhdx { throw 'Unexpected migration execution.' }
            $engine = & (Get-Module FolderVhdxData) { (Get-Command ConvertTo-FolderVhdx).Module }
            { & $engine { Assert-FolderVhdxPrerequisite } } | Should Throw 'Unexpected migration execution.'

            $record = @{ SourcePath = $source; VhdxPath = $vhdx; Ready = $false }
            $result = @(Invoke-FolderVhdxPlan -InputObject $record -WhatIf:$false -Confirm:$false -RemoveSourceBackup)
            $result.Count | Should Be 0
            (Test-Path -LiteralPath $vhdx) | Should Be $false
            (Get-Content -LiteralPath $content) | Should Be 'Keep the original data'
            Assert-MockCalled Assert-FolderVhdxPrerequisite -ModuleName FolderVhdx -Times 1 -Exactly -Scope It

            $record.Ready = $true
            { Invoke-FolderVhdxPlan -InputObject $record -Confirm:$false } |
                Should Throw 'Unexpected migration execution.'
            Assert-MockCalled Assert-FolderVhdxPrerequisite -ModuleName FolderVhdx -Times 2 -Exactly -Scope It
            (Test-Path -LiteralPath $vhdx) | Should Be $false
            (Get-Content -LiteralPath $content) | Should Be 'Keep the original data'
        }
    }

    It 'Rejects missing workbooks and non-XLSX inputs' {
        { Import-FolderVhdxPlan -Path (Join-Path $TestDrive 'missing.xlsx') } | Should Throw
        $path = Join-Path $TestDrive 'plan.csv'
        Set-Content -LiteralPath $path -Value 'SourcePath,VhdxPath'
        { Import-FolderVhdxPlan -Path $path } | Should Throw '.xlsx workbook'
    }
}
