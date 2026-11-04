function Test-FolderVhdxInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Inventory,
        [Parameter(Mandatory)]
        [string]$BackupPath,
        [Parameter(Mandatory)]
        [string]$Destination
    )

    $current = Get-FolderVhdxInventory -Path $BackupPath
    if ($current.Count -ne $Inventory.Count) {
        throw 'The source changed during migration. Keep the backup and stop applications writing to it.'
    }
    foreach ($relativePath in $Inventory.Keys) {
        $expected = $Inventory[$relativePath]
        $actual = $current[$relativePath]
        if ($null -eq $actual -or $actual.IsDirectory -ne $expected.IsDirectory -or
            $actual.Length -ne $expected.Length -or $actual.Hash -ne $expected.Hash) {
            throw "The source changed during migration: '$relativePath'."
        }
        $target = Get-Item -LiteralPath (Join-Path $Destination $relativePath) -Force -ErrorAction Stop
        if (($target.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $target.PSIsContainer -ne $expected.IsDirectory) {
            throw "Destination type mismatch: '$relativePath'."
        }
        if (-not $expected.IsDirectory) {
            $hash = (Get-FileHash -LiteralPath $target.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
            if ($target.Length -ne $expected.Length -or $hash -ne $expected.Hash) {
                throw "Destination content verification failed: '$relativePath'."
            }
        }
    }
}
