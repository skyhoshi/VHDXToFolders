@{
    RootModule = 'FolderVhdx.psm1'
    ModuleVersion = '1.0.0'
    GUID = '5f32045c-8e10-47a2-8818-3915918d9ed3'
    Author = 'VHDXToFolders contributors'
    Description = 'Migrates an existing folder to a new folder-mounted VHDX with verified copying and optional backup removal.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @('ConvertTo-FolderVhdx')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
