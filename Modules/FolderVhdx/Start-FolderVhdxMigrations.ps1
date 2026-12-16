[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$RegistryPath = (Join-Path $PSScriptRoot 'Migrations.json')
)

$ErrorActionPreference = 'Stop'
$registryPath = [IO.Path]::GetFullPath($RegistryPath)
$logDirectory = Join-Path $env:ProgramData 'VHDXToFolders\Logs'
$logPath = Join-Path $logDirectory 'FolderVhdx-Startup.log'
$failureCount = 0

function Write-FolderVhdxLog {
    param([Parameter(Mandatory)][string]$Message)
    $line = '{0:u} {1}' -f [datetime]::UtcNow, $Message
    Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8
}

try {
    $null = New-Item -LiteralPath $logDirectory -ItemType Directory -Force -ErrorAction Stop
}
catch {
    throw "Unable to create startup log directory '$logDirectory': $($_.Exception.Message)"
}

if ($env:OS -ne 'Windows_NT') {
    throw 'FolderVhdx startup requires Windows.'
}

$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run FolderVhdx startup as Administrator or SYSTEM.'
}

foreach ($command in @('Mount-VHD', 'Get-VHD', 'Get-Partition', 'Get-Volume', 'Add-PartitionAccessPath')) {
    $null = Get-Command -Name $command -ErrorAction Stop
}

if (-not (Test-Path -LiteralPath $registryPath -PathType Leaf)) {
    throw "Migration registry not found: '$registryPath'. Copy Migrations.example.json to Migrations.json and add enabled entries."
}

try {
    $registry = Get-Content -LiteralPath $registryPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
}
catch {
    throw "Migration registry contains invalid JSON at '$registryPath': $($_.Exception.Message)"
}

$migrations = @($registry)
if ($registry -is [PSCustomObject] -and $registry.PSObject.Properties.Name -contains 'Migrations') {
    $migrations = @($registry.Migrations)
}

Write-FolderVhdxLog "Starting registry '$registryPath' with $($migrations.Count) entry/entries."

$results = foreach ($migration in $migrations) {
    if ($null -eq $migration) {
        continue
    }

    $enabled = $true
    if ($migration.PSObject.Properties.Name -contains 'Enabled') {
        $enabled = [bool]$migration.Enabled
    }
    if (-not $enabled) {
        continue
    }

    $sourcePath = [string]$migration.SourcePath
    $vhdxPath = [string]$migration.VhdxPath

    try {
        foreach ($path in @($sourcePath, $vhdxPath)) {
            if (-not $path -or $path -notmatch '^[A-Za-z]:\\' -or $path -match '[*?\[\]]') {
                throw "Migration paths must be absolute local paths without wildcard characters: '$path'."
            }
        }
        $sourcePath = [IO.Path]::GetFullPath($sourcePath).TrimEnd('\')
        $vhdxPath = [IO.Path]::GetFullPath($vhdxPath)
        if ([IO.Path]::GetExtension($vhdxPath) -ine '.vhdx') {
            throw "VhdxPath must end in .vhdx: '$vhdxPath'."
        }
        if (-not (Test-Path -LiteralPath $vhdxPath -PathType Leaf)) {
            throw "Registered VHDX not found: '$vhdxPath'."
        }
        if (-not (Test-Path -LiteralPath $sourcePath)) {
            $null = [IO.Directory]::CreateDirectory($sourcePath)
        }
        elseif (-not (Get-Item -LiteralPath $sourcePath -Force).PSIsContainer) {
            throw "SourcePath is not a directory: '$sourcePath'."
        }

        $children = @(Get-ChildItem -LiteralPath $sourcePath -Force)
        $vhd = Get-VHD -Path $vhdxPath -ErrorAction Stop
        if (-not $vhd.Attached) {
            $null = Mount-VHD -Path $vhdxPath -NoDriveLetter -ErrorAction Stop
            $vhd = Get-VHD -Path $vhdxPath -ErrorAction Stop
        }
        if (-not $vhd.Attached -or $null -eq $vhd.DiskNumber) {
            throw "VHDX did not attach: '$vhdxPath'."
        }

        $mountedPartition = $null
        foreach ($partition in @(Get-Partition -DiskNumber $vhd.DiskNumber -ErrorAction Stop)) {
            try {
                $volume = Get-Volume -Partition $partition -ErrorAction Stop
                if ($volume.FileSystem -eq 'NTFS') {
                    $mountedPartition = $partition
                    break
                }
            }
            catch {
                continue
            }
        }
        if ($null -eq $mountedPartition) {
            throw "No NTFS partition was found for '$vhdxPath'."
        }

        $alreadyMounted = @($mountedPartition.AccessPaths |
            Where-Object { $_.TrimEnd('\') -ieq $sourcePath }).Count -gt 0
        if (-not $alreadyMounted) {
            if ($children.Count -gt 0) {
                throw "Refusing to assign '$sourcePath': the folder is not empty."
            }
            $null = Add-PartitionAccessPath -DiskNumber $mountedPartition.DiskNumber `
                -PartitionNumber $mountedPartition.PartitionNumber `
                -AccessPath $sourcePath -ErrorAction Stop
        }

        Write-FolderVhdxLog "Mounted '$vhdxPath' at '$sourcePath'."
        [pscustomobject]@{
            SourcePath = $sourcePath
            VhdxPath = $vhdxPath
            Mounted = $true
        }
    }
    catch {
        $failureCount++
        $message = "Failed '$vhdxPath' -> '$sourcePath': $($_.Exception.Message)"
        Write-FolderVhdxLog $message
        Write-Error $message
    }
}

$results
if ($failureCount -gt 0) {
    throw "$failureCount registered FolderVhdx migration(s) failed to mount."
}
