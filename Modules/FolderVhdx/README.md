# FolderVhdx

Reusable migration of an existing local folder to a **new, dynamically expanding
VHDX**. The default maximum capacity is **1 TB (1024 GB)**; space is allocated as
data is written.

Run in **Administrator PowerShell** on Windows with the Hyper-V PowerShell
management tools, Storage module, and Robocopy available. Close Steinberg Download
Assistant and any other applications using the source folder, including background
downloads, before starting. Take an independent backup first.

From the repository root:

```powershell
Import-Module '.\Modules\FolderVhdx\FolderVhdx.psd1'

$migration = @{
    SourcePath = "$env:LOCALAPPDATA\Steinberg Download Assistant"
    VhdxPath = 'E:\Shared Virtual Hard Drive Storage\Application Drives\Steinberg Download Assistant.vhdx'
    SizeBytes = 1TB
    VolumeLabel = 'Steinberg Downloads'
}

# Preview without elevation, disk changes, folder renaming, or copying.
ConvertTo-FolderVhdx @migration -WhatIf

# Execute after checking the preview. Keep the returned recovery information.
$result = ConvertTo-FolderVhdx @migration -Verbose
$result
```

The destination storage directory must already exist, and the VHDX file must not
exist. The source must be an ordinary directory on NTFS, not a drive root, link,
or existing mount point. Source trees containing reparse points are rejected
rather than silently skipping their contents. Paths containing wildcard characters
are rejected. Parameters allow the same process to be used for other folders.

## What happens

1. Inventory source files (including hidden items and empty directories), check
   capacity and available physical space, and create a new dynamic VHDX.
2. Attach without a drive letter, initialize GPT, and create an NTFS partition.
   Only the disk identified by the newly created VHDX is initialized/formatted.
3. Rename the source to a unique sibling `*.backup-<guid>` folder, create an empty
   directory at its original path, and assign that directory as the mount point.
4. Copy using Robocopy, preserving data, attributes, timestamps, ACLs, ownership,
   and auditing information. No source files are deleted during copying.
5. Check that the source inventory has not changed and verify every expected
   destination file by length and SHA256 hash, and every expected directory.
   This verifies file data, not a separate comparison of NTFS security metadata.
6. Return mount and backup information. **Keep the backup by default.**

Hashing requires reading all file contents multiple times. Do not write to either
folder during migration. The free-space check includes 10% or 256 MB headroom,
whichever is larger, but dynamic disks can still run out of physical space later.
File hashes cover the primary data stream; alternate streams and other NTFS
metadata are copied by Robocopy but not independently hash-verified. Hard links
are copied as separate files.

## Optional source removal

To turn the verified copy into a move in the same invocation, explicitly opt in:

```powershell
ConvertTo-FolderVhdx @migration -RemoveSourceBackup
```

This requests a separate confirmation to permanently remove the renamed source
**only after verification**. Omitting the switch keeps the backup. `-Confirm:$false`
suppresses both confirmations; use it only after reviewing the operation.
Never rerun the migration against an existing mount: it deliberately refuses to
overwrite an existing VHDX or migrate a mount point.

## Failure recovery and reboot

Before copying starts, the module attempts to detach the VHDX and restore the
original folder name. If rollback cannot finish, it reports the error and recovery
paths. It never automatically deletes the VHDX.

After copying starts, a copy or verification failure leaves the original backup
and mounted disk in place for inspection; neither is deleted. Stop writers and
recover manually before retrying. Backup-removal errors are terminating errors,
not reported as successful moves.

The startup automation for migrated folders is separate from the migration
command. It registers a boot-time `SYSTEM` task that mounts entries from
`Migrations.json` before logon. Follow [STARTUP.md](STARTUP.md) to configure,
test, and register it.

For a manual attachment after reboot, attach the VHDX as Administrator and
check the folder access path before use:

```powershell
Mount-VHD -Path $migration.VhdxPath -NoDriveLetter
$disk = Get-VHD -Path $migration.VhdxPath
Get-Partition -DiskNumber $disk.DiskNumber |
    Select-Object DiskNumber, PartitionNumber, AccessPaths
```

If Windows has not restored the folder access path, use
`Add-PartitionAccessPath -DiskNumber <disk> -PartitionNumber <data-partition> -AccessPath $migration.SourcePath`
only after checking the correct data partition and that the folder is empty.

## Tests

From this directory, run `Invoke-Pester -Script '.\FolderVhdx.Tests.ps1'`.
Tests use isolated temporary folders and stubbed disk operations, never the live
Steinberg directory or actual VHDX creation.
