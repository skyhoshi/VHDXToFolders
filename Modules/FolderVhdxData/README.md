# FolderVhdxData

A standalone data-loading companion to [FolderVhdx](../FolderVhdx/README.md).
It reads `.xlsx` workbooks and delegates migrations to FolderVhdx without
changing that module. It does not use the repository's older project spreadsheets.

## Installation

Keep `FolderVhdxData` and `FolderVhdx` beside each other under `Modules`.
PowerShell 5.1 or later is required. XLSX loading uses the community **ImportExcel**
module; Microsoft Excel does not need to be installed. No dependencies are
installed automatically.

```powershell
Install-Module ImportExcel -Scope CurrentUser
Import-Module '.\Modules\FolderVhdxData\FolderVhdxData.psd1'
```

Actual migrations require Administrator PowerShell on Windows and FolderVhdx's
Hyper-V, Storage and Robocopy prerequisites. Close writers and take an independent
backup before executing.

## New workbook definition

Create a worksheet named **FolderVhdx**, with headers in row 1 and one migration
per subsequent row. Use only these columns:

| Column | Required | Definition |
| --- | --- | --- |
| SourcePath | Yes | Absolute local folder path, for example `C:\Downloads\Library`. |
| VhdxPath | Yes | Absolute path of a new `.vhdx`, for example `E:\VirtualDisks\Library.vhdx`. |
| SizeBytes | No | Whole number of bytes, from 1073741824 (1 GB) through 70368744177664 (64 TB). Blank defaults to 1099511627776 (1 TB). |
| VolumeLabel | No | Up to 32 characters. Blank defaults to `FolderVhdx`. |
| Ready | No | `TRUE` runs the migration; `FALSE`, blank or missing previews it without changes. `YES`/`NO` and `1`/`0` are also accepted, case-insensitively. |

Paths are literal, not PowerShell expressions: environment variables, `~`, UNC
paths and wildcards are not supported. Store paths as text and SizeBytes as an
integer, not a formula or a string such as `1TB`. Blank optional cells use the
defaults. Missing required values and unknown columns cause terminating errors.
Source folders cannot overlap, VHDX paths must be unique, and every VHDX must be
outside every planned source folder.

**Existing workbooks without a `Ready` column now preview every row.** Set
`Ready` to `TRUE` for each migration you want to execute. Invalid values stop the
entire plan before any migration begins.

Copy the included `FolderVhdx.example.xlsx` and edit its paths before executing.
Alternatively, create a workbook:

```powershell
Import-Module ImportExcel
[pscustomobject]@{
    SourcePath = 'C:\Downloads\Library'
    VhdxPath = 'E:\VirtualDisks\Library.vhdx'
    SizeBytes = 1099511627776
    VolumeLabel = 'Library'
    Ready = $false
} | Export-Excel -Path '.\FolderVhdx.xlsx' -WorksheetName 'FolderVhdx' -AutoSize
```

## Preview and execute

```powershell
# Load and inspect records; no disk operations.
$plan = Import-FolderVhdxPlan -Path '~\.config\VHDXToFolders\FolderVhdx.Current.xlsx'
$plan | Format-Table

# Preview via FolderVhdx; no elevation or disk changes.
$plan | Invoke-FolderVhdxPlan -WhatIf

# Set Ready to TRUE on the rows to execute, then retain backups by default.
$results = Invoke-FolderVhdxPlan -Path '~\.config\VHDXToFolders\FolderVhdx.Current.xlsx' -Verbose
$results

# A different worksheet is supported.
Invoke-FolderVhdxPlan -Path '~\.config\VHDXToFolders\FolderVhdx.Current.xlsx' -WorksheetName 'Downloads' -WhatIf

# Explicit opt-in only; never taken from spreadsheet cells.
Invoke-FolderVhdxPlan -Path '~\.config\VHDXToFolders\FolderVhdx.Current.xlsx' -RemoveSourceBackup
```

Rows with `Ready` false, blank or missing are always passed to FolderVhdx with
`-WhatIf`, even if the command specifies `-WhatIf:$false` or `-Confirm:$false`.
Rows with `Ready` true run normally, unless the command specifies `-WhatIf`,
which previews all rows. FolderVhdx performs its usual path checks even for a
preview, and an error stops the batch. `-Confirm` is forwarded to FolderVhdx,
which owns migration and backup-removal confirmations. `-Confirm:$false`
suppresses both; use it only after reviewing the plan. Successful results are
FolderVhdx's original recovery records, without replacing or hiding their fields.

All record/schema and cross-record checks finish before the first migration.
Filesystem, capacity and platform checks are performed by FolderVhdx per
migration, not as a transactional batch preflight. Execution is sequential and
stops on the first error; previously completed migrations are not rolled back.
Keep emitted results and consult FolderVhdx's recovery instructions if an error
occurs. This module does not configure reboot attachment or overwrite existing
VHDX files.

## Future SQL Server source

XLSX is currently the only implemented storage provider. Execution also accepts
objects through `-InputObject` or the pipeline, with the same five-column contract.
A future SQL Server reader can select these columns and emit records into
`Invoke-FolderVhdxPlan`; the validation and migration engine do not need to change.
No SQL connection, credentials, query execution or database schema is configured
by this module today. Record-only execution does not require ImportExcel.

## Tests

Use Pester 4.10.1 (the older Pester bundled with Windows is not supported by
this suite). From the repository root:

```powershell
Install-Module Pester -RequiredVersion 4.10.1 -Scope CurrentUser
Import-Module Pester -RequiredVersion 4.10.1
Invoke-Pester -Script '.\Modules\FolderVhdxData\FolderVhdxData.Tests.ps1'
```

Disk operations are mocked, except for a real, read-only `-WhatIf` preview.
Real XLSX round-trip tests run when ImportExcel is installed.
