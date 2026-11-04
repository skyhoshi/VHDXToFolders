<#
.SYNOPSIS
Tests CustomVhdx with console narration of each scenario, action, and verification.
.DESCRIPTION
Write-Host keeps diagnostic messages separate from the result objects under test.
Pester reports each test's pass/fail status after its diagnostic messages.
.EXAMPLE
Invoke-Pester -Script '.\Mount-CustomVHDX.Tests.ps1'
#>
$scriptPath = Join-Path $PSScriptRoot 'Mount-CustomVHDX.ps1'
$modulePath = Join-Path $PSScriptRoot 'CustomVhdx\CustomVhdx.psd1'
Import-Module $modulePath -Force -ErrorAction Stop

Describe 'Custom VHDX module packaging' {
    It 'Provides a valid manifest with only the five public functions exported' {
        Write-Host "[Action] Validate the module manifest at '$modulePath' and inspect its exported commands."
        $manifest = Test-ModuleManifest -Path $modulePath -ErrorAction Stop
        Write-Host "[Verify] Expected module CustomVhdx version 1.0.0; found $($manifest.Name) version $($manifest.Version)."
        $manifest.Name | Should Be 'CustomVhdx'
        $manifest.Version.ToString() | Should Be '1.0.0'
        $exports = @((Get-Command -Module CustomVhdx).Name | Sort-Object)
        Write-Host "[Verify] Only the five public functions should be exported; found: $($exports -join ', '). Assert-CustomVhdxDrive must remain private."
        ($exports -join ',') | Should Be 'Get-DefaultCustomVhdxDrive,Import-CustomVhdxDrive,Save-CustomVhdxDrive,Show-CustomVhdxDriveEditor,Sync-CustomVhdxDrive'
        @(Get-Command Assert-CustomVhdxDrive -ErrorAction SilentlyContinue).Count | Should Be 0
    }

    It 'Keeps every function in its own matching file' {
        Write-Host '[Action] Inspect the Public and Private PowerShell files for syntax errors and function definitions.'
        $moduleRoot = Split-Path $modulePath
        $files = @(Get-ChildItem -LiteralPath (Join-Path $moduleRoot 'Public'), (Join-Path $moduleRoot 'Private') -Filter '*.ps1')
        Write-Host "[Verify] Expected six function files; found $($files.Count). Each must contain one function matching its filename."
        $files.Count | Should Be 6
        foreach ($file in $files) {
            Write-Host "[Action] Parse '$($file.Name)' and check its function name."
            $tokens = $null
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
            $parseErrors.Count | Should Be 0
            $functions = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))
            $functions.Count | Should Be 1
            $functions[0].Name | Should Be $file.BaseName
        }
    }

    It 'Imports without creating configuration or opening the editor' {
        Write-Host '[Setup] Redirect LOCALAPPDATA to an isolated TestDrive location to detect import side effects.'
        $previousLocalAppData = $env:LOCALAPPDATA
        try {
            $env:LOCALAPPDATA = Join-Path $TestDrive 'module-import'
            Write-Host '[Action] Force-import the module; expect no pipeline output, configuration directory, or editor.'
            $output = @(Import-Module $modulePath -Force -ErrorAction Stop)
            Write-Host "[Verify] Import returned $($output.Count) objects; '$env:LOCALAPPDATA' should not exist."
            $output.Count | Should Be 0
            (Test-Path -LiteralPath $env:LOCALAPPDATA) | Should Be $false
        }
        finally {
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }
}

InModuleScope CustomVhdx {
    Describe 'Custom VHDX drive settings' {
        $scriptPath = Join-Path (Split-Path (Get-Module CustomVhdx).ModuleBase) 'Mount-CustomVHDX.ps1'
        . $scriptPath -ConfigPath (Join-Path $TestDrive 'initial.clixml')

        # Local stubs prevent any real disk operation, even if a mock is missed.
        function Get-VHD {
            [CmdletBinding()]
            param([string]$Path)
            throw "Unexpected real VHD query: $Path"
        }
        function Mount-VHD {
            [CmdletBinding()]
            param([string]$Path)
            throw "Unexpected real mount: $Path"
        }
        function Dismount-VHD {
            [CmdletBinding()]
            param([string]$Path)
            throw "Unexpected real dismount: $Path"
        }

        BeforeEach {
            $config = Join-Path $TestDrive 'settings.clixml'
            $entries = @(
                [pscustomobject]@{ Path = 'E:\Test Drives\enabled.vhdx'; IsEnabled = $true }
                [pscustomobject]@{ Path = 'E:\Test Drives\disabled.vhdx'; IsEnabled = $false }
            )
            $script:attached = @{
                'E:\Test Drives\enabled.vhdx' = $false
                'E:\Test Drives\disabled.vhdx' = $true
            }
            Mock Get-VHD { [pscustomobject]@{ Attached = $script:attached[$Path] } }
            Mock Mount-VHD { $script:attached[$Path] = $true }
            Mock Dismount-VHD { $script:attached[$Path] = $false }
            Mock Test-Path { $true } -ParameterFilter { $PathType -eq 'Leaf' }
        }

        It 'Initializes the seven original drives as enabled without applying changes' {
            Write-Host '[Action] Reload the configuration initialized by dot-sourcing the script.'
            $loaded = @(Import-CustomVhdxDrive -ConfigPath (Join-Path $TestDrive 'initial.clixml'))
            Write-Host "[Verify] Expected seven original paths with Boolean true flags and no mount/dismount calls; loaded $($loaded.Count) entries."
            $loaded.Count | Should Be 7
            $loaded[0].Path | Should Be 'E:\Shared Virtual Hard Drive Storage\Profile\OneDrive\Sky-M4-OneDrive.vhdx'
            $loaded[6].Path | Should Be 'E:\Shared Virtual Hard Drive Storage\Application Drives\Winamp\Winamp.vhdx'
            @($loaded | Where-Object { $_.IsEnabled -isnot [bool] -or -not $_.IsEnabled }).Count | Should Be 0
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Persists paths and real Boolean choices across reloads and replacements' {
            Write-Host "[Action] Save one enabled and one disabled drive to '$config', then reload them."
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            $loaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            Write-Host "[Verify] Expected two unchanged paths and Boolean true/false flags; loaded $($loaded.Count) entries."
            $loaded.Count | Should Be 2
            $loaded[0].Path | Should Be $entries[0].Path
            $loaded[1].Path | Should Be $entries[1].Path
            $loaded[0].IsEnabled | Should Be $true
            $loaded[1].IsEnabled | Should Be $false
            ($loaded[1].IsEnabled -is [bool]) | Should Be $true
            Write-Host '[Action] Disable the first drive and replace the saved settings.'
            $loaded[0].IsEnabled = $false
            Save-CustomVhdxDrive -Drives $loaded -ConfigPath $config
            $reloaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            Write-Host '[Verify] Both reloaded drives should be disabled and no temporary files should remain.'
            $reloaded[0].IsEnabled | Should Be $false
            $reloaded[1].IsEnabled | Should Be $false
            @(Get-ChildItem -LiteralPath $TestDrive -Filter '*.tmp').Count | Should Be 0
        }

        It 'Preserves empty and single-entry lists' {
            Write-Host '[Action] Save and reload an empty drive list; expect zero entries.'
            Save-CustomVhdxDrive -Drives @() -ConfigPath $config
            @(Import-CustomVhdxDrive -ConfigPath $config).Count | Should Be 0
            Write-Host '[Action] Replace it with one disabled drive and reload; expect that exact path and a false flag.'
            Save-CustomVhdxDrive -Drives @($entries[1]) -ConfigPath $config
            $loaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            $loaded.Count | Should Be 1
            $loaded[0].Path | Should Be $entries[1].Path
            $loaded[0].IsEnabled | Should Be $false
        }

        It 'Rejects string Booleans without overwriting valid settings' {
            Write-Host '[Setup] Save valid Boolean settings, then change the first flag to the string "false".'
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            $entries[0].IsEnabled = 'false'
            Write-Host '[Action] Attempt to save the invalid flag; expect a Boolean IsEnabled error.'
            { Save-CustomVhdxDrive -Drives $entries -ConfigPath $config } | Should Throw 'Boolean IsEnabled'
            $loaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            Write-Host '[Verify] Reloaded flags should still be the original Boolean true/false values.'
            $loaded[0].IsEnabled | Should Be $true
            $loaded[1].IsEnabled | Should Be $false
        }

        It 'Rejects malformed entries and duplicate normalized paths' {
            Write-Host '[Verify] Relative paths, non-image extensions, and empty paths must be rejected.'
            foreach ($badPath in @('relative.vhdx', 'E:\not-a-drive.txt', '')) {
                Write-Host "[Action] Attempt to save invalid path '$badPath'; expect an absolute VHD/VHDX Path error."
                $entries[0].Path = $badPath
                { Save-CustomVhdxDrive -Drives $entries -ConfigPath $config } | Should Throw 'absolute VHD/VHDX Path'
            }
            Write-Host '[Action] Try a case-only duplicate; expect a Duplicate drive path error.'
            $entries[0].Path = 'E:\Test Drives\DISABLED.vhdx'
            { Save-CustomVhdxDrive -Drives $entries -ConfigPath $config } | Should Throw 'Duplicate drive path'
            Write-Host '[Action] Try a duplicate containing sub\..; expect the same error after path normalization.'
            $entries[0].Path = 'E:\Test Drives\sub\..\disabled.vhdx'
            { Save-CustomVhdxDrive -Drives $entries -ConfigPath $config } | Should Throw 'Duplicate drive path'
        }

        It 'Reports corrupt or invalid stored data instead of resetting it' {
            Write-Host '[Action] Write malformed XML and import it; expect a parse error without modifying the file.'
            Set-Content -LiteralPath $config -Value 'not XML'
            { Import-CustomVhdxDrive -ConfigPath $config } | Should Throw 'Data at the root level'
            (Get-Content -LiteralPath $config -Raw).Trim() | Should Be 'not XML'
            Write-Host '[Action] Store valid XML with a string Boolean; expect a Boolean IsEnabled validation error.'
            Export-Clixml -InputObject @([pscustomobject]@{ Path = $entries[0].Path; IsEnabled = 'false' }) -LiteralPath $config
            { Import-CustomVhdxDrive -ConfigPath $config } | Should Throw 'Boolean IsEnabled'
        }

        It 'Mounts enabled drives and dismounts disabled drives' {
            Write-Host '[Setup] Mock an enabled/detached drive and a disabled/attached drive; no real disks are changed.'
            Write-Host '[Action] Synchronize both drives without confirmation.'
            $results = @(Sync-CustomVhdxDrive -Drives $entries -Confirm:$false)
            Write-Host "[Verify] Expected Mounted/true and Dismounted/false results with one matching mock call each; actions: $($results.Action -join ', ')."
            $results.Count | Should Be 2
            $results[0].Action | Should Be 'Mounted'
            $results[0].Attached | Should Be $true
            $results[0].Path | Should Be $entries[0].Path
            $results[1].Action | Should Be 'Dismounted'
            $results[1].Attached | Should Be $false
            $results[1].IsEnabled | Should Be $false
            Assert-MockCalled Mount-VHD -Times 1 -Exactly -Scope It -ParameterFilter { $Path -eq 'E:\Test Drives\enabled.vhdx' }
            Assert-MockCalled Dismount-VHD -Times 1 -Exactly -Scope It -ParameterFilter { $Path -eq 'E:\Test Drives\disabled.vhdx' }
        }

        It 'Leaves matching attachment states alone' {
            Write-Host '[Setup] Set mocked attachment states to match both desired enablement flags.'
            $script:attached[$entries[0].Path] = $true
            $script:attached[$entries[1].Path] = $false
            Write-Host '[Action] Synchronize; expect two Unchanged results and zero mount/dismount calls.'
            $results = @(Sync-CustomVhdxDrive -Drives $entries -Confirm:$false)
            $results[0].Action | Should Be 'Unchanged'
            $results[1].Action | Should Be 'Unchanged'
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Previews both changes without altering attachment states' {
            Write-Host '[Action] Synchronize with WhatIf against the mocked detached/enabled and attached/disabled drives.'
            $results = @(Sync-CustomVhdxDrive -Drives $entries -WhatIf)
            Write-Host "[Verify] Both actions should be Skipped, attachment states unchanged, and mount/dismount calls absent; actions: $($results.Action -join ', ')."
            $results[0].Action | Should Be 'Skipped'
            $results[0].Attached | Should Be $false
            $results[1].Action | Should Be 'Skipped'
            $results[1].Attached | Should Be $true
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Honors WhatIf through the script entry point' {
            Write-Host '[Setup] Save two drives needing opposite changes and mock their current attachment states.'
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            Mock Get-VHD { [pscustomobject]@{ Attached = ($Path -eq 'E:\Test Drives\disabled.vhdx') } }
            Write-Host '[Action] Invoke the script with Action Sync and WhatIf; expect two Skipped results and no mount/dismount calls.'
            $results = @(& $scriptPath -Action Sync -ConfigPath $config -WhatIf -Confirm:$false)
            $results.Count | Should Be 2
            $results[0].Action | Should Be 'Skipped'
            $results[1].Action | Should Be 'Skipped'
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Preserves dot-sourced loading without opening the editor or syncing' {
            Write-Host '[Action] Save the two configured drives and dot-source the script without selecting an action.'
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            . $scriptPath -ConfigPath $config
            Write-Host "[Verify] Expected both entries in saved order, the second disabled, and zero disk calls; loaded paths: $($Drives.Path -join ', ')."
            $Drives.Count | Should Be 2
            $Drives[0].Path | Should Be $entries[0].Path
            $Drives[1].IsEnabled | Should Be $false
            Assert-MockCalled Get-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Checks every image exists before changing any drive' {
            Write-Host '[Setup] Mock the second image as missing while the first image exists.'
            Mock Test-Path { $false } -ParameterFilter { $PathType -eq 'Leaf' -and $LiteralPath -eq 'E:\Test Drives\disabled.vhdx' }
            Write-Host '[Action] Synchronize; expect a file-not-found error before any query, mount, or dismount call.'
            { Sync-CustomVhdxDrive -Drives $entries -Confirm:$false } | Should Throw 'file not found'
            Assert-MockCalled Get-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Surfaces mount failures and stops subsequent changes' {
            Write-Host '[Setup] Make the mocked mount operation throw "Mount failed".'
            Mock Mount-VHD { throw 'Mount failed' }
            Write-Host '[Action] Synchronize both drives; expect the mount error to propagate and prevent the subsequent dismount.'
            { Sync-CustomVhdxDrive -Drives $entries -Confirm:$false } | Should Throw 'Mount failed'
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Surfaces dismount failures' {
            Write-Host '[Setup] Make the mocked dismount operation throw "Dismount failed".'
            Mock Dismount-VHD { throw 'Dismount failed' }
            Write-Host '[Action] Synchronize only the disabled/attached drive; expect the dismount error to propagate.'
            { Sync-CustomVhdxDrive -Drives @($entries[1]) -Confirm:$false } | Should Throw 'Dismount failed'
        }

        It 'Rejects operations that do not reach the requested state' {
            Write-Host '[Setup] Let the mocked mount return without changing the attachment state.'
            Mock Mount-VHD {}
            Write-Host '[Action] Synchronize the enabled drive; expect an attachment-state error rather than a false success.'
            { Sync-CustomVhdxDrive -Drives @($entries[0]) -Confirm:$false } | Should Throw 'attachment state'
        }

        It 'Saves checkbox changes through the graphical interface without applying them' {
            Write-Host '[Setup] Save the original enabled/disabled pair and prepare a timer to operate the real editor.'
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            Add-Type -AssemblyName System.Windows.Forms
            $timer = [System.Windows.Forms.Timer]::new()
            $timer.Interval = 200
            $timer.Add_Tick({
                $editor = [System.Windows.Forms.Application]::OpenForms |
                    Where-Object Text -eq 'Custom VHDX drive settings' | Select-Object -First 1
                if ($null -ne $editor) {
                    $this.Stop()
                    Write-Host '[Action] Editor found: uncheck the first drive, check the second, and click Save.'
                    $editor.Controls['Drives'].SetItemChecked(0, $false)
                    $editor.Controls['Drives'].SetItemChecked(1, $true)
                    $editor.Controls['Save'].PerformClick()
                }
            })
            try {
                Write-Host '[Action] Open the editor; the timer will change and save its checkboxes.'
                $timer.Start()
                $updated = @(Show-CustomVhdxDriveEditor -Drives $entries -ConfigPath $config)
            }
            finally {
                $timer.Dispose()
            }
            Write-Host '[Verify] Returned and persisted flags should be false/true, the input should remain unchanged, and no disk operations should occur.'
            $updated[0].IsEnabled | Should Be $false
            $updated[1].IsEnabled | Should Be $true
            $loaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            $loaded[0].IsEnabled | Should Be $false
            $loaded[1].IsEnabled | Should Be $true
            $entries[0].IsEnabled | Should Be $true
            Assert-MockCalled Mount-VHD -Times 0 -Exactly -Scope It
            Assert-MockCalled Dismount-VHD -Times 0 -Exactly -Scope It
        }

        It 'Discards checkbox changes when the graphical editor is cancelled' {
            Write-Host '[Setup] Save the original enabled/disabled pair and prepare a timer to cancel the real editor.'
            Save-CustomVhdxDrive -Drives $entries -ConfigPath $config
            Add-Type -AssemblyName System.Windows.Forms
            $timer = [System.Windows.Forms.Timer]::new()
            $timer.Interval = 200
            $timer.Add_Tick({
                $editor = [System.Windows.Forms.Application]::OpenForms |
                    Where-Object Text -eq 'Custom VHDX drive settings' | Select-Object -First 1
                if ($null -ne $editor) {
                    $this.Stop()
                    Write-Host '[Action] Editor found: uncheck the first drive, then click Cancel.'
                    $editor.Controls['Drives'].SetItemChecked(0, $false)
                    $editor.Controls['Cancel'].PerformClick()
                }
            })
            try {
                Write-Host '[Action] Open the editor; the timer will change a checkbox and cancel.'
                $timer.Start()
                $updated = @(Show-CustomVhdxDriveEditor -Drives $entries -ConfigPath $config)
            }
            finally {
                $timer.Dispose()
            }
            Write-Host '[Verify] The returned first drive should remain enabled and persisted flags should still be true/false.'
            $updated[0].IsEnabled | Should Be $true
            $loaded = @(Import-CustomVhdxDrive -ConfigPath $config)
            $loaded[0].IsEnabled | Should Be $true
            $loaded[1].IsEnabled | Should Be $false
        }
    }
}
