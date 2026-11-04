Import-Module ImportExcel -ErrorAction Stop

$generatorPath = Join-Path $PSScriptRoot 'GenerateFolderVhdxDataFile.ps1'
$generatorSource = Get-Content -LiteralPath $generatorPath -Raw
$locationAssignment = '(?m)^\$ListStorageLocation\s*=.*$'
if ([regex]::Matches($generatorSource, $locationAssignment).Count -ne 1) {
    throw 'Unable to isolate the generator spreadsheet location for testing.'
}
$generatorSource = [regex]::Replace(
    $generatorSource,
    $locationAssignment,
    '$ListStorageLocation = Join-Path $env:LOCALAPPDATA ''test-output.xlsx'''
)
$generator = [scriptblock]::Create($generatorSource)

Describe 'AppData folder scan progress' {
    BeforeEach {
        $originalLocalAppData = $env:LOCALAPPDATA
        $originalRoamingAppData = $env:APPDATA
        $testRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $env:LOCALAPPDATA = Join-Path $testRoot 'Local'
        $env:APPDATA = Join-Path $testRoot 'Roaming'
        New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $env:APPDATA -Force | Out-Null

        $script:progressUpdates = [System.Collections.Generic.List[object]]::new()
        $script:exportedRows = [System.Collections.Generic.List[object]]::new()
        Mock Write-Progress {
            [void]$script:progressUpdates.Add([pscustomobject]@{
                Activity = $Activity
                Status = $Status
                PercentComplete = $PercentComplete
                Completed = [bool]$Completed
            })
        }
        Mock Export-Excel { [void]$script:exportedRows.Add($InputObject) }
        Mock Write-Host {}
    }

    AfterEach {
        $env:LOCALAPPDATA = $originalLocalAppData
        $env:APPDATA = $originalRoamingAppData
    }

    It 'reports each folder and exports the same local and roaming records' {
        $ErrorActionPreference = 'Stop'
        $localAlpha = Join-Path $env:LOCALAPPDATA 'Local Alpha'
        $localBeta = Join-Path $env:LOCALAPPDATA 'Local Beta'
        $roamingApp = Join-Path $env:APPDATA 'Roaming App'
        $roamingBeta = Join-Path $env:APPDATA 'Roaming Beta'
        $roamingGamma = Join-Path $env:APPDATA 'Roaming Gamma'
        New-Item -ItemType Directory -Path $localAlpha, $localBeta, $roamingApp, $roamingBeta, $roamingGamma | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $localAlpha 'alpha.txt'), [byte[]](1, 2, 3))
        [System.IO.File]::WriteAllBytes((Join-Path $localBeta 'beta.txt'), [byte[]](4))
        [System.IO.File]::WriteAllBytes((Join-Path $roamingApp 'app.txt'), [byte[]](5, 6, 7, 8))
        [System.IO.File]::WriteAllBytes((Join-Path $roamingBeta 'beta.txt'), [byte[]](9))
        [System.IO.File]::WriteAllBytes((Join-Path $roamingGamma 'gamma.txt'), [byte[]](10, 11))
        $localAlphaSource = (Get-Item -LiteralPath $localAlpha).FullName
        $roamingAppSource = (Get-Item -LiteralPath $roamingApp).FullName

        & $generator

        $localProgress = @($script:progressUpdates | Where-Object { $_.Activity -eq 'Scanning Local AppData folders' })
        $localProgress.Count | Should Be 3
        $localProgress[0].Status | Should Match '^Folder 1 of 2: Local '
        $localProgress[0].PercentComplete | Should Be 0
        $localProgress[1].Status | Should Match '^Folder 2 of 2: Local '
        $localProgress[1].PercentComplete | Should Be 50
        @($localProgress | Where-Object { $_.Status -like '*: Local Alpha' }).Count | Should Be 1
        @($localProgress | Where-Object { $_.Status -like '*: Local Beta' }).Count | Should Be 1
        $localProgress[2].Completed | Should Be $true

        $roamingProgress = @($script:progressUpdates | Where-Object { $_.Activity -eq 'Scanning Roaming AppData folders' })
        $roamingProgress.Count | Should Be 4
        $roamingProgress[0].Status | Should Match '^Folder 1 of 3: Roaming '
        $roamingProgress[0].PercentComplete | Should Be 0
        $roamingProgress[1].Status | Should Match '^Folder 2 of 3: Roaming '
        $roamingProgress[1].PercentComplete | Should Be 33
        $roamingProgress[2].Status | Should Match '^Folder 3 of 3: Roaming '
        $roamingProgress[2].PercentComplete | Should Be 66
        @($roamingProgress | Where-Object { $_.Status -like '*: Roaming App' }).Count | Should Be 1
        @($roamingProgress | Where-Object { $_.Status -like '*: Roaming Beta' }).Count | Should Be 1
        @($roamingProgress | Where-Object { $_.Status -like '*: Roaming Gamma' }).Count | Should Be 1
        $roamingProgress[3].Completed | Should Be $true

        $script:exportedRows.Count | Should Be 5
        $localRow = @($script:exportedRows | Where-Object { $_.SourcePath -eq $localAlphaSource })
        $localRow.Count | Should Be 1
        $localRow[0].VhdxPath | Should Be 'E:\Shared Virtual Hard Drive Storage\AppData Drives\Local\LocalAlpha.vhdx'
        $localRow[0].InitialSizeNeeded | Should Be 3
        $localRow[0].VolumeLabel | Should Be 'LocalAlpha'

        $roamingRow = @($script:exportedRows | Where-Object { $_.SourcePath -eq $roamingAppSource })
        $roamingRow.Count | Should Be 1
        $roamingRow[0].VhdxPath | Should Be 'E:\Shared Virtual Hard Drive Storage\AppData Drives\Roaming\RoamingApp.vhdx'
        $roamingRow[0].InitialSizeNeeded | Should Be 4
        $roamingRow[0].VolumeLabel | Should Be 'RoamingApp'
        @($script:exportedRows | Where-Object { $_.SizeBytes -eq 1TB -and $_.Ready -eq $false }).Count | Should Be 5
        Assert-MockCalled Export-Excel -Times 5 -Exactly -Scope It -ParameterFilter {
            $WorksheetName -eq 'FolderVhdx' -and $AutoSize -and
            $TableName -eq 'AppDataList' -and
            $TableTotalSettings.InitialSizeNeeded -eq 'Sum' -and $TableTotalSettings.SizeBytes -eq 'Sum'
        }
    }

    It 'handles empty folder lists without reporting a folder or exporting rows' {
        $ErrorActionPreference = 'Stop'
        & $generator

        $script:exportedRows.Count | Should Be 0
        $script:progressUpdates.Count | Should Be 2
        @($script:progressUpdates | Where-Object { $_.Completed }).Count | Should Be 2
    }

    It 'handles one <area> folder when the other list is empty' -TestCases @(
        @{ area = 'Local' },
        @{ area = 'Roaming' }
    ) {
        param($area)

        $ErrorActionPreference = 'Stop'
        $root = if ($area -eq 'Local') { $env:LOCALAPPDATA } else { $env:APPDATA }
        $folder = Join-Path $root 'Single Folder'
        New-Item -ItemType Directory -Path $folder | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $folder 'file.txt'), [byte[]](1, 2))
        $source = (Get-Item -LiteralPath $folder).FullName

        & $generator

        $script:exportedRows.Count | Should Be 1
        $script:exportedRows[0].SourcePath | Should Be $source
        $singleProgress = @($script:progressUpdates | Where-Object { $_.Activity -eq "Scanning $area AppData folders" })
        $singleProgress.Count | Should Be 2
        $singleProgress[0].Status | Should Be 'Folder 1 of 1: Single Folder'
        $singleProgress[0].PercentComplete | Should Be 0
        $singleProgress[1].Completed | Should Be $true
    }

    It 'clears <area> progress when a scan fails' -TestCases @(
        @{ area = 'Local' },
        @{ area = 'Roaming' }
    ) {
        param($area)

        $ErrorActionPreference = 'Stop'
        $root = if ($area -eq 'Local') { $env:LOCALAPPDATA } else { $env:APPDATA }
        $script:failingFolder = Join-Path $root 'Failing Folder'
        New-Item -ItemType Directory -Path $script:failingFolder | Out-Null
        $script:failingFolder = (Get-Item -LiteralPath $script:failingFolder).FullName
        Mock Get-ChildItem -ParameterFilter { $Recurse -and $Path -eq $script:failingFolder } {
            throw 'Simulated folder scan failure'
        }

        { & $generator } | Should Throw 'Simulated folder scan failure'

        $failureProgress = @($script:progressUpdates | Where-Object { $_.Activity -eq "Scanning $area AppData folders" })
        $failureProgress.Count | Should Be 2
        $failureProgress[0].Status | Should Be 'Folder 1 of 1: Failing Folder'
        $failureProgress[0].PercentComplete | Should Be 0
        $failureProgress[1].Completed | Should Be $true
        $script:exportedRows.Count | Should Be 0
    }
}
