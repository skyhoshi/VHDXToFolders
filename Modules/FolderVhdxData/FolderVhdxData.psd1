@{
    RootModule = 'FolderVhdxData.psm1'
    ModuleVersion = '1.0.0'
    GUID = 'b80c4ea5-0d9d-4876-bab5-7d79f1cb7892'
    Author = 'VHDXToFolders contributors'
    Description = 'Loads XLSX migration plans and delegates folder migrations to FolderVhdx.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('Import-FolderVhdxPlan', 'Invoke-FolderVhdxPlan')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
