# Get-ItemProperty IIS:\AppPools\p-engapi | Select * 
# Get-ItemProperty IIS:\AppPools\p-engine | Select *
# Get-ItemProperty IIS:\AppPools\p-engapi -name workerprocesses
# Get-ItemProperty IIS:\AppPools\p-engine -name workerprocesses

# Get-ItemProperty iis:\AppPools\p-engine -Name managedRuntimeVersion
# Get-ItemProperty iis:\AppPools\p-engapi -Name managedRuntimeVersion

# Set-ItemProperty IIS:\AppPools\p-engapi -name managedRuntimeVersion -Value ""

. "$env:OneDriveCommercial\Documents\PowerShell\Scripts\listmethodsinps1file.ps1"
