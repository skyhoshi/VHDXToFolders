$enginePath = Join-Path (Split-Path $PSScriptRoot -Parent) 'FolderVhdx\FolderVhdx.psd1'
Import-Module $enginePath -ErrorAction Stop

function ConvertTo-FolderVhdxRecord {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$InputObject,
        [Parameter(Mandatory)]
        [int]$RecordNumber
    )

    $row = $InputObject
    if ($row -is [System.Collections.IDictionary]) {
        $row = [pscustomobject]$row
    }
    $columns = @($row.PSObject.Properties.Name)
    foreach ($column in @('SourcePath', 'VhdxPath')) {
        if ($column -notin $columns -or [string]::IsNullOrWhiteSpace([string]$row.$column)) {
            throw "Record ${RecordNumber}: $column is required."
        }
    }
    $unknown = @($columns | Where-Object { $_ -notin @('SourcePath', 'VhdxPath', 'InitialSizeNeeded', 'SizeBytes', 'VolumeLabel', 'Ready') })
    if ($unknown.Count -gt 0) {
        throw "Record ${RecordNumber}: unsupported columns: $($unknown -join ', ')."
    }

    $paths = @{}
    foreach ($column in @('SourcePath', 'VhdxPath')) {
        $path = ([string]$row.$column).Trim()
        if ($path -notmatch '^[A-Za-z]:\\' -or $path -match '[*?\[\]]') {
            throw "Record ${RecordNumber}: $column must be an absolute local path without wildcards."
        }
        $paths[$column] = [IO.Path]::GetFullPath($path).TrimEnd('\')
    }
    if ($paths.SourcePath -eq [IO.Path]::GetPathRoot($paths.SourcePath).TrimEnd('\')) {
        throw "Record ${RecordNumber}: SourcePath cannot be a drive root."
    }
    if ([IO.Path]::GetExtension($paths.VhdxPath) -ine '.vhdx') {
        throw "Record ${RecordNumber}: VhdxPath must end in .vhdx."
    }

    $size = [UInt64](1TB)
    if ('SizeBytes' -in $columns -and -not [string]::IsNullOrWhiteSpace([string]$row.SizeBytes)) {
        $text = ([string]$row.SizeBytes).Trim()
        if ($text -notmatch '^[0-9]+$' -or -not [UInt64]::TryParse($text, [ref]$size) -or
            $size -lt 1GB -or $size -gt 64TB) {
            throw "Record ${RecordNumber}: SizeBytes must be a whole number of bytes from 1 GB through 64 TB."
        }
    }
    $label = 'FolderVhdx'
    if ('VolumeLabel' -in $columns -and -not [string]::IsNullOrWhiteSpace([string]$row.VolumeLabel)) {
        $label = ([string]$row.VolumeLabel).Trim()
        if ($label.Length -gt 32) {
            throw "Record ${RecordNumber}: VolumeLabel must be at most 32 characters."
        }
    }
    $ready = $false
    if ('Ready' -in $columns -and -not [string]::IsNullOrWhiteSpace([string]$row.Ready)) {
        switch (([string]$row.Ready).Trim().ToLowerInvariant()) {
            { $_ -in @('true', '1', 'yes') } { $ready = $true }
            { $_ -in @('false', '0', 'no') } { $ready = $false }
            default { throw "Record ${RecordNumber}: Ready must be TRUE/FALSE, YES/NO, 1/0, or blank." }
        }
    }
    [pscustomobject]@{
        SourcePath = $paths.SourcePath
        VhdxPath = $paths.VhdxPath
        SizeBytes = $size
        VolumeLabel = $label
        Ready = $ready
    }
}

function Assert-FolderVhdxPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]]$Records
    )

    for ($i = 0; $i -lt $Records.Count; $i++) {
        for ($j = 0; $j -lt $Records.Count; $j++) {
            $source = $Records[$i].SourcePath
            if ($Records[$j].VhdxPath -ieq $source -or
                $Records[$j].VhdxPath.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase)) {
                throw "Record $($j + 1): VhdxPath must be outside every planned source folder."
            }
            if ($i -ne $j) {
                if ($Records[$j].SourcePath -ieq $source -or
                    $Records[$j].SourcePath.StartsWith("$source\", [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Records $($i + 1) and $($j + 1): source folders must not overlap."
                }
                if ($Records[$i].VhdxPath -ieq $Records[$j].VhdxPath) {
                    throw "Records $($i + 1) and $($j + 1): VhdxPath must be unique."
                }
            }
        }
    }
}

function Import-FolderVhdxPlan {
    <#
    .SYNOPSIS
    Reads and validates a FolderVhdx migration worksheet without changing disks.
    .DESCRIPTION
    Requires ImportExcel, not Microsoft Excel. Headers occupy the first row.
    Returns provider-independent SourcePath, VhdxPath, SizeBytes, VolumeLabel and Ready records.
    .PARAMETER Path
    Path to an existing .xlsx workbook.
    .PARAMETER WorksheetName
    Worksheet to read. Defaults to FolderVhdx.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,
        [ValidateNotNullOrEmpty()]
        [string]$WorksheetName = 'FolderVhdx'
    )

    $ErrorActionPreference = 'Stop'
    $file = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Extension -ine '.xlsx') {
        throw 'Path must identify an existing .xlsx workbook.'
    }
    if (-not (Get-Module -ListAvailable -Name ImportExcel)) {
        throw 'ImportExcel is required. Install it with: Install-Module ImportExcel -Scope CurrentUser'
    }
    Import-Module ImportExcel -ErrorAction Stop
    $sheets = @(ImportExcel\Get-ExcelSheetInfo -Path $file.FullName -ErrorAction Stop)
    if ($WorksheetName -notin $sheets.Name) {
        throw "Worksheet '$WorksheetName' not found. Available worksheets: $($sheets.Name -join ', ')."
    }
    $rows = @(ImportExcel\Import-Excel -Path $file.FullName -WorksheetName $WorksheetName -ErrorAction Stop)
    if ($rows.Count -eq 0) {
        throw "Worksheet '$WorksheetName' contains no migration records."
    }
    $records = @(
        for ($i = 0; $i -lt $rows.Count; $i++) {
            ConvertTo-FolderVhdxRecord -InputObject $rows[$i] -RecordNumber ($i + 1)
        }
    )
    Assert-FolderVhdxPlan -Records $records
    $records
}

function Invoke-FolderVhdxPlan {
    <#
    .SYNOPSIS
    Migrates folders from an XLSX workbook or provider-independent records.
    .DESCRIPTION
    Validates the complete plan before invoking FolderVhdx sequentially. Stops on
    the first migration error. Records with Ready false, missing or blank are
    previewed via WhatIf. An explicit WhatIf previews every record. Confirm
    is forwarded to FolderVhdx, which owns confirmations and recovery behavior.
    .PARAMETER InputObject
    Records with SourcePath, VhdxPath, optional SizeBytes, VolumeLabel and Ready.
    A future SQL reader can emit this same contract.
    .PARAMETER RemoveSourceBackup
    Explicitly enables FolderVhdx's separately confirmed, verified backup removal.
    .EXAMPLE
    Invoke-FolderVhdxPlan -Path '.\FolderVhdx.xlsx' -WhatIf
    .EXAMPLE
    Import-FolderVhdxPlan -Path '.\FolderVhdx.xlsx' | Invoke-FolderVhdxPlan
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Workbook')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Workbook')]
        [ValidateNotNullOrEmpty()]
        [string]$Path,
        [Parameter(ParameterSetName = 'Workbook')]
        [ValidateNotNullOrEmpty()]
        [string]$WorksheetName = 'FolderVhdx',
        [Parameter(Mandatory, ValueFromPipeline, ParameterSetName = 'Records')]
        [ValidateNotNullOrEmpty()]
        [object[]]$InputObject,
        [switch]$RemoveSourceBackup
    )

    begin {
        $ErrorActionPreference = 'Stop'
        $records = [System.Collections.Generic.List[object]]::new()
    }
    process {
        if ($PSCmdlet.ParameterSetName -eq 'Records') {
            foreach ($row in $InputObject) {
                $records.Add((ConvertTo-FolderVhdxRecord -InputObject $row -RecordNumber ($records.Count + 1)))
            }
        }
    }
    end {
        if ($PSCmdlet.ParameterSetName -eq 'Workbook') {
            foreach ($record in @(Import-FolderVhdxPlan -Path $Path -WorksheetName $WorksheetName)) {
                $records.Add($record)
            }
        }
        if ($records.Count -eq 0) {
            throw 'The migration plan contains no records.'
        }
        Assert-FolderVhdxPlan -Records $records.ToArray()
        foreach ($record in $records) {
            if (-not $record.Ready) {
                Write-Verbose "Ready is false for '$($record.SourcePath)'; previewing without changing the folder."
            }
            $arguments = @{
                SourcePath = $record.SourcePath
                VhdxPath = $record.VhdxPath
                SizeBytes = $record.SizeBytes
                VolumeLabel = $record.VolumeLabel
                RemoveSourceBackup = $RemoveSourceBackup.IsPresent
                WhatIf = [bool]($WhatIfPreference -or -not $record.Ready)
                ErrorAction = 'Stop'
            }
            if ($PSBoundParameters.ContainsKey('Confirm')) {
                $arguments.Confirm = [bool]$PSBoundParameters['Confirm']
            }
            ConvertTo-FolderVhdx @arguments
        }
    }
}

Export-ModuleMember -Function Import-FolderVhdxPlan, Invoke-FolderVhdxPlan
