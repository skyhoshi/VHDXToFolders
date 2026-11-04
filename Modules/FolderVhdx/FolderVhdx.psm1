foreach ($file in @(
    'Private\Assert-FolderVhdxPrerequisite.ps1'
    'Private\Get-FolderVhdxInventory.ps1'
    'Private\Test-FolderVhdxInventory.ps1'
    'Private\Copy-FolderVhdxData.ps1'
    'Public\ConvertTo-FolderVhdx.ps1'
)) {
    . (Join-Path $PSScriptRoot $file)
}

Export-ModuleMember -Function ConvertTo-FolderVhdx
