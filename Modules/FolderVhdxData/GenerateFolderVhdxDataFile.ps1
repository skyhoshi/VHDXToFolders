Import-Module ImportExcel
<#[pscustomobject]@{
    SourcePath = 'C:\Downloads\Library'
    VhdxPath = 'E:\VirtualDisks\Library.vhdx'
    SizeBytes = 1099511627776
    VolumeLabel = 'Library'
    Ready = $false
} | Export-Excel -Path '.\FolderVhdx.Full.xlsx' -WorksheetName 'FolderVhdx' -AutoSize
#>

$ListStorageLocation = "C:\Users\marcus.SORAFAMILY\.config\VHDXToFolders\FolderVhdx.Full.xlsx"
$DefaultLocalVhdxPath = 'E:\Shared Virtual Hard Drive Storage\AppData Drives\Local\'
$DefaultRoamingVhdxPath = 'E:\Shared Virtual Hard Drive Storage\AppData Drives\Roaming\'
$DefaultVhdxSize = 1TB;
$Exclusions = @(".*", "Temp", "Microsoft", "Programs", "Packages", "Speech");

$ListStorageLocation = "$env:USERPROFILE\.config\VHDXToFolders\FolderVhdx.Full.xlsx"
$DefaultLocalVhdxPath = 'C:\Shared Virtual Hard Drive Storage\AppData Drives\Local\'
$DefaultRoamingVhdxPath = 'C:\Shared Virtual Hard Drive Storage\AppData Drives\Roaming\'

#Get Folders from ~/AppData/Local
$localAppDataFolders = @(Get-ChildItem -Path "$env:LOCALAPPDATA" -Directory -Exclude $Exclusions)
#$localAppDataFolders | Select FullName,Name

$localFolderCount = $localAppDataFolders.Count
$localFolderIndex = 0
try {
  $localAppDataFoldersWithStats = $localAppDataFolders | Foreach-Object {
    Write-Progress -Activity 'Scanning Local AppData folders' `
      -Status "Folder $($localFolderIndex + 1) of ${localFolderCount}: $($_.Name)" `
      -PercentComplete ([math]::Floor(($localFolderIndex / $localFolderCount) * 100))
    $folderVhdxData = [pscustomobject]@{
      SourcePath = $_.FullName
      VhdxPath = "$DefaultLocalVhdxPath$($_.Name.Replace(' ', '')).vhdx"
      InitialSizeNeeded = (Get-ChildItem -Path $_.FullName -Recurse | Measure-Object -Property Length -Sum).Sum;
      SizeBytes = $DefaultVhdxSize
      VolumeLabel = $_.Name.Replace(' ', '')
      Ready = $false
    }
    $localFolderIndex++
    #Write-Host ($folderVhdxData | Out-String);
    $folderVhdxData;
  } #| Export-Excel -Path '.\FolderVhdx.Full.xlsx' -WorksheetName 'FolderVhdx' -AutoSize
} finally {
  Write-Progress -Activity 'Scanning Local AppData folders' -Completed
}
# Export the list of local AppData folders to an Excel file
#$localAppDataFolders | Select-Object FullName | Export-Excel -Path '.\LocalAppDataFolders.xlsx' -WorksheetName 'LocalAppData' -AutoSize

#Get Folders from ~/AppData/Roaming
$roamingAppDataFolders = @(Get-ChildItem -Path "$env:APPDATA" -Directory -Exclude $Exclusions)
#$roamingAppDataFolders | Select FullName,Name

$roamingFolderCount = $roamingAppDataFolders.Count
$roamingFolderIndex = 0
try {
  $roamingAppDataFoldersWithStats = $roamingAppDataFolders | Foreach-Object {
    Write-Progress -Activity 'Scanning Roaming AppData folders' `
      -Status "Folder $($roamingFolderIndex + 1) of ${roamingFolderCount}: $($_.Name)" `
      -PercentComplete ([math]::Floor(($roamingFolderIndex / $roamingFolderCount) * 100))
    $folderVhdxData = [pscustomobject]@{
      SourcePath = $_.FullName
      VhdxPath = "$DefaultRoamingVhdxPath$($_.Name.Replace(' ', '')).vhdx"
      InitialSizeNeeded = (Get-ChildItem -Path $_.FullName -Recurse | Measure-Object -Property Length -Sum).Sum;
      SizeBytes = $DefaultVhdxSize
      VolumeLabel = $_.Name.Replace(' ', '')
      Ready = $false
    }
    $roamingFolderIndex++
    #Write-Host ($folderVhdxData | Out-String);
    $folderVhdxData;
  } #| Export-Excel -Path '.\FolderVhdx.Full.xlsx' -WorksheetName 'FolderVhdx' -AutoSize
} finally {
  Write-Progress -Activity 'Scanning Roaming AppData folders' -Completed
}
#$MasterList = Join-Object -Left $localAppDataFoldersWithStats -Right $roamingAppDataFoldersWithStats -On 'FullName'

$MasterList = @(
    (@($localAppDataFoldersWithStats) + @($roamingAppDataFoldersWithStats)) |
        Where-Object { $null -ne $_ }
)

$MasterList | Export-Excel -Path $ListStorageLocation -WorksheetName 'FolderVhdx' -AutoSize -TableName 'AppDataList' -TableTotalSettings @{'InitialSizeNeeded'='Sum'; 'SizeBytes'='Sum'}    
#$MasterList;
Write-Host "Master list exported to $ListStorageLocation";
# Export the list of roaming AppData folders to an Excel file
#$roamingAppDataFolders | Select-Object FullName | Export-Excel -Path '.\RoamingAppDataFolders.xlsx' -WorksheetName 'RoamingAppData' -AutoSize