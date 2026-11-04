function Get-FolderVhdxInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $root = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "The source or backup is no longer an ordinary directory: '$Path'."
    }
    $entries = @{}
    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        foreach ($item in Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Reparse points are not supported inside the source: '$($item.FullName)'."
            }
            $relativePath = $item.FullName.Substring($Path.Length).TrimStart('\')
            $hash = $null
            $length = 0L
            if ($item.PSIsContainer) {
                $pending.Push($item.FullName)
            }
            else {
                $length = $item.Length
                $hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
            }
            $entries[$relativePath] = [pscustomobject]@{
                IsDirectory = $item.PSIsContainer
                Length = $length
                Hash = $hash
            }
        }
    }
    return ,$entries
}
