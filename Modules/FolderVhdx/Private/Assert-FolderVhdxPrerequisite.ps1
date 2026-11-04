function Assert-FolderVhdxPrerequisite {
    [CmdletBinding()]
    param()

    if ($env:OS -ne 'Windows_NT') {
        throw 'FolderVhdx requires Windows.'
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Run PowerShell as Administrator before migrating a folder.'
    }
    foreach ($command in @(
        'New-VHD', 'Mount-VHD', 'Get-VHD', 'Dismount-VHD', 'Get-Disk',
        'Initialize-Disk', 'New-Partition', 'Format-Volume', 'Get-Volume',
        'Get-Partition', 'Add-PartitionAccessPath', 'Remove-PartitionAccessPath', 'robocopy.exe'
    )) {
        $null = Get-Command -Name $command -ErrorAction Stop
    }
}
