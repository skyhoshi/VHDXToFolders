$modulePath = Join-Path $PSScriptRoot 'FolderVhdx.psd1'
Import-Module $modulePath -Force -ErrorAction Stop

Describe 'FolderVhdx packaging' {
    It 'Exports only the migration command from a valid manifest' {
        $manifest = Test-ModuleManifest -Path $modulePath -ErrorAction Stop
        $manifest.Name | Should Be 'FolderVhdx'
        @($manifest.ExportedFunctions.Keys).Count | Should Be 1
        $manifest.ExportedFunctions.Keys | Should Be 'ConvertTo-FolderVhdx'
    }

    It 'Includes a valid empty startup registry and example' {
        $registryPath = Join-Path $PSScriptRoot 'Migrations.json'
        $examplePath = Join-Path $PSScriptRoot 'Migrations.example.json'
        @(Get-Content -LiteralPath $registryPath -Raw | ConvertFrom-Json).Count | Should Be 0
        $example = @(Get-Content -LiteralPath $examplePath -Raw | ConvertFrom-Json)[0]
        $example.SourcePath | Should Not BeNullOrEmpty
        $example.VhdxPath | Should Not BeNullOrEmpty
        $example.Enabled | Should Be $true
    }

    It 'Includes startup and scheduled-task installer scripts' {
        (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Start-FolderVhdxMigrations.ps1') -PathType Leaf) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Install-FolderVhdxStartupTask.ps1') -PathType Leaf) | Should Be $true
        (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'STARTUP.md') -PathType Leaf) | Should Be $true
    }
}

InModuleScope FolderVhdx {
    # Stubs make an unexpected disk operation fail instead of touching a real disk.
    function New-VHD {
        [CmdletBinding()]
        param($Path, $SizeBytes, [switch]$Dynamic)
        throw 'Unexpected New-VHD'
    }
    function Mount-VHD {
        [CmdletBinding()]
        param($Path, [switch]$NoDriveLetter)
        throw 'Unexpected Mount-VHD'
    }
    function Get-VHD {
        [CmdletBinding()]
        param($Path)
        throw 'Unexpected Get-VHD'
    }
    function Dismount-VHD {
        [CmdletBinding()]
        param($Path)
        throw 'Unexpected Dismount-VHD'
    }
    function Get-Disk {
        [CmdletBinding()]
        param($Number)
        throw 'Unexpected Get-Disk'
    }
    function Initialize-Disk {
        [CmdletBinding()]
        param($Number, $PartitionStyle)
        throw 'Unexpected Initialize-Disk'
    }
    function New-Partition {
        [CmdletBinding()]
        param($DiskNumber, [switch]$UseMaximumSize)
        throw 'Unexpected New-Partition'
    }
    function Format-Volume {
        [CmdletBinding(SupportsShouldProcess)]
        param($Partition, $FileSystem, $NewFileSystemLabel)
        throw 'Unexpected Format-Volume'
    }
    function Get-Volume {
        [CmdletBinding()]
        param($FilePath)
        throw 'Unexpected Get-Volume'
    }
    function Add-PartitionAccessPath {
        [CmdletBinding()]
        param($DiskNumber, $PartitionNumber, $AccessPath)
        throw 'Unexpected Add-PartitionAccessPath'
    }
    function Get-Partition {
        [CmdletBinding()]
        param($DiskNumber, $PartitionNumber)
        throw 'Unexpected Get-Partition'
    }
    function Remove-PartitionAccessPath {
        [CmdletBinding()]
        param($DiskNumber, $PartitionNumber, $AccessPath)
        throw 'Unexpected Remove-PartitionAccessPath'
    }
    function robocopy.exe {
        param($Source, $Destination)
        throw 'Unexpected Robocopy'
    }

    Describe 'Folder migration' {
        BeforeEach {
            $caseRoot = Join-Path (Get-Item -LiteralPath $TestDrive).FullName ([Guid]::NewGuid().ToString('N'))
            $sourcePath = Join-Path $caseRoot 'Steinberg Download Assistant'
            $storagePath = Join-Path $caseRoot 'storage'
            $null = New-Item -Path $sourcePath, $storagePath -ItemType Directory
            $vhdxPath = Join-Path $storagePath 'Steinberg.vhdx'
            Set-Content -LiteralPath (Join-Path $sourcePath 'download.bin') -Value 'Steinberg content'
            $null = New-Item -Path (Join-Path $sourcePath 'empty') -ItemType Directory
            $nestedPath = Join-Path $sourcePath 'nested'
            $null = New-Item -Path $nestedPath -ItemType Directory
            Set-Content -LiteralPath (Join-Path $nestedPath 'installer.bin') -Value 'nested content'
            $hiddenFile = Join-Path $sourcePath 'hidden.txt'
            Set-Content -LiteralPath $hiddenFile -Value 'hidden content'
            (Get-Item -LiteralPath $hiddenFile).Attributes = [IO.FileAttributes]::Hidden
            $arguments = @{ SourcePath = $sourcePath; VhdxPath = $vhdxPath; Confirm = $false }
            Mock Assert-FolderVhdxPrerequisite {}
            Mock New-VHD {}
            Mock Mount-VHD {}
            Mock Get-VHD { [pscustomobject]@{ Attached = $true; DiskNumber = 99 } }
            Mock Get-Disk { [pscustomobject]@{ Number = 99; IsBoot = $false; IsSystem = $false; PartitionStyle = 'RAW' } }
            Mock Initialize-Disk {}
            Mock New-Partition { [pscustomobject]@{ DiskNumber = 99; PartitionNumber = 2 } }
            Mock Format-Volume { [pscustomobject]@{ UniqueId = 'test-vhdx-volume' } }
            Mock Get-Volume { [pscustomobject]@{ FileSystem = 'NTFS'; SizeRemaining = 2TB; UniqueId = 'test-vhdx-volume' } }
            Mock Add-PartitionAccessPath {}
            Mock Get-Partition { [pscustomobject]@{ AccessPaths = @() } }
            Mock Remove-PartitionAccessPath {}
            Mock Dismount-VHD {}
            Mock Copy-FolderVhdxData {
                foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
                    Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse -Force -ErrorAction Stop
                }
            }
        }

        It 'Creates a new dynamic 1 TB VHDX before renaming the source' {
            Mock New-VHD {
                (Test-Path -LiteralPath $sourcePath -PathType Container) | Should Be $true
                @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*').Count | Should Be 0
            }
            $result = ConvertTo-FolderVhdx @arguments
            $result.Verified | Should Be $true
            $result.SizeBytes | Should Be 1TB
            Assert-MockCalled New-VHD -Scope It -Times 1 -Exactly -ParameterFilter { $Path -eq $vhdxPath -and $SizeBytes -eq 1TB -and $Dynamic }
            Assert-MockCalled Initialize-Disk -Scope It -Times 1 -Exactly -ParameterFilter { $Number -eq 99 -and $PartitionStyle -eq 'GPT' }
            Assert-MockCalled Format-Volume -Scope It -Times 1 -Exactly -ParameterFilter { $FileSystem -eq 'NTFS' -and $Partition.DiskNumber -eq 99 }
        }

        It 'Renames the source and mounts the new partition at its original path' {
            Mock Add-PartitionAccessPath {
                (Test-Path -LiteralPath (Join-Path $AccessPath 'download.bin')) | Should Be $false
                @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*').Count | Should Be 1
            }
            $result = ConvertTo-FolderVhdx @arguments
            (Split-Path $result.BackupPath -Parent) | Should Be (Split-Path $sourcePath -Parent)
            $result.BackupPath | Should Match '\.backup-[a-f0-9]{32}$'
            Assert-MockCalled Mount-VHD -Scope It -Times 1 -Exactly -ParameterFilter { $Path -eq $vhdxPath -and $NoDriveLetter }
            Assert-MockCalled Add-PartitionAccessPath -Scope It -Times 1 -Exactly -ParameterFilter { $DiskNumber -eq 99 -and $PartitionNumber -eq 2 -and $AccessPath -eq $sourcePath }
        }

        It 'Copies and verifies all content including hidden files and empty folders' {
            $result = ConvertTo-FolderVhdx @arguments
            (Get-Content -LiteralPath (Join-Path $sourcePath 'download.bin') -Raw).Trim() | Should Be 'Steinberg content'
            (Get-Content -LiteralPath (Join-Path $sourcePath 'hidden.txt') -Raw).Trim() | Should Be 'hidden content'
            (Get-Content -LiteralPath (Join-Path $sourcePath 'nested\installer.bin') -Raw).Trim() | Should Be 'nested content'
            (Test-Path -LiteralPath (Join-Path $sourcePath 'empty') -PathType Container) | Should Be $true
            $result.Verified | Should Be $true
            $result.BackupRemoved | Should Be $false
            (Test-Path -LiteralPath (Join-Path $result.BackupPath 'download.bin')) | Should Be $true
        }

        It 'Makes removal optional and removes only the verified renamed source' {
            $result = ConvertTo-FolderVhdx @arguments -RemoveSourceBackup
            $result.BackupRemoved | Should Be $true
            (Test-Path -LiteralPath $result.BackupPath) | Should Be $false
            (Get-Content -LiteralPath (Join-Path $sourcePath 'download.bin') -Raw).Trim() | Should Be 'Steinberg content'
            (Test-Path -LiteralPath $storagePath -PathType Container) | Should Be $true
        }

        It 'Previews without disk operations or changing the source' {
            @(ConvertTo-FolderVhdx @arguments -WhatIf).Count | Should Be 0
            (Test-Path -LiteralPath (Join-Path $sourcePath 'download.bin')) | Should Be $true
            @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*').Count | Should Be 0
            Assert-MockCalled Assert-FolderVhdxPrerequisite -Scope It -Times 0 -Exactly
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
            Assert-MockCalled Copy-FolderVhdxData -Scope It -Times 0 -Exactly
        }

        It 'Refuses an existing VHDX without overwriting it' {
            Set-Content -LiteralPath $vhdxPath -Value 'existing disk'
            { ConvertTo-FolderVhdx @arguments } | Should Throw 'already exists'
            (Get-Content -LiteralPath $vhdxPath -Raw).Trim() | Should Be 'existing disk'
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
        }

        It 'Refuses a VHDX inside the source folder' {
            $arguments.VhdxPath = Join-Path $sourcePath 'unsafe.vhdx'
            { ConvertTo-FolderVhdx @arguments } | Should Throw 'outside'
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
        }

        It 'Refuses non-NTFS mount hosts before disk creation' {
            Mock Get-Volume { [pscustomobject]@{ FileSystem = 'ReFS'; SizeRemaining = 2TB } }
            { ConvertTo-FolderVhdx @arguments } | Should Throw 'NTFS'
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
        }

        It 'Refuses insufficient physical storage' {
            Mock Get-Volume { [pscustomobject]@{ FileSystem = 'NTFS'; SizeRemaining = 1 } }
            { ConvertTo-FolderVhdx @arguments } | Should Throw 'free bytes'
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
        }

        It 'Refuses to format an initialized disk and detaches it' {
            Mock Get-Disk { [pscustomobject]@{ Number = 99; IsBoot = $false; IsSystem = $false; PartitionStyle = 'GPT' } }
            { ConvertTo-FolderVhdx @arguments -WarningAction SilentlyContinue } | Should Throw 'Refusing'
            Assert-MockCalled Initialize-Disk -Scope It -Times 0 -Exactly
            Assert-MockCalled Dismount-VHD -Scope It -Times 1 -Exactly
            (Test-Path -LiteralPath (Join-Path $sourcePath 'download.bin')) | Should Be $true
        }

        It 'Restores the original folder when mounting fails before copying' {
            Mock Add-PartitionAccessPath { throw 'Mount failed' }
            { ConvertTo-FolderVhdx @arguments -WarningAction SilentlyContinue } | Should Throw 'Mount failed'
            (Get-Content -LiteralPath (Join-Path $sourcePath 'download.bin') -Raw).Trim() | Should Be 'Steinberg content'
            @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*').Count | Should Be 0
            Assert-MockCalled Dismount-VHD -Scope It -Times 1 -Exactly
            Assert-MockCalled Remove-PartitionAccessPath -Scope It -Times 0 -Exactly
            Assert-MockCalled Copy-FolderVhdxData -Scope It -Times 0 -Exactly
        }

        It 'Removes a partially assigned mount path before restoring the original folder' {
            Mock Add-PartitionAccessPath { throw 'Partial mount failure' }
            Mock Get-Partition { [pscustomobject]@{ AccessPaths = @("$sourcePath\") } }
            { ConvertTo-FolderVhdx @arguments -WarningAction SilentlyContinue } | Should Throw 'Partial mount failure'
            Assert-MockCalled Remove-PartitionAccessPath -Scope It -Times 1 -Exactly -ParameterFilter { $AccessPath -eq $sourcePath }
            (Test-Path -LiteralPath (Join-Path $sourcePath 'download.bin')) | Should Be $true
        }

        It 'Does not copy unless the mount resolves to the new volume' {
            Mock Get-Volume { [pscustomobject]@{ FileSystem = 'NTFS'; SizeRemaining = 2TB; UniqueId = 'wrong-volume' } }
            { ConvertTo-FolderVhdx @arguments -WarningAction SilentlyContinue } | Should Throw 'does not resolve'
            Assert-MockCalled Copy-FolderVhdxData -Scope It -Times 0 -Exactly
            (Test-Path -LiteralPath (Join-Path $sourcePath 'download.bin')) | Should Be $true
        }

        It 'Retains original data and mount when copying fails even with removal requested' {
            Mock Copy-FolderVhdxData { throw 'Copy failed' }
            { ConvertTo-FolderVhdx @arguments -RemoveSourceBackup -WarningAction SilentlyContinue } | Should Throw 'Copy failed'
            $backup = @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*')
            $backup.Count | Should Be 1
            (Get-Content -LiteralPath (Join-Path $backup[0].FullName 'download.bin') -Raw).Trim() | Should Be 'Steinberg content'
            Assert-MockCalled Dismount-VHD -Scope It -Times 0 -Exactly
        }

        It 'Detects content corruption and never removes the backup' {
            Mock Copy-FolderVhdxData {
                Copy-Item -Path (Join-Path $Source '*') -Destination $Destination -Recurse -Force
                Set-Content -LiteralPath (Join-Path $Destination 'download.bin') -Value 'corrupted content'
            }
            { ConvertTo-FolderVhdx @arguments -RemoveSourceBackup -WarningAction SilentlyContinue } | Should Throw 'verification failed'
            $backup = @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*')
            $backup.Count | Should Be 1
            (Get-Content -LiteralPath (Join-Path $backup[0].FullName 'download.bin') -Raw).Trim() | Should Be 'Steinberg content'
        }

        It 'Detects writes to the renamed source during migration' {
            Mock Copy-FolderVhdxData {
                Set-Content -LiteralPath (Join-Path $Source 'new-download.bin') -Value 'new content'
            }
            { ConvertTo-FolderVhdx @arguments -RemoveSourceBackup -WarningAction SilentlyContinue } | Should Throw 'source changed'
            $backup = @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*')
            (Test-Path -LiteralPath (Join-Path $backup[0].FullName 'new-download.bin')) | Should Be $true
        }

        It 'Rejects reparse points rather than skipping their contents' {
            $null = New-Item -ItemType Junction -Path (Join-Path $sourcePath 'linked') -Target $storagePath
            { ConvertTo-FolderVhdx @arguments } | Should Throw 'Reparse points'
            Assert-MockCalled New-VHD -Scope It -Times 0 -Exactly
        }

        It 'Migrates an empty source directory' {
            $emptySource = Join-Path $caseRoot 'empty source'
            $null = New-Item -Path $emptySource -ItemType Directory
            $arguments.SourcePath = $emptySource
            $result = ConvertTo-FolderVhdx @arguments
            $result.Verified | Should Be $true
            @(Get-ChildItem -LiteralPath $emptySource -Force).Count | Should Be 0
            (Test-Path -LiteralPath $result.BackupPath -PathType Container) | Should Be $true
        }

        It 'Rejects changed source file contents even when the file length is unchanged' {
            Mock Copy-FolderVhdxData {
                foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
                    Copy-Item -LiteralPath $item.FullName -Destination $Destination -Recurse -Force -ErrorAction Stop
                }
                $file = Join-Path $Source 'download.bin'
                $previousLength = (Get-Item -LiteralPath $file).Length
                Set-Content -LiteralPath $file -Value 'Different content'
                (Get-Item -LiteralPath $file).Length | Should Be $previousLength
            }
            { ConvertTo-FolderVhdx @arguments -RemoveSourceBackup -WarningAction SilentlyContinue } | Should Throw 'source changed'
            @(Get-ChildItem -LiteralPath $caseRoot -Filter '*.backup-*').Count | Should Be 1
        }
    }

    Describe 'Robocopy exit status' {
        It 'Accepts the native copied-files success status' {
            Mock robocopy.exe { $global:LASTEXITCODE = 1 }
            { Copy-FolderVhdxData -Source 'C:\source' -Destination 'C:\destination' } | Should Not Throw
            Assert-MockCalled robocopy.exe -Scope It -Times 1 -Exactly
        }

        It 'Rejects mismatches' {
            Mock robocopy.exe { $global:LASTEXITCODE = 4 }
            { Copy-FolderVhdxData -Source 'C:\source' -Destination 'C:\destination' } | Should Throw 'exit code 4'
        }

        It 'Rejects copy failures' {
            Mock robocopy.exe { $global:LASTEXITCODE = 8 }
            { Copy-FolderVhdxData -Source 'C:\source' -Destination 'C:\destination' } | Should Throw 'exit code 8'
        }
    }
}
