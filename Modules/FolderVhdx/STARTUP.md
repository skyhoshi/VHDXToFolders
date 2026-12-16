# FolderVhdx startup and boot-time mounting

This setup mounts every enabled entry in `Migrations.json` before a user logs in.
The scheduled task runs as `SYSTEM`, waits 30 seconds after boot, and retries three
times if the external storage or VHDX service is not ready.

## 1. Create migrations

Migrate each source folder first and keep the returned VHDX path:

```powershell
Import-Module '.\Modules\FolderVhdx\FolderVhdx.psd1'

ConvertTo-FolderVhdx `
  -SourcePath "$env:LOCALAPPDATA\Example Application" `
  -VhdxPath 'E:\VHDX\Example Application.vhdx'
```

Close applications using the source folder, review the `-WhatIf` preview, and run
the migration as Administrator. Do not remove the renamed backup until startup
mounting has been tested.

## 2. Fill the migration registry

Copy `Migrations.example.json` to `Migrations.json`, or edit `Migrations.json`
directly. The repository copy starts with `[]` and is not machine-specific.

```json
[
  {
    "SourcePath": "C:\\Users\\Example\\AppData\\Local\\Example Application",
    "VhdxPath": "E:\\VHDX\\Example Application.vhdx",
    "VolumeLabel": "Example Application",
    "Enabled": true
  }
]
```

Only entries with `"Enabled": true` are mounted. Use absolute Windows paths. The
startup script refuses to assign a source path unless that directory is empty,
which prevents an ordinary folder with data from being silently redirected.

## 3. Test the startup script

Open an elevated PowerShell 5.1 or later session at the repository root:

```powershell
& '.\Modules\FolderVhdx\Start-FolderVhdxMigrations.ps1'
Get-ChildItem -LiteralPath 'C:\Users\Example\AppData\Local\Example Application'
```

Startup results and failures are appended to:
`C:\ProgramData\VHDXToFolders\Logs\FolderVhdx-Startup.log`

For a registry somewhere else:

```powershell
& '.\Modules\FolderVhdx\Start-FolderVhdxMigrations.ps1' `
  -RegistryPath 'C:\ProgramData\VHDXToFolders\Migrations.json'
```

## 4. Register the task before logon

Run the installer in the same elevated session:

```powershell
& '.\Modules\FolderVhdx\Install-FolderVhdxStartupTask.ps1'
```

Preview registration without changing Scheduled Tasks:

```powershell
& '.\Modules\FolderVhdx\Install-FolderVhdxStartupTask.ps1' -WhatIf
```

The default task name is `FolderVhdx-MountAtStartup`. It has a boot trigger and
runs `Start-FolderVhdxMigrations.ps1` as `SYSTEM` with highest privileges. No
interactive desktop or user logon is required.

To verify registration:

```powershell
Get-ScheduledTask -TaskName 'FolderVhdx-MountAtStartup' |
  Select-Object TaskName, State
Get-ScheduledTaskInfo -TaskName 'FolderVhdx-MountAtStartup'
```

To test immediately in elevated PowerShell:

```powershell
Start-ScheduledTask -TaskName 'FolderVhdx-MountAtStartup'
Start-Sleep -Seconds 5
Get-ScheduledTaskInfo -TaskName 'FolderVhdx-MountAtStartup'
Get-Content 'C:\ProgramData\VHDXToFolders\Logs\FolderVhdx-Startup.log'
```

## 5. Reboot and verify

Reboot before logging in if necessary, then check:

```powershell
Get-ScheduledTaskInfo -TaskName 'FolderVhdx-MountAtStartup'
Get-Volume | Where-Object FileSystem -eq 'NTFS'
Get-Content 'C:\ProgramData\VHDXToFolders\Logs\FolderVhdx-Startup.log'
```

Confirm the source path resolves to the registered VHDX and applications can
write to it. Keep the migration backup until all applications and the reboot
workflow have been verified.

## Removal

Disable an entry by setting `"Enabled": false`, or remove it from the JSON array.
To remove the task:

```powershell
Unregister-ScheduledTask -TaskName 'FolderVhdx-MountAtStartup' -Confirm:$false
```
