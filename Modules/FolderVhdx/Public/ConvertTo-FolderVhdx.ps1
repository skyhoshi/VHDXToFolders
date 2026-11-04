function ConvertTo-FolderVhdx {
    <#
    .SYNOPSIS
    Replaces an existing folder with a new dynamically expanding, folder-mounted VHDX.
    .DESCRIPTION
    Close applications using the folder first. Creates and formats only a new VHDX,
    renames the source, mounts at its original path, copies hidden and empty items,
    and verifies file lengths and SHA256 hashes. Retains the renamed source unless
    RemoveSourceBackup is supplied. Does not configure mounting after restart.
    .PARAMETER SizeBytes
    Maximum virtual disk capacity. Defaults to 1 TB, not an immediate 1 TB allocation.
    .PARAMETER RemoveSourceBackup
    Allows removal of the renamed source only after verification, with a separate
    ShouldProcess confirmation. Omit this switch to keep a recovery copy.
    .EXAMPLE
    ConvertTo-FolderVhdx -SourcePath "$env:LOCALAPPDATA\Steinberg Download Assistant" -VhdxPath 'E:\Shared Virtual Hard Drive Storage\Application Drives\Steinberg Download Assistant.vhdx' -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourcePath,
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$VhdxPath,
        [ValidateRange(1GB, 64TB)]
        [UInt64]$SizeBytes = 1TB,
        [ValidateLength(1, 32)]
        [string]$VolumeLabel = 'FolderVhdx',
        [switch]$RemoveSourceBackup
    )

    $ErrorActionPreference = 'Stop'
    foreach ($path in @($SourcePath, $VhdxPath)) {
        if ($path -notmatch '^[A-Za-z]:\\' -or $path -match '[*?\[\]]') {
            throw "Use an absolute local filesystem path without wildcard characters: '$path'."
        }
    }
    $SourcePath = [IO.Path]::GetFullPath($SourcePath).TrimEnd('\')
    $VhdxPath = [IO.Path]::GetFullPath($VhdxPath)
    if ($SourcePath -eq [IO.Path]::GetPathRoot($SourcePath).TrimEnd('\')) {
        throw 'A drive root cannot be migrated.'
    }
    if ([IO.Path]::GetExtension($VhdxPath) -ine '.vhdx') {
        throw 'VhdxPath must end in .vhdx.'
    }
    if ($VhdxPath.StartsWith("$SourcePath\", [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The VHDX must be stored outside the source folder.'
    }
    if (Test-Path -LiteralPath $VhdxPath) {
        throw "The VHDX path already exists; it will not be overwritten: '$VhdxPath'."
    }
    $source = Get-Item -LiteralPath $SourcePath -Force
    if (-not $source.PSIsContainer -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'SourcePath must be an ordinary directory, not an existing mount point or link.'
    }
    $storageParent = Split-Path -Path $VhdxPath -Parent
    if (-not (Test-Path -LiteralPath $storageParent -PathType Container)) {
        throw "Create the VHDX storage directory first: '$storageParent'."
    }
    $backupPath = "$SourcePath.backup-$([Guid]::NewGuid().ToString('N'))"
    $action = "Create a dynamic $SizeBytes-byte VHDX at '$VhdxPath', rename to '$backupPath', mount, copy and verify"
    if (-not $PSCmdlet.ShouldProcess($SourcePath, $action)) {
        return
    }

    Assert-FolderVhdxPrerequisite
    if ((Get-Volume -FilePath $SourcePath).FileSystem -ne 'NTFS') {
        throw 'The original folder must be on an NTFS volume to host a folder mount point.'
    }
    $inventory = Get-FolderVhdxInventory -Path $SourcePath
    $dataBytes = 0L
    foreach ($entry in $inventory.Values) {
        $dataBytes += $entry.Length
    }
    $requiredBytes = $dataBytes + [Math]::Max(256MB, [Math]::Ceiling($dataBytes * 0.1))
    if ($SizeBytes -lt $requiredBytes) {
        throw "SizeBytes is too small for the source plus filesystem headroom ($requiredBytes bytes)."
    }
    if ((Get-Volume -FilePath $storageParent).SizeRemaining -lt $requiredBytes) {
        throw "The VHDX storage volume needs at least $requiredBytes free bytes for this migration."
    }

    $attached = $false
    $renamed = $false
    $mountDirectoryCreated = $false
    $accessPathAttempted = $false
    $copyStarted = $false
    $partition = $null
    try {
        $null = New-VHD -Path $VhdxPath -SizeBytes $SizeBytes -Dynamic -ErrorAction Stop
        $null = Mount-VHD -Path $VhdxPath -NoDriveLetter -ErrorAction Stop
        $attached = $true
        $vhd = Get-VHD -Path $VhdxPath -ErrorAction Stop
        if (-not $vhd.Attached -or $null -eq $vhd.DiskNumber) {
            throw 'The new VHDX did not return an attached disk number.'
        }
        $disk = Get-Disk -Number $vhd.DiskNumber -ErrorAction Stop
        if ($disk.IsBoot -or $disk.IsSystem -or $disk.PartitionStyle -ne 'RAW') {
            throw 'Refusing to initialize a boot, system, or previously initialized disk.'
        }
        $null = Initialize-Disk -Number $disk.Number -PartitionStyle GPT -ErrorAction Stop
        $partition = New-Partition -DiskNumber $disk.Number -UseMaximumSize -ErrorAction Stop
        $volume = Format-Volume -Partition $partition -FileSystem NTFS -NewFileSystemLabel $VolumeLabel -Confirm:$false -ErrorAction Stop

        Rename-Item -LiteralPath $SourcePath -NewName (Split-Path $backupPath -Leaf) -ErrorAction Stop
        $renamed = $true
        $null = [IO.Directory]::CreateDirectory($SourcePath)
        $mountDirectoryCreated = $true
        $accessPathAttempted = $true
        $null = Add-PartitionAccessPath -DiskNumber $partition.DiskNumber -PartitionNumber $partition.PartitionNumber -AccessPath $SourcePath -ErrorAction Stop
        $mountedVolume = Get-Volume -FilePath "$SourcePath\" -ErrorAction Stop
        if (-not $volume.UniqueId -or $mountedVolume.UniqueId -ne $volume.UniqueId) {
            throw 'The folder does not resolve to the newly formatted VHDX volume.'
        }
        $copyStarted = $true
        Copy-FolderVhdxData -Source $backupPath -Destination $SourcePath
        Test-FolderVhdxInventory -Inventory $inventory -BackupPath $backupPath -Destination $SourcePath
    }
    catch {
        $failure = $_
        if (-not $copyStarted) {
            try {
                if ($accessPathAttempted) {
                    $currentPartition = Get-Partition -DiskNumber $partition.DiskNumber -PartitionNumber $partition.PartitionNumber -ErrorAction Stop
                    $matchingPaths = @($currentPartition.AccessPaths | Where-Object { $_.TrimEnd('\') -ieq $SourcePath })
                    if ($matchingPaths.Count -gt 0) {
                        $null = Remove-PartitionAccessPath -DiskNumber $partition.DiskNumber -PartitionNumber $partition.PartitionNumber -AccessPath $SourcePath -ErrorAction Stop
                    }
                }
                if ($attached) {
                    Dismount-VHD -Path $VhdxPath -ErrorAction Stop
                }
                if ($mountDirectoryCreated) {
                    [IO.Directory]::Delete($SourcePath, $false)
                }
                if ($renamed) {
                    Rename-Item -LiteralPath $backupPath -NewName (Split-Path $SourcePath -Leaf) -ErrorAction Stop
                }
            }
            catch {
                Write-Warning "Automatic rollback failed: $($_.Exception.Message). Original data is at '$backupPath' if renaming completed. Recover manually before retrying."
            }
        }
        else {
            Write-Warning "Copy or verification failed. Original data remains at '$backupPath'; the VHDX remains mounted at '$SourcePath'. Do not delete either copy."
        }
        Write-Warning "Any newly created VHDX is retained at '$VhdxPath' for inspection; it is never automatically deleted."
        $PSCmdlet.ThrowTerminatingError($failure)
    }

    $backupRemoved = $false
    if ($RemoveSourceBackup -and $PSCmdlet.ShouldProcess($backupPath, 'Permanently remove the verified source backup')) {
        Test-FolderVhdxInventory -Inventory $inventory -BackupPath $backupPath -Destination $SourcePath
        Remove-Item -LiteralPath $backupPath -Recurse -Force -ErrorAction Stop
        $backupRemoved = $true
    }
    [pscustomobject]@{
        SourcePath = $SourcePath
        VhdxPath = $VhdxPath
        SizeBytes = $SizeBytes
        BackupPath = $backupPath
        BackupRemoved = $backupRemoved
        Verified = $true
        DiskNumber = $partition.DiskNumber
        PartitionNumber = $partition.PartitionNumber
    }
}
