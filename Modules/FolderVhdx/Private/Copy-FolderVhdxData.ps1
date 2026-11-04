function Copy-FolderVhdxData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Source,
        [Parameter(Mandatory)]
        [string]$Destination
    )

    # Robocopy uses nonzero success codes; PowerShell 7 native-error promotion must not override them.
    $PSNativeCommandUseErrorActionPreference = $false
    & robocopy.exe $Source $Destination /E /COPYALL /DCOPY:DAT /XJ /R:1 /W:1 /NP |
        ForEach-Object { Write-Verbose $_ }
    $copyExitCode = $LASTEXITCODE
    if ($copyExitCode -ge 4) {
        throw "Robocopy reported mismatches or failures (exit code $copyExitCode). The backup has been retained."
    }
}
