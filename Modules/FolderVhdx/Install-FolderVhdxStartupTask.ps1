[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateNotNullOrEmpty()]
    [string]$TaskName = 'FolderVhdx-MountAtStartup',
    [ValidateNotNullOrEmpty()]
    [string]$RegistryPath = (Join-Path $PSScriptRoot 'Migrations.json')
)

$ErrorActionPreference = 'Stop'
$startupScript = Join-Path $PSScriptRoot 'Start-FolderVhdxMigrations.ps1'
$registryPath = [IO.Path]::GetFullPath($RegistryPath)
$startupScript = [IO.Path]::GetFullPath($startupScript)

if (-not (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue)) {
    throw 'Register-ScheduledTask is unavailable. Run this installer on Windows with Scheduled Tasks support.'
}

$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this installer in an elevated PowerShell session.'
}

$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$startupScript`" -RegistryPath `"$registryPath`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$trigger.Delay = 'PT30S'
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
$taskPrincipal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

if ($PSCmdlet.ShouldProcess($TaskName, 'Register the boot-time FolderVhdx startup task')) {
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $taskPrincipal -Description `
        'Mounts registered FolderVhdx VHDX files and restores their folder access paths before logon.' -Force
}
