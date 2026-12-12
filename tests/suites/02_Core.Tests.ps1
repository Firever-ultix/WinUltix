# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 02: CORE LAYER CONTRACTS & ISOLATED RUNTIME TESTS (TIER 2)
# Scope : src\Modules\Core_Runtime.ps1, Core_Engine.ps1, Core_UI.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero OS/Registry/Disk Mutations
# ==========================================

[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [switch]$EmitJsonResult,
    [switch]$FailFast
)

Set-StrictMode -Version Latest

$harnessPath = Join-Path (Split-Path -Path $PSScriptRoot -Parent) "TestHarness.ps1"
. $harnessPath

Initialize-UltixTestSuite -Name "02_Core" -Tier "Mock" -FailFast:$FailFast

$disposables = [System.Collections.Generic.List[System.IDisposable]]::new()

function Get-CoreAstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name
    }, $true) | Select-Object -First 1)
}

try {
    $root        = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $modulesDir  = Join-Path $root "src\Modules"
    $runtimePath = Join-Path $modulesDir "Core_Runtime.ps1"
    $enginePath  = Join-Path $modulesDir "Core_Engine.ps1"
    $uiPath      = Join-Path $modulesDir "Core_UI.ps1"

    $runtimeRaw  = [System.IO.File]::ReadAllText($runtimePath, [System.Text.UTF8Encoding]::new($false))
    $engineRaw   = [System.IO.File]::ReadAllText($enginePath, [System.Text.UTF8Encoding]::new($false))
    $uiRaw       = [System.IO.File]::ReadAllText($uiPath, [System.Text.UTF8Encoding]::new($false))

    $engineAst   = (Test-UltixAstString -Content $engineRaw).Ast
    $uiAst       = (Test-UltixAstString -Content $uiRaw).Ast

    # ------------------------------------------
    # 1. STATIC ARCHITECTURAL INVARIANTS (CORE RUNTIME / ENGINE / UI)
    # ------------------------------------------
    Assert-UltixTest -Name "Core_Runtime Add-Type captures compileErrors without SilentlyContinue" `
        -Condition (($runtimeRaw -notmatch '"@\s*-ErrorAction\s+SilentlyContinue') -and
                    ($runtimeRaw -match '-ErrorVariable\s+compileErrors'))

    Assert-UltixTest -Name "Core_Runtime ExpertConsole.EnsureWindowCreated uses Monitor (no ManualResetEvent)" `
        -Condition (($runtimeRaw -notmatch '\bManualResetEvent\b') -and
                    ($runtimeRaw -match 'Monitor\.PulseAll\(readyLock\)') -and
                    ($runtimeRaw -match 'Monitor\.Wait\(readyLock,\s*remaining\)'))

    Assert-UltixTest -Name "Core_Runtime Initialize-WinUltixIcon disposes GetCurrentProcess() handle" `
        -Condition (($runtimeRaw -match '\$curProc\s*=\s*\[System\.Diagnostics\.Process\]::GetCurrentProcess\(\)') -and
                    ($runtimeRaw -match 'if\s*\(\$null\s*-ne\s*\$curProc\)\s*\{\s*\$curProc\.Dispose\(\)\s*\}'))

    $fnSetReg   = Get-CoreAstFunction -RootAst $engineAst -Name "Set-UltixRegValue"
    $fnRemReg   = Get-CoreAstFunction -RootAst $engineAst -Name "Remove-UltixRegItem"
    $fnTree     = Get-CoreAstFunction -RootAst $engineAst -Name "Remove-UltixDirectoryTree"
    $fnExpSafe  = Get-CoreAstFunction -RootAst $engineAst -Name "Restart-UltixExplorerSafe"
    $fnApplyReg = Get-CoreAstFunction -RootAst $engineAst -Name "Invoke-ApplyRegistry"

    Assert-UltixTest -Name "Core_Engine Set-UltixRegValue uses CreateSubKey + Dispose (no New-Item)" `
        -Condition (($null -ne $fnSetReg) -and
                    ($fnSetReg.Extent.Text -notmatch '\bNew-Item\b') -and
                    ($fnSetReg.Extent.Text -match 'CreateSubKey') -and
                    ($fnSetReg.Extent.Text -match '\.Dispose\(\)'))

    Assert-UltixTest -Name "Core_Engine Remove-UltixRegItem uses -Recursive ACL escalation for keys and flat for values" `
        -Condition (($null -ne $fnRemReg) -and
                    ($fnRemReg.Extent.Text -match 'Grant-UltixRegistryKeyAccess\s+-RegistryPath\s+\$Path\s+-Recursive') -and
                    ($fnRemReg.Extent.Text -match 'Grant-UltixRegistryKeyAccess\s+-RegistryPath\s+\$Path\b(?!\s+-Recursive)'))

    Assert-UltixTest -Name "Core_Engine Remove-UltixDirectoryTree guards ReparsePoint & R/H/S attributes via pure .NET" `
        -Condition (($null -ne $fnTree) -and
                    ($fnTree.Extent.Text -match 'ReparsePoint') -and
                    ($fnTree.Extent.Text -match 'ReadOnly') -and
                    ($fnTree.Extent.Text -match 'Hidden') -and
                    ($fnTree.Extent.Text -match 'System') -and
                    ($fnTree.Extent.Text -notmatch '\bRemove-Item\b'))

    Assert-UltixTest -Name "Core_Engine Restart-UltixExplorerSafe disposes Process handles and wraps restart in Invoke-UltixStep" `
        -Condition (($null -ne $fnExpSafe) -and
                    ($fnExpSafe.Extent.Text -match '\.Dispose\(\)') -and
                    ($fnExpSafe.Extent.Text -match 'Invoke-UltixStep') -and
                    ($fnExpSafe.Extent.Text -match '\bfinally\b'))

    $trackLogFilterCount = ([regex]::Matches($engineRaw, 'TrackFailureLogs\s*-and')).Count
    Assert-UltixTest -Name "Core_Engine Invoke-AsyncTask uses single deduplicated `$drainSyncQueues helper" `
        -Condition (($engineRaw -match '\$drainSyncQueues\s*=\s*\{') -and ($trackLogFilterCount -eq 1)) `
        -Detail "TrackFailureLogsMatches=$trackLogFilterCount"

    $applyRegTxt = if ($null -ne $fnApplyReg) { $fnApplyReg.Extent.Text } else { "" }
    $hardcodedZ3 = ([regex]::Matches($applyRegTxt, '-Module\s+["'']Z3_Registry["'']')).Count
    Assert-UltixTest -Name "Core_Engine Invoke-ApplyRegistry propagates -Module parameter with zero hardcoded Z3_Registry tags" `
        -Condition (($applyRegTxt -match '\[string\]\$Module\s*=\s*"Z3_Registry"') -and
                    ($hardcodedZ3 -eq 0) -and
                    ($applyRegTxt -match '-Module\s+\$ModName') -and
                    ($applyRegTxt -match 'Update-ShellEnvironment\s+-ModifiedItems\s+\$SelectedItems\s+-Module\s+\$Module')) `
        -Detail "HardcodedZ3=$hardcodedZ3"

    $engDnsFn = Get-CoreAstFunction -RootAst $engineAst -Name "Format-UltixDnsDescription"
    $uiDnsFn  = Get-CoreAstFunction -RootAst $uiAst -Name "Format-UltixDnsDescription"
    Assert-UltixTest -Name "Format-UltixDnsDescription resides solely in Core_UI.ps1 (not Core_Engine.ps1)" `
        -Condition (($null -eq $engDnsFn) -and ($null -ne $uiDnsFn))

    $fnScale = Get-CoreAstFunction -RootAst $uiAst -Name "Set-UltixFontScale"
    $scaleTxt = if ($null -ne $fnScale) { $fnScale.Extent.Text } else { "" }
    Assert-UltixTest -Name "Core_UI Set-UltixFontScale uses -ErrorAction Stop and logs warning on persistence failure" `
        -Condition (($scaleTxt -notmatch 'SilentlyContinue') -and
                    ($scaleTxt -match 'Set-ItemProperty[^\r\n]*-ErrorAction\s+Stop') -and
                    ($scaleTxt -match 'Write-GUI\s+"[^"]*\[!\][^"]*FontScaleOffset'))

    $fnBanner = Get-CoreAstFunction -RootAst $uiAst -Name "Write-UltixSystemBanner"
    $bannerTxt = if ($null -ne $fnBanner) { $fnBanner.Extent.Text } else { "" }
    Assert-UltixTest -Name "Core_UI Write-UltixSystemBanner independently initializes and disposes pciRoot and classRoot" `
        -Condition (($bannerTxt -match '\$pciRoot\s*=\s*\$null') -and
                    ($bannerTxt -match '\$classRoot\s*=\s*\$null') -and
                    ($bannerTxt -match 'if\s*\(\$null\s*-ne\s*\$pciRoot\)\s*\{\s*\$pciRoot\.Dispose\(\)\s*\}') -and
                    ($bannerTxt -match 'if\s*\(\$null\s*-ne\s*\$classRoot\)\s*\{\s*\$classRoot\.Dispose\(\)\s*\}'))

    foreach ($modalFnName in @("Show-ActionModal", "Show-UltixGridModal")) {
        $fnM = Get-CoreAstFunction -RootAst $uiAst -Name $modalFnName
        $mTxt = if ($null -ne $fnM) { $fnM.Extent.Text } else { "" }
        Assert-UltixTest -Name "Core_UI $modalFnName uses modal factory, shared sorter and cached fonts" `
            -Condition (($mTxt -match '\bNew-UltixModalDialog\b') -and
                        ($mTxt -match '\bShow-UltixModalDialog\b') -and
                        ($mTxt -match '\bRegister-UltixListViewSorter\b') -and
                        ($mTxt -notmatch 'Add_ColumnClick') -and
                        ($mTxt -notmatch 'New-Object\s+System\.Drawing\.Font'))
    }

    $fnAction = Get-CoreAstFunction -RootAst $uiAst -Name "Show-ActionModal"
    $fnAudit  = Get-CoreAstFunction -RootAst $uiAst -Name "Invoke-UltixAuditFlow"
    Assert-UltixTest -Name "Core_UI Show-ActionModal and Invoke-UltixAuditFlow share Test-UltixItemOptIn" `
        -Condition (($null -ne $fnAction) -and ($fnAction.Extent.Text -match '\bTest-UltixItemOptIn\b') -and
                    ($null -ne $fnAudit) -and ($fnAudit.Extent.Text -match '\bTest-UltixItemOptIn\b'))

    $fnBtn = Get-CoreAstFunction -RootAst $uiAst -Name "New-UltixButton"
    $descIfNode = if ($null -ne $fnBtn) {
        $fnBtn.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.IfStatementAst] -and
            $n.Clauses[0].Item1.Extent.Text -match 'IsNullOrWhiteSpace\(\$Description\)'
        }, $true) | Select-Object -First 1
    } else { $null }
    $totalLeaveCnt = if ($null -ne $fnBtn) { ([regex]::Matches($fnBtn.Extent.Text, 'Add_MouseLeave')).Count } else { 0 }
    Assert-UltixTest -Name "Core_UI New-UltixButton guards Add_MouseLeave inside -Description check" `
        -Condition (($null -ne $descIfNode) -and
                    ($descIfNode.Clauses[0].Item2.Extent.Text -match 'Add_MouseLeave\(\{\s*Restore-Log\s*\}\)') -and
                    ($totalLeaveCnt -eq 1))

    # ------------------------------------------
    # 2. LOAD CORE MODULES & VERIFY C# RUNTIME CONTRACTS
    # ------------------------------------------
    # Production WinUltix modules run under default PS 5.1 variable semantics (StrictMode Off)
    Set-StrictMode -Off

    $mainRaw           = [System.IO.File]::ReadAllText((Join-Path $root "src\WinUltix.ps1"), [System.Text.UTF8Encoding]::new($false))
    $verMatch          = [regex]::Match($mainRaw, '\$Global:AppVersion\s*=\s*["'']([^"'']+)["'']')
    $Global:AppVersion = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { "v0.0" }
    $script:ScriptDir  = Join-Path $root "src"

    $loadOk  = $false
    $loadErr = ""
    try {
        . $runtimePath
        . $enginePath
        . $uiPath
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Dot-sourced Core_Runtime.ps1, Core_Engine.ps1 and Core_UI.ps1 cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Core tests after load failure.")
    }

    $expectedTypes = @(
        "WinUltix.NativeMethods",
        "WinUltix.ShellInterop",
        "WinUltix.PrivilegeEnabler",
        "WinUltix.AppActivator",
        "WinUltix.ListViewColumnSorter",
        "WinUltix.SmbiosRamInfo",
        "WinUltix.CpuTopology",
        "WinUltix.NtDll",
        "WinUltix.DpcDriverProfiler",
        "WinUltix.PnpTree",
        "WinUltix.UsbProberV2",
        "WinUltix.DarkTabControl",
        "WinUltix.DarkProgressBar",
        "WinUltix.ExpertConsole"
    )
    $missingTypes = @($expectedTypes | Where-Object { -not ([System.Management.Automation.PSTypeName]$_).Type })
    Assert-UltixTest -Name "All 14 [WinUltix.*] C# runtime types compiled and loaded" `
        -Condition ($missingTypes.Count -eq 0) `
        -Detail $(if ($missingTypes.Count -eq 0) { "14/14 loaded" } else { "Missing: $($missingTypes -join ', ')" })

    $bfStatic = [System.Reflection.BindingFlags]'Static,NonPublic,Public'
    $bfNested = [System.Reflection.BindingFlags]'NonPublic,Public'
    $pnpShared = ($null -ne [WinUltix.PnpTree].GetMethod("CM_Locate_DevNodeW", $bfStatic)) -and
                 ($null -ne [WinUltix.PnpTree].GetMethod("CM_Get_DevNode_PropertyW", $bfStatic)) -and
                 ($null -ne [WinUltix.PnpTree].GetNestedType("DEVPROPKEY", $bfNested))
    $usbNoDup  = ($null -eq [WinUltix.UsbProberV2].GetMethod("CM_Locate_DevNodeW", $bfStatic)) -and
                 ($null -eq [WinUltix.UsbProberV2].GetMethod("CM_Get_DevNode_PropertyW", $bfStatic)) -and
                 ($null -eq [WinUltix.UsbProberV2].GetNestedType("DEVPROPKEY", $bfNested))
    Assert-UltixTest -Name "PnpTree owns shared DEVPROPKEY & CM_* P/Invokes (zero duplicates in UsbProberV2)" `
        -Condition ($pnpShared -and $usbNoDup)

    $busDescInvalid = [WinUltix.UsbProberV2]::GetBusReportedDesc("INVALID_ULTIX_TEST_DEVICE_ID")
    $cfgStatInvalid = [WinUltix.PnpTree]::GetDeviceConfigStatus("INVALID_ULTIX_TEST_DEVICE_ID")
    Assert-UltixTest -Name "UsbProberV2.GetBusReportedDesc & PnpTree.GetDeviceConfigStatus handle invalid IDs cleanly" `
        -Condition (($busDescInvalid -eq "") -and ($cfgStatInvalid -eq -1) -and (-not [WinUltix.PnpTree]::IsDeviceDisabled("")))

    $hasScmHelper = ($null -ne [WinUltix.PrivilegeEnabler].GetMethod("TryOpenServiceWithEscalation", $bfStatic))
    $privGuardsOk = (-not [WinUltix.PrivilegeEnabler]::SetServiceConfigLive("", 3, $false)) -and
                    (-not [WinUltix.PrivilegeEnabler]::SetServiceConfigLive("   ", 3, $false)) -and
                    (-not [WinUltix.PrivilegeEnabler]::SetServiceConfigLive("DummySvc", -1, $false)) -and
                    (-not [WinUltix.PrivilegeEnabler]::StopServiceLive("")) -and
                    ([WinUltix.PrivilegeEnabler]::DeleteServiceLive("") -eq 87)
    Assert-UltixTest -Name "PrivilegeEnabler exposes TryOpenServiceWithEscalation and enforces empty-name/no-op guards (87)" `
        -Condition ($hasScmHelper -and $privGuardsOk)

    $ico1 = $null; $ico2 = $null
    $iconSwapOk = $false
    $iconDetail = ""
    try {
        $ico1 = [System.Drawing.Icon][System.Drawing.SystemIcons]::Application.Clone()
        $ico2 = [System.Drawing.Icon][System.Drawing.SystemIcons]::Information.Clone()
        [WinUltix.ExpertConsole]::SetIcon($ico1)
        [WinUltix.ExpertConsole]::SetIcon($ico2)
        [WinUltix.ExpertConsole]::SetIcon($null)
        $iconSwapOk = ($ico1.Width -gt 0 -and $ico2.Width -gt 0)
        $iconDetail = "Sequential swaps + null kept caller icons undisposed"
    } catch {
        $iconDetail = $_.Exception.Message
    } finally {
        if ($null -ne $ico1) { $ico1.Dispose() }
        if ($null -ne $ico2) { $ico2.Dispose() }
    }
    Assert-UltixTest -Name "ExpertConsole.SetIcon clones icons safely across sequential swaps and null" `
        -Condition $iconSwapOk `
        -Detail $iconDetail

    # ------------------------------------------
    # 3. CORE_ENGINE UNIT TESTS (REGISTRY, MASKS, TASK RESULT, PROCESS)
    # ------------------------------------------
    $hiveCases = @(
        @{ In = 'HKLM:\SOFTWARE\Microsoft';                     ExpPrefix = 'HKLM:\';                        ExpSub = 'SOFTWARE\Microsoft' },
        @{ In = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\'; ExpPrefix = 'HKLM:\';                    ExpSub = 'SOFTWARE\Microsoft' },
        @{ In = 'HKCU:\Software\WinUltix';                      ExpPrefix = 'HKCU:\';                        ExpSub = 'Software\WinUltix' },
        @{ In = 'Registry::HKEY_CLASSES_ROOT\.txt';             ExpPrefix = 'Registry::HKEY_CLASSES_ROOT\';  ExpSub = '.txt' },
        @{ In = 'HKU:\.DEFAULT\Control Panel';                  ExpPrefix = 'Registry::HKEY_USERS\';         ExpSub = '.DEFAULT\Control Panel' },
        @{ In = 'HKCC:\System\CurrentControlSet';               ExpPrefix = 'Registry::HKEY_CURRENT_CONFIG\'; ExpSub = 'System\CurrentControlSet' }
    )
    $hiveFails = [System.Collections.Generic.List[string]]::new()
    foreach ($hc in $hiveCases) {
        $r = Resolve-UltixRegHivePath -Path $hc.In
        if ($r.Prefix -ne $hc.ExpPrefix -or $r.SubKeyPath -ne $hc.ExpSub -or $null -eq $r.BaseHive) {
            [void]$hiveFails.Add("$($hc.In) -> $($r.Prefix)$($r.SubKeyPath)")
        }
    }
    Assert-UltixTest -Name "Resolve-UltixRegHivePath parses all 5 hives, Registry:: prefix and trailing slashes" `
        -Condition ($hiveFails.Count -eq 0) `
        -Detail $(if ($hiveFails.Count -eq 0) { "6/6 cases" } else { $hiveFails -join "; " })

    Assert-UltixThrows -Name "Resolve-UltixRegHivePath throws ArgumentException on unsupported hive" `
        -ExpectedExceptionType ([System.ArgumentException]) `
        -ScriptBlock { Resolve-UltixRegHivePath -Path 'INVALID:\Foo\Bar' }

    $deepMissing = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\__WinUltix_Test_Missing_A__\__Child_B__'
    $ancestor    = Resolve-UltixRegAncestorPath -Path $deepMissing
    Assert-UltixTest -Name "Resolve-UltixRegAncestorPath walks back to deepest existing ancestor" `
        -Condition ($ancestor -eq 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion') `
        -Detail $ancestor

    $cvMap      = Get-UltixRegValueMap -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $cvKeys     = @($cvMap.Keys)
    $sortedKeys = @($cvKeys | Sort-Object)
    $isSorted   = (($cvKeys -join "|") -eq ($sortedKeys -join "|"))
    $missingMap = Get-UltixRegValueMap -Path $deepMissing
    Assert-UltixTest -Name "Get-UltixRegValueMap returns sorted OrderedDictionary (and empty map on missing key)" `
        -Condition (($cvMap -is [System.Collections.Specialized.OrderedDictionary]) -and
                    $cvMap.Contains('CurrentBuild') -and
                    ($cvKeys -contains 'productname') -and
                    $isSorted -and
                    ($missingMap -is [System.Collections.Specialized.OrderedDictionary]) -and
                    ($missingMap.Count -eq 0)) `
        -Detail "CurrentVersionValues=$($cvMap.Count), Sorted=$isSorted"

    Assert-UltixThrows -Name "Get-UltixRegValueMap throws ArgumentException on invalid hive" `
        -ExpectedExceptionType ([System.ArgumentException]) `
        -ScriptBlock { Get-UltixRegValueMap -Path 'INVALID:\Software\Test' }

    $newKeyCmd   = Get-Command -Name 'New-UltixRegKey' -CommandType Function
    $openKeyCmd  = Get-Command -Name 'Open-UltixWritableRegKey' -CommandType Function
    $setRegCmd   = Get-Command -Name 'Set-UltixRegValue' -CommandType Function
    $remRegCmd   = Get-Command -Name 'Remove-UltixRegItem' -CommandType Function
    $newKeyNoOp  = $false
    try {
        New-UltixRegKey -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Module ''
        $newKeyNoOp = $true
    } catch {
        $newKeyNoOp = $false
    }
    $openMissing = Open-UltixWritableRegKey -Path $deepMissing
    Assert-UltixTest -Name "Registry mutator helpers expose -EscalateAcl and behave read-only on no-op/missing key probes" `
        -Condition ($newKeyCmd.Parameters.ContainsKey('EscalateAcl') -and
                    $openKeyCmd.Parameters.ContainsKey('EscalateAcl') -and
                    $setRegCmd.Parameters['EscalateAcl'].SwitchParameter -and
                    $remRegCmd.Parameters['EscalateAcl'].SwitchParameter -and
                    $newKeyNoOp -and ($null -eq $openMissing))

    $rNull  = Get-UltixTaskResult -Output $null -MarkerProperty "UltixDone"
    $rEmpty = Get-UltixTaskResult -Output @() -MarkerProperty "UltixDone"
    $rNoise = Get-UltixTaskResult -Output @("str", 42, $null, @{ UltixDone = $true }, [PSCustomObject]@{ Other = 1 }) -MarkerProperty "UltixDone"
    $rWs    = Get-UltixTaskResult -Output @([PSCustomObject]@{ UltixDone = $true }) -MarkerProperty "   "

    $dc = [System.Management.Automation.PSDataCollection[PSObject]]::new()
    $rLast = $null
    $rMiss = $null
    try {
        $dc.Add("noise-head")
        $dc.Add($null)
        $dc.Add(123)
        $dc.Add([PSCustomObject]@{ UltixDone = $true; Seq = 1 })
        $dc.Add([PSCustomObject]@{ Unrelated = "x" })
        $dc.Add([PSCustomObject]@{ UltixDone = $false; Seq = 2 })
        $dc.Add("noise-tail")
        $rLast = Get-UltixTaskResult -Output $dc -MarkerProperty "UltixDone"
        $rMiss = Get-UltixTaskResult -Output $dc -MarkerProperty "NoSuchMarker"
    } finally {
        $dc.Dispose()
    }
    Assert-UltixTest -Name "Get-UltixTaskResult handles null/empty/noise and picks last match in PSDataCollection (incl. false value)" `
        -Condition (($null -eq $rNull) -and ($null -eq $rEmpty) -and ($null -eq $rNoise) -and ($null -eq $rWs) -and
                    ($null -eq $rMiss) -and ($null -ne $rLast) -and ($rLast.Seq -eq 2)) `
        -Detail "PickedSeq=$(if($rLast){$rLast.Seq}else{'null'})"

    $rMissDir  = Remove-UltixDirectoryTree -Path (Join-Path $env:SystemRoot '__WinUltix_Test_Missing_Dir_9F2A__')
    $rBlankDir = Remove-UltixDirectoryTree -Path '   '
    $aclBlank  = Grant-UltixDirectoryAdminAccess -TargetPath '   ' -PassThru
    Assert-UltixTest -Name "Remove-UltixDirectoryTree & Grant-UltixDirectoryAdminAccess enforce read-only missing/blank guards" `
        -Condition (($rMissDir.Deleted -eq 0) -and ($rMissDir.Skipped -eq 0) -and ($rMissDir.BytesFreed -eq 0) -and ($rMissDir.FirstError -eq '') -and
                    ($rBlankDir.Deleted -eq 0) -and ($rBlankDir.Skipped -eq 0) -and ($aclBlank -eq $false))

    [uint64]$uBit63    = [uint64]::Parse('9223372036854775808')  # 0x8000000000000000
    [uint64]$uBit31    = [uint64]::Parse('2147483648')           # 0x0000000080000000
    [uint64]$uBit63Low = [uint64]::Parse('9223372036854776063')  # 0x80000000000000FF

    $mNull   = ConvertTo-UltixCoreMaskUInt64 -Mask $null
    $mMinI64 = ConvertTo-UltixCoreMaskUInt64 -Mask ([int64]::MinValue)
    $mNeg1   = ConvertTo-UltixCoreMaskUInt64 -Mask ([int64]-1)
    $mMinI32 = ConvertTo-UltixCoreMaskUInt64 -Mask ([int32]::MinValue)
    $mU64    = ConvertTo-UltixCoreMaskUInt64 -Mask $uBit63Low
    $ptrOk   = $true
    if ([System.IntPtr]::Size -eq 8) {
        $mPtr  = ConvertTo-UltixCoreMaskUInt64 -Mask ([System.IntPtr]::new([int64]::MinValue))
        $ptrOk = ($mPtr -is [uint64]) -and ($mPtr -eq $uBit63)
    }
    Assert-UltixTest -Name "ConvertTo-UltixCoreMaskUInt64 preserves bit-63 across Int64, Int32, UInt64, IntPtr and null" `
        -Condition (($mNull -is [uint64] -and $mNull -eq 0) -and
                    ($mMinI64 -is [uint64] -and $mMinI64 -eq $uBit63) -and
                    ($mNeg1 -is [uint64] -and $mNeg1 -eq [uint64]::MaxValue) -and
                    ($mMinI32 -is [uint64] -and $mMinI32 -eq $uBit31) -and
                    ($mU64 -is [uint64] -and $mU64 -eq $uBit63Low) -and
                    $ptrOk)

    [byte[]]$b1     = @(0x0F)
    [byte[]]$b8b63  = @(0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80)
    [byte[]]$b10    = @(0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x80, 0xAA, 0xBB)
    [object[]]$oArr = @([byte]0x01, [byte]0x02)
    $expB10         = [uint64]::Parse('9223372036854775813') # 0x8000000000000005

    Assert-UltixTest -Name "Get-UltixAffinityOverrideMask decodes byte[] (0B/1B/8B/>8B), object[], hex, decimal and Int64" `
        -Condition (((Get-UltixAffinityOverrideMask -RawValue $null) -eq 0) -and
                    ((Get-UltixAffinityOverrideMask -RawValue ([byte[]]@())) -eq 0) -and
                    ((Get-UltixAffinityOverrideMask -RawValue $b1) -eq [uint64]0x0F) -and
                    ((Get-UltixAffinityOverrideMask -RawValue $b8b63) -eq $uBit63Low) -and
                    ((Get-UltixAffinityOverrideMask -RawValue $b10) -eq $expB10) -and
                    ((Get-UltixAffinityOverrideMask -RawValue $oArr) -eq [uint64]0x0201) -and
                    ((Get-UltixAffinityOverrideMask -RawValue '0x80000000000000FF') -eq $uBit63Low) -and
                    ((Get-UltixAffinityOverrideMask -RawValue '9223372036854775808') -eq $uBit63) -and
                    ((Get-UltixAffinityOverrideMask -RawValue '-1') -eq [uint64]::MaxValue) -and
                    ((Get-UltixAffinityOverrideMask -RawValue ([int64]::MinValue)) -eq $uBit63))

    $devXhci = Format-UltixDeviceName -RawName '@usbxhci.inf,%pci\cc_0c0330.devicedesc%;%1 USB %2 eXtensible Host Controller - %3 (Microsoft);(AMD,3.10,1.10)'
    $devNvme = Format-UltixDeviceName -RawName '@stornvme.inf,%pci\cc_010802.devicedesc%;Standard NVM Express Controller'
    Assert-UltixTest -Name "Format-UltixDeviceName normalizes inbox INF tokens and parameterized placeholders" `
        -Condition (($devXhci -eq 'AMD USB 3.10 eXtensible Host Controller - 1.10 (Microsoft)') -and
                    ($devNvme -eq 'Standard NVM Express Controller') -and
                    ((Format-UltixDeviceName -RawName '  ') -eq ''))

    $cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $ecZero = Invoke-UltixExe -FilePath $cmdExe -Arguments @('/c', 'exit', '/b', '0') -Module 'TEST'
    $ecCode = Invoke-UltixExe -FilePath $cmdExe -Arguments @('/c', 'exit', '/b', '7') -Module 'TEST'
    Assert-UltixTest -Name "Invoke-UltixExe default mode returns [int] ExitCode (backward-compatible)" `
        -Condition (($ecZero -is [int]) -and ($ecZero -eq 0) -and ($ecCode -is [int]) -and ($ecCode -eq 7))

    $cap = Invoke-UltixExe -FilePath $cmdExe -Arguments @('/c', 'echo WUX_STDOUT_OK&echo WUX_STDERR_OK 1>&2&exit /b 5') -Module 'TEST' -CaptureOutput
    Assert-UltixTest -Name "Invoke-UltixExe -CaptureOutput returns PSCustomObject with ExitCode, StdOut and StdErr" `
        -Condition (($cap -is [PSCustomObject]) -and ($cap.ExitCode -is [int]) -and ($cap.ExitCode -eq 5) -and
                    ($cap.StdOut -match 'WUX_STDOUT_OK') -and ($cap.StdErr -match 'WUX_STDERR_OK'))

    # ------------------------------------------
    # 4. INVOKE-ASYNCTASK: RE-ENTRANCY & LIVE BACKGROUND RUNSPACE
    # ------------------------------------------
    $savedAsyncFns = @{}
    foreach ($fnName in @("Write-GUI", "Update-Progress", "Set-UltixRebootRequired")) {
        $localCmd  = Get-Item -Path "Function:\$fnName" -ErrorAction SilentlyContinue
        $globalCmd = Get-Item -Path "Function:\global:$fnName" -ErrorAction SilentlyContinue
        $savedAsyncFns[$fnName] = @{
            Local  = if ($null -ne $localCmd)  { $localCmd.ScriptBlock }  else { $null }
            Global = if ($null -ne $globalCmd) { $globalCmd.ScriptBlock } else { $null }
        }
    }

    $script:TestAsyncLogs    = [System.Collections.Generic.List[string]]::new()
    $script:TestAsyncReboots = [System.Collections.Generic.List[string]]::new()
    $script:TestAsyncProg    = -1

    try {
        $mockWg = { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) [void]$script:TestAsyncLogs.Add($Message) }
        $mockUp = { param([int]$Percent) $script:TestAsyncProg = $Percent }
        $mockRb = { param([string]$Reason = "Pending Changes") [void]$script:TestAsyncReboots.Add($Reason) }

        Set-Item -Path "Function:\Write-GUI" -Value $mockWg -Force
        Set-Item -Path "Function:\global:Write-GUI" -Value $mockWg -Force
        Set-Item -Path "Function:\Update-Progress" -Value $mockUp -Force
        Set-Item -Path "Function:\global:Update-Progress" -Value $mockUp -Force
        Set-Item -Path "Function:\Set-UltixRebootRequired" -Value $mockRb -Force
        Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value $mockRb -Force

        $disposedField = [System.Management.Automation.PSDataCollection[PSObject]].GetField("isDisposed", [System.Reflection.BindingFlags]'Instance,NonPublic')

        # 4a. Re-entrancy normal execution + PSDataCollection disposal + Progress/LockProgress preservation
        $UltixSync = [hashtable]::Synchronized(@{
            Logs             = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            RebootReasons    = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            NestedErrors     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            Progress         = 42
            LockProgress     = $false
            TrackFailureLogs = $false
            TrackedFailures  = 0
        })

        $script:ReEntType = ""
        $script:ReEntVals = @()
        $script:ReEntRef  = $null
        Invoke-AsyncTask -ScriptBlock { "ALPHA"; "BETA" } -OnComplete {
            param($out)
            $script:ReEntRef  = $out
            $script:ReEntType = $out.GetType().FullName
            $script:ReEntVals = @($out)
        }
        $reEntDisposed = ($null -ne $disposedField -and $null -ne $script:ReEntRef -and [bool]$disposedField.GetValue($script:ReEntRef))
        Assert-UltixTest -Name "Invoke-AsyncTask re-entrancy passes PSDataCollection[PSObject], disposes it & preserves outer Progress" `
            -Condition (($script:ReEntType -like '*PSDataCollection*PSObject*') -and ($script:ReEntVals.Count -eq 2) -and
                        $reEntDisposed -and ($UltixSync.Progress -eq 42) -and (-not $UltixSync.LockProgress))

        # 4b. Re-entrancy error routing to OnError + NestedErrors queue
        $script:ReEntErrMsg = ""
        Invoke-AsyncTask -ScriptBlock { throw "TEST_NESTED_BOOM" } -OnComplete { } -OnError {
            param($err)
            $script:ReEntErrMsg = $err
        }
        $qErr    = $null
        $gotQErr = $UltixSync.NestedErrors.TryDequeue([ref]$qErr)
        $loggedNested = (@($script:TestAsyncLogs | Where-Object { $_ -match '\[ERROR\]\s+Nested task failed:\s+TEST_NESTED_BOOM' }).Count -ge 1)
        Assert-UltixTest -Name "Invoke-AsyncTask re-entrancy routes exceptions to OnError, NestedErrors & Write-GUI" `
            -Condition ($gotQErr -and ($qErr -eq "TEST_NESTED_BOOM") -and ($script:ReEntErrMsg -eq "TEST_NESTED_BOOM") -and $loggedNested)

        # 4c. Live background Runspace happy path (blank Write-GUI lines, RebootReasons, Dispose, ControlsToDisable)
        Remove-Variable -Name UltixSync -ErrorAction SilentlyContinue
        $script:TestAsyncLogs.Clear()
        $script:TestAsyncReboots.Clear()
        $script:TestAsyncProg = -1

        $dummyBtn = New-Object System.Windows.Forms.Button
        $dummyBtn.Enabled = $true
        $disposables.Add($dummyBtn)

        $script:BgDone   = $false
        $script:BgOutVal = ""
        $script:BgOutRef = $null
        $script:BgErr    = ""

        Invoke-AsyncTask -ScriptBlock {
            Write-GUI "BG_START"
            Write-GUI ""
            Write-GUI "BG_END"
            Update-Progress 75
            Set-UltixRebootRequired -Reason "CoreTestReason"
            "BG_RESULT_OK"
        } -ControlsToDisable @($dummyBtn) -PollIntervalMs 40 -OnComplete {
            param($out)
            $script:BgOutRef = $out
            $script:BgOutVal = (@($out) -join "|")
            $script:BgDone   = $true
        } -OnError {
            param($err)
            $script:BgErr  = $err
            $script:BgDone = $true
        }

        $disabledDuringRun = (-not $dummyBtn.Enabled)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $script:BgDone -and $sw.ElapsedMilliseconds -lt 8000) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 20
        }
        $sw.Stop()

        $bgDisposed = ($null -ne $disposedField -and $null -ne $script:BgOutRef -and [bool]$disposedField.GetValue($script:BgOutRef))
        $hasBlankSep = $false
        foreach ($ln in $script:TestAsyncLogs) {
            if ($ln -eq "") { $hasBlankSep = $true; break }
        }

        Assert-UltixTest -Name "Invoke-AsyncTask live Runspace completes, delivers output & disposes PSDataCollection" `
            -Condition ($script:BgDone -and [string]::IsNullOrEmpty($script:BgErr) -and ($script:BgOutVal -eq "BG_RESULT_OK") -and $bgDisposed) `
            -Detail "Elapsed=$($sw.ElapsedMilliseconds)ms, Disposed=$bgDisposed"

        Assert-UltixTest -Name "Invoke-AsyncTask live Runspace preserves blank Write-GUI lines, drains RebootReasons & restores Controls" `
            -Condition ($hasBlankSep -and ($script:TestAsyncLogs -contains "BG_START") -and ($script:TestAsyncLogs -contains "BG_END") -and
                        ($script:TestAsyncReboots -contains "CoreTestReason") -and ($script:TestAsyncProg -eq 75) -and
                        $disabledDuringRun -and $dummyBtn.Enabled)

        # 4d. Live background Runspace error path (non-terminating Write-Error + terminating throw -> OnError)
        $script:TestAsyncLogs.Clear()
        $script:TestAsyncProg = 50
        $script:BgErrDone = $false
        $script:BgErrMsg  = ""

        Invoke-AsyncTask -ScriptBlock {
            Write-Error "TEST_NONTERM_STREAM"
            throw "BG_FATAL_BOOM"
        } -ControlsToDisable @($dummyBtn) -PollIntervalMs 40 -OnComplete {
            $script:BgErrDone = $true
        } -OnError {
            param($err)
            $script:BgErrMsg  = $err
            $script:BgErrDone = $true
        }

        $swErr = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $script:BgErrDone -and $swErr.ElapsedMilliseconds -lt 8000) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 20
        }
        $swErr.Stop()

        $hasNonTermLog = (@($script:TestAsyncLogs | Where-Object { $_ -match '\[ERROR\]\s+Non-terminating error:.*TEST_NONTERM_STREAM' }).Count -ge 1)
        Assert-UltixTest -Name "Invoke-AsyncTask live Runspace forwards Write-Error stream, triggers OnError & restores Controls" `
            -Condition ($script:BgErrDone -and ($script:BgErrMsg -eq "BG_FATAL_BOOM") -and $hasNonTermLog -and
                        ($script:TestAsyncProg -eq 0) -and $dummyBtn.Enabled)
    } finally {
        Remove-Variable -Name UltixSync -ErrorAction SilentlyContinue
        foreach ($fnName in $savedAsyncFns.Keys) {
            if ($null -ne $savedAsyncFns[$fnName].Local) {
                Set-Item -Path "Function:\$fnName" -Value $savedAsyncFns[$fnName].Local -Force
            } else {
                Remove-Item -Path "Function:\$fnName" -ErrorAction SilentlyContinue
            }
            if ($null -ne $savedAsyncFns[$fnName].Global) {
                Set-Item -Path "Function:\global:$fnName" -Value $savedAsyncFns[$fnName].Global -Force
            } else {
                Remove-Item -Path "Function:\global:$fnName" -ErrorAction SilentlyContinue
            }
        }
    }

    # ------------------------------------------
    # 5. REGISTRY AUDIT & APPLY ENGINE (CORE_ENGINE.PS1)
    # ------------------------------------------
    $cmdApplyReg = Get-Command -Name Invoke-ApplyRegistry -CommandType Function -ErrorAction SilentlyContinue
    Assert-UltixTest -Name "Invoke-ApplyRegistry exposes [string]`$Module parameter" `
        -Condition (($null -ne $cmdApplyReg) -and $cmdApplyReg.Parameters.ContainsKey("Module") -and
                    ($cmdApplyReg.Parameters["Module"].ParameterType -eq [string]))

    $actualBuild = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -Name "CurrentBuild" -ErrorAction SilentlyContinue).CurrentBuild
    $syntheticRules = @(
        @{ UIDisplayName = "Syn_DeleteKeyAbsent";   Path = "HKCU:\Software\WinUltix_Test_AbsentKey_1"; Name = ""; Expected = "DELETE_KEY"; Type = "String" }
        @{ UIDisplayName = "Syn_DeleteValAbsent";   Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"; Name = "WinUltix_NoSuchValue_1"; Expected = "DELETE_VALUE"; Type = "DWord" }
        @{ UIDisplayName = "Syn_IgnoreIfAbsent";    Path = "HKCU:\Software\WinUltix_Test_AbsentKey_2"; Name = "AnyVal"; IgnoreIfAbsent = $true; Expected = 0; Type = "DWord" }
        @{ UIDisplayName = "Syn_FallbackReadPath";  Path = "HKCU:\Software\WinUltix_Test_AbsentKey_3"; FallbackReadPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"; Name = "ProductName"; MatchRegex = "Windows"; Expected = "Windows"; Type = "String" }
        @{ UIDisplayName = "Syn_ValidValuesOptIn";  Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"; Name = "CurrentBuild"; ValidValues = @($actualBuild); Expected = $actualBuild; Type = "String"; OptIn = $true }
        @{
            UIDisplayName  = "Syn_CompanionMismatch"
            Path           = "HKCU:\Software\WinUltix_Test_AbsentKey_4"
            Name           = ""
            Expected       = "DELETE_KEY"
            Type           = "String"
            CompanionRules = @(
                @{ Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"; Name = "ProductName"; Expected = "__IMPOSSIBLE_VALUE__"; Type = "String" }
            )
        }
    )
    $synOut = @(Invoke-RegistryAudit -Rules $syntheticRules)
    $synMap = @{}
    foreach ($r in $synOut) { $synMap[$r.UIDisplayName] = $r }
    Assert-UltixTest -Name "Invoke-RegistryAudit handles DELETE_KEY/VALUE, IgnoreIfAbsent, FallbackReadPath, ValidValues, OptIn & CompanionRules" `
        -Condition (($synMap["Syn_DeleteKeyAbsent"].IsDetected -eq $false) -and
                    ($synMap["Syn_DeleteValAbsent"].IsDetected -eq $false) -and
                    ($synMap["Syn_IgnoreIfAbsent"].IsDetected -eq $false) -and
                    ($synMap["Syn_FallbackReadPath"].IsDetected -eq $false) -and
                    ($synMap["Syn_ValidValuesOptIn"].IsDetected -eq $false) -and
                    ($synMap["Syn_ValidValuesOptIn"].OptIn -eq $true) -and
                    ($synMap["Syn_CompanionMismatch"].IsDetected -eq $true))

    # Isolated Runspace sandbox for Invoke-ApplyRegistry error/warning accounting & -Module propagation
    $regApplyIso = Invoke-UltixIsolatedRunspace -PreloadFunctions @("Invoke-ApplyRegistry", "Get-UltixTaskResult") -ScriptBlock {
        Set-StrictMode -Off
        $script:MockLogs       = [System.Collections.Generic.List[string]]::new()
        $script:MockFailMouse  = $false
        $script:MockRegModules = [System.Collections.Generic.List[string]]::new()
        $script:MockShModules  = [System.Collections.Generic.List[string]]::new()

        function global:Write-GUI { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) [void]$script:MockLogs.Add($Message) }
        function global:Update-Progress { param([int]$Percent = 0) }
        function global:Set-UltixRebootRequired { param([string]$Reason = "") }
        function global:Set-UltixRegValue { param($Path, $Name, $Value, $Type, $Module, [switch]$EscalateAcl) [void]$script:MockRegModules.Add([string]$Module) }
        function global:Remove-UltixRegItem { param($Path, $Name, [switch]$IgnoreMissing, $Module, [switch]$EscalateAcl) [void]$script:MockRegModules.Add([string]$Module) }
        function global:Update-ShellEnvironment { param($ModifiedItems, [switch]$ForceExplorerRestart, [string]$Module = "") [void]$script:MockShModules.Add([string]$Module) }
        function global:Invoke-UltixStep {
            param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
            if ($script:MockFailMouse -and $Command -match 'ApplyLiveMouseParams') {
                throw "Simulated SPI_SETMOUSE failure"
            }
            return "Mocked OK"
        }
        function global:Invoke-AsyncTask {
            param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [scriptblock]$OnError = $null, [object[]]$ControlsToDisable = @())
            $out = @(& $ScriptBlock @Arguments)
            if ($null -ne $OnComplete) { & $OnComplete $out }
        }

        # Case A: Missing Default on Revert -> hard [ERROR] + errorCount=1 + trailing blank
        $script:MockLogs.Clear()
        $script:MockFailMouse = $false
        $global:UltixSync = $null
        $missingDefItem = @([PSCustomObject]@{
            UIDisplayName = "Test: Missing Default"
            ActionData    = @{ Path = "HKCU:\Software\WinUltix_Test_NoWrite"; Name = "DummyVal"; Expected = 1; Default = $null; Type = "DWord" }
        })
        Invoke-ApplyRegistry -SelectedItems $missingDefItem -CategoryName "TestHard" -Operation "Revert"
        $caseA = (@($script:MockLogs | Where-Object { $_ -match '\[ERROR\]\s+Missing ''Default''' }).Count -eq 1) -and
                 (@($script:MockLogs | Where-Object { $_ -match 'finished with 1 error\(s\) \(Revert\)' }).Count -eq 1) -and
                 ($script:MockLogs.Count -gt 0 -and $script:MockLogs[$script:MockLogs.Count - 1] -eq "")

        # Case B: SPI_SETMOUSE failure -> soft [!] warning only (0 hard errors)
        $script:MockLogs.Clear()
        $script:MockFailMouse = $true
        $global:UltixSync = $null
        $mouseItem = @([PSCustomObject]@{
            UIDisplayName = "Test: Mouse Raw Input"
            ActionData    = @{ Path = "HKCU:\Control Panel\Mouse"; Name = "MouseSpeed"; Expected = "0"; Default = "1"; Type = "String" }
        })
        Invoke-ApplyRegistry -SelectedItems $mouseItem -CategoryName "TestMouse" -Operation "Apply"
        $caseB = (@($script:MockLogs | Where-Object { $_ -match '\[\!\]\s+Live SPI_SETMOUSE reload failed' }).Count -eq 1) -and
                 (@($script:MockLogs | Where-Object { $_ -match '\[ERROR\]' }).Count -eq 0) -and
                 (@($script:MockLogs | Where-Object { $_ -match 'completed with 1 warning\(s\) \(Apply\)' }).Count -eq 1)

        # Case C: Combined hard error + soft warning
        $script:MockLogs.Clear()
        $script:MockFailMouse = $true
        $global:UltixSync = $null
        $comboItem = @([PSCustomObject]@{
            UIDisplayName = "Test: Mouse Missing Default"
            ActionData    = @{ Path = "HKCU:\Control Panel\Mouse"; Name = "MouseSpeed"; Expected = "0"; Default = $null; Type = "String" }
        })
        Invoke-ApplyRegistry -SelectedItems $comboItem -CategoryName "TestCombo" -Operation "Revert"
        $caseC = (@($script:MockLogs | Where-Object { $_ -match 'finished with 1 error\(s\), 1 warning\(s\) \(Revert\)' }).Count -eq 1)

        # Case D: -Module propagation to Set-UltixRegValue & Update-ShellEnvironment + nested $UltixSync suppresses trailing blank
        $script:MockLogs.Clear()
        $script:MockRegModules.Clear()
        $script:MockShModules.Clear()
        $script:MockFailMouse = $false
        $global:UltixSync = @{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 }
        $modItem = @([PSCustomObject]@{
            UIDisplayName = "Test: Module Propagation"
            ActionData    = @{ Path = "HKCU:\Software\WinUltix_Test_NoWrite"; Name = "ModVal"; Expected = 1; Default = 0; Type = "DWord" }
        })
        Invoke-ApplyRegistry -SelectedItems $modItem -CategoryName "TestMod" -Operation "Apply" -Module "Z5_Utilities" -RefreshShell
        $caseD = ($script:MockRegModules -contains "Z5_Utilities") -and
                 ($script:MockShModules -contains "Z5_Utilities") -and
                 ($script:MockLogs.Count -gt 0 -and $script:MockLogs[$script:MockLogs.Count - 1] -ne "")

        return [PSCustomObject]@{ CaseA = $caseA; CaseB = $caseB; CaseC = $caseC; CaseD = $caseD }
    }

    $raObj = if ($regApplyIso.Output.Count -gt 0) { $regApplyIso.Output[-1] } else { $null }
    Assert-UltixTest -Name "Invoke-ApplyRegistry separates hard [ERROR] (missing Default) from soft [!] (SPI_SETMOUSE) & combined summary" `
        -Condition ((-not $regApplyIso.HadErrors) -and ($null -ne $raObj) -and $raObj.CaseA -and $raObj.CaseB -and $raObj.CaseC) `
        -Detail $(if ($regApplyIso.HadErrors) { $regApplyIso.Errors -join "; " } elseif ($null -ne $raObj) { "A=$($raObj.CaseA), B=$($raObj.CaseB), C=$($raObj.CaseC)" } else { "No result" })

    Assert-UltixTest -Name "Invoke-ApplyRegistry propagates -Module to reg/shell wrappers and gates trailing blank on `$UltixSync" `
        -Condition ((-not $regApplyIso.HadErrors) -and ($null -ne $raObj) -and $raObj.CaseD)

    # ------------------------------------------
    # 6. CORE_UI: DNS FORMATTER, TYPOGRAPHY, MODALS, SORTER, OPT-IN, DNS LABEL & AUDIT FLOW
    # ------------------------------------------
    $dnsFb1   = Format-UltixDnsDescription -Provider ""
    $dnsFb2   = Format-UltixDnsDescription -Provider "NonExistent_Provider"
    $dnsDhcp  = Format-UltixDnsDescription -Provider "Default (DHCP)"
    $dnsQuad9 = Format-UltixDnsDescription -Provider "Quad9 (9.9.9.9)"
    $dnsV4    = Format-UltixDnsDescription -Provider "OpenDNS Family (208.67.222.123)"
    Assert-UltixTest -Name "Format-UltixDnsDescription handles fallback, DHCP, dual-stack DoH and IPv4-only profiles" `
        -Condition (($dnsFb1 -match 'Select a hardened') -and ($dnsFb2 -match 'Select a hardened') -and
                    ($dnsDhcp -match '\[ISP / ROUTER\]') -and ($dnsDhcp -match 'Clears static IPv4/IPv6') -and
                    ($dnsQuad9 -match '9\.9\.9\.9') -and ($dnsQuad9 -match '2620:fe::fe') -and ($dnsQuad9 -match 'https://dns\.quad9\.net/dns-query') -and
                    ($dnsV4 -match 'Not offered \(IPv4-only'))

    $rolesToTest = @("ModalDesc", "ModalLabel", "ModalInput", "ModalMono", "ModalMonoBold", "GridText", "ToolbarButton", "ModalAction")
    $cacheIdOk   = $true
    foreach ($r in $rolesToTest) {
        $f1 = Get-UltixFont -Role $r
        $f2 = Get-UltixFont -Role $r
        if ($null -eq $f1 -or ($f1 -isnot [System.Drawing.Font]) -or (-not [object]::ReferenceEquals($f1, $f2))) {
            $cacheIdOk = $false
            break
        }
    }
    Assert-UltixTest -Name "Get-UltixFont returns cached reference-identical Font instances across 8 UI roles" `
        -Condition $cacheIdOk

    $origScale = $global:UltixTypography.ScaleOffset
    try {
        $global:UltixTypography.ScaleOffset = -1.0
        $fModalMin  = Get-UltixFont -Role "ModalInput"
        $fMonoMin   = Get-UltixFont -Role "ModalMono"
        $fFooterMin = Get-UltixFont -Role "FooterButton"
        $fTabMin    = Get-UltixFont -Role "TabHeader"

        $global:UltixTypography.ScaleOffset = 1.5
        $fModalMax  = Get-UltixFont -Role "ModalInput"
        $fMonoMax   = Get-UltixFont -Role "ModalMono"
        $fFooterMax = Get-UltixFont -Role "FooterButton"
        $fTabMax    = Get-UltixFont -Role "TabHeader"

        Assert-UltixTest -Name "Font scaling scales modal roles while keeping FooterButton (9.25pt) and TabHeader (9.0pt) frozen" `
            -Condition (($fModalMax.SizeInPoints -gt $fModalMin.SizeInPoints) -and
                        ($fMonoMax.SizeInPoints -gt $fMonoMin.SizeInPoints) -and
                        ([math]::Abs($fFooterMin.SizeInPoints - 9.25) -lt 0.01) -and
                        ([math]::Abs($fFooterMax.SizeInPoints - 9.25) -lt 0.01) -and
                        ([math]::Abs($fTabMin.SizeInPoints - 9.0) -lt 0.01) -and
                        ([math]::Abs($fTabMax.SizeInPoints - 9.0) -lt 0.01))
    } finally {
        $global:UltixTypography.ScaleOffset = $origScale
    }

    $mBottom = New-UltixModalDialog -Title "Core Bottom" -Width 640 -Height 480 -MinWidth 600 -MinHeight 400 -EngineeringNote "Note body" -EngineeringNotePosition "Bottom"
    $disposables.Add($mBottom)
    $mTop = New-UltixModalDialog -Title "Core Top" -Width 500 -Height 320 -BorderStyle "FixedDialog" -EngineeringNote "Top note" -EngineeringNotePosition "Top"
    $disposables.Add($mTop)

    $dbProp     = [System.Windows.Forms.Control].GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]'Instance,NonPublic')
    $onKeyDown  = [System.Windows.Forms.Control].GetMethod("OnKeyDown", [System.Reflection.BindingFlags]'Instance,NonPublic')
    $escArgs    = New-Object System.Windows.Forms.KeyEventArgs([System.Windows.Forms.Keys]::Escape)
    $onKeyDown.Invoke($mBottom, [System.Windows.Forms.KeyEventArgs[]]@($escArgs))

    Assert-UltixTest -Name "New-UltixModalDialog configures dark theme, DoubleBuffered, Top/Bottom Notes, FixedDialog, ShowOwnedDialog & Esc" `
        -Condition (($mBottom.BackColor.R -eq 26 -and $mBottom.BackColor.G -eq 27 -and $mBottom.BackColor.B -eq 30) -and
                    ([bool]$dbProp.GetValue($mBottom, $null)) -and
                    ($null -ne $mBottom.PSObject.Methods["ShowOwnedDialog"]) -and
                    ($null -ne $mBottom.UltixNotePanel) -and ($null -ne $mTop.UltixNotePanel) -and
                    ($mTop.UltixNotePanel.Location.Y -eq 10) -and ($mBottom.UltixNotePanel.Location.Y -gt 200) -and
                    ($mTop.FormBorderStyle -eq [System.Windows.Forms.FormBorderStyle]::FixedDialog) -and
                    (-not $mTop.MaximizeBox) -and (-not $mTop.MinimizeBox) -and
                    $escArgs.SuppressKeyPress -and ($mBottom.DialogResult -eq [System.Windows.Forms.DialogResult]::Cancel))

    $dummyHost = New-Object System.Windows.Forms.Form
    $disposables.Add($dummyHost)
    $btnFtr = New-UltixButton -Parent $dummyHost -X 10 -Y 10 -Width 138 -Height 28 -Role "FooterButton" -Anchor 'Bottom, Right' -Text "[ Expert: OFF ]"
    Assert-UltixTest -Name "New-UltixButton applies -Role FooterButton, -Anchor, UseMnemonic=false and parents control" `
        -Condition (($btnFtr.AccessibleName -eq "FooterButton") -and
                    ($btnFtr.Anchor -eq ([System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Right)) -and
                    (-not $btnFtr.UseMnemonic) -and
                    $dummyHost.Controls.Contains($btnFtr) -and
                    ($btnFtr.Font.SizeInPoints -le 9.26))

    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = [System.Windows.Forms.View]::Details
    [void]$lv.Columns.Add("Name", 120)
    [void]$lv.Columns.Add("Size", 100)
    $row1 = $lv.Items.Add("Bravo");   [void]$row1.SubItems.Add("100 KB")
    $row2 = $lv.Items.Add("Alpha");   [void]$row2.SubItems.Add("20 KB")
    $row3 = $lv.Items.Add("Charlie"); [void]$row3.SubItems.Add("5 KB")
    $dummyHost.Controls.Add($lv)
    [void]$lv.Handle

    $afterSortHits = @{ Count = 0 }
    $sorterObj     = Register-UltixListViewSorter -ListView $lv -AfterSort ({ $afterSortHits.Count++ }.GetNewClosure())
    $onColClick    = [System.Windows.Forms.ListView].GetMethod("OnColumnClick", [System.Reflection.BindingFlags]'Instance,NonPublic')

    $onColClick.Invoke($lv, [System.Windows.Forms.ColumnClickEventArgs[]]@(New-Object System.Windows.Forms.ColumnClickEventArgs(0)))
    $ascTextOk = ($lv.Items[0].Text -eq "Alpha" -and $lv.Items[2].Text -eq "Charlie" -and $sorterObj.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending)

    $onColClick.Invoke($lv, [System.Windows.Forms.ColumnClickEventArgs[]]@(New-Object System.Windows.Forms.ColumnClickEventArgs(0)))
    $descTextOk = ($lv.Items[0].Text -eq "Charlie" -and $lv.Items[2].Text -eq "Alpha" -and $sorterObj.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Descending)

    $onColClick.Invoke($lv, [System.Windows.Forms.ColumnClickEventArgs[]]@(New-Object System.Windows.Forms.ColumnClickEventArgs(1)))
    $numSortOk = ($lv.Items[0].SubItems[1].Text -eq "5 KB" -and $lv.Items[1].SubItems[1].Text -eq "20 KB" -and $lv.Items[2].SubItems[1].Text -eq "100 KB")

    Assert-UltixTest -Name "Register-UltixListViewSorter toggles Asc/Desc, performs numeric unit sort & invokes AfterSort" `
        -Condition ($ascTextOk -and $descTextOk -and $numSortOk -and ($afterSortHits.Count -eq 3))

    $optCases = @(
        ((Test-UltixItemOptIn -Item $null) -eq $false),
        ((Test-UltixItemOptIn -Item ([PSCustomObject]@{ OptIn = $true })) -eq $true),
        ((Test-UltixItemOptIn -Item ([PSCustomObject]@{ OptIn = $false; ActionData = @{ OptIn = $true } })) -eq $true),
        ((Test-UltixItemOptIn -Item ([PSCustomObject]@{ ActionData = [PSCustomObject]@{ OptIn = $true } })) -eq $true),
        ((Test-UltixItemOptIn -Item ([PSCustomObject]@{ OptIn = $false; ActionData = @{ Layer = "Lock" } })) -eq $false)
    )
    Assert-UltixTest -Name "Test-UltixItemOptIn evaluates all 5 edge cases accurately" `
        -Condition (-not ($optCases -contains $false))

    # Register-UltixDnsLabel & Update-DNSLabel (mocked NIC, registered/override/legacy/disposed)
    $origNicLocal  = (Get-Item -Path Function:\Get-UltixActiveNetworkAdapters -ErrorAction SilentlyContinue).ScriptBlock
    $origNicGlobal = (Get-Item -Path Function:\global:Get-UltixActiveNetworkAdapters -ErrorAction SilentlyContinue).ScriptBlock
    $origDnsLabel  = $global:UltixDnsLabel
    try {
        $mockNicSb = {
            return @([PSCustomObject]@{
                InterfaceAlias     = "Ethernet"
                InterfaceName      = "Mock NIC"
                StaticNameServer   = "1.1.1.1"
                StaticNameServerV6 = ""
                PrimaryV4          = "1.1.1.1"
                DnsV4              = @("1.1.1.1")
                DnsV6              = @()
                ProviderName       = "Cloudflare (1.1.1.1)"
                IsDohActive        = $true
            })
        }
        Set-Item -Path Function:\Get-UltixActiveNetworkAdapters -Value $mockNicSb -Force
        Set-Item -Path Function:\global:Get-UltixActiveNetworkAdapters -Value $mockNicSb -Force

        $lblReg      = New-Object System.Windows.Forms.Label; $disposables.Add($lblReg)
        $lblOverride = New-Object System.Windows.Forms.Label; $disposables.Add($lblOverride)
        $lblLegacy   = New-Object System.Windows.Forms.Label; $disposables.Add($lblLegacy)

        Register-UltixDnsLabel -Label $lblReg
        Update-DNSLabel
        $regOk = ($lblReg.Text -match 'Cloudflare \[DoH\]') -and ($lblReg.ForeColor -eq [System.Drawing.Color]::LightGreen)

        Update-DNSLabel -TargetLabel $lblOverride
        $ovrOk = ($lblOverride.Text -match 'Cloudflare \[DoH\]')

        $global:UltixDnsLabel = $null
        $global:lblCurrentDNS = $lblLegacy
        Update-DNSLabel
        $legOk = ($lblLegacy.Text -match 'Cloudflare \[DoH\]')
        Remove-Variable -Scope Global -Name "lblCurrentDNS" -ErrorAction SilentlyContinue

        $lblOverride.Dispose()
        $dispSafe = $true
        try { Update-DNSLabel -TargetLabel $lblOverride } catch { $dispSafe = $false }

        Assert-UltixTest -Name "Register-UltixDnsLabel & Update-DNSLabel support registered, override, legacy fallback & disposed guard" `
            -Condition ($regOk -and $ovrOk -and $legOk -and $dispSafe)
    } finally {
        $global:UltixDnsLabel = $origDnsLabel
        Remove-Variable -Scope Global -Name "lblCurrentDNS" -ErrorAction SilentlyContinue
        if ($null -ne $origNicLocal)  { Set-Item -Path Function:\Get-UltixActiveNetworkAdapters -Value $origNicLocal -Force }
        if ($null -ne $origNicGlobal) { Set-Item -Path Function:\global:Get-UltixActiveNetworkAdapters -Value $origNicGlobal -Force } else { Remove-Item -Path Function:\global:Get-UltixActiveNetworkAdapters -ErrorAction SilentlyContinue }
    }

    # Set-UltixFontScale read-only mock: registry persistence failure warning + bounds clamping
    $origScaleVal = $global:UltixTypography.ScaleOffset
    $origWgSc     = (Get-Item -Path Function:\Write-GUI -ErrorAction SilentlyContinue).ScriptBlock
    $origSdSc     = (Get-Item -Path Function:\Show-Description -ErrorAction SilentlyContinue).ScriptBlock
    $scaleLogs    = [System.Collections.Generic.List[string]]::new()
    $global:form  = $null
    try {
        function Write-GUI { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) [void]$scaleLogs.Add($Message) }
        function Show-Description { param([string]$Desc = "") }
        function Test-Path {
            param([string]$LiteralPath, [string]$Path)
            if ($LiteralPath -eq "HKCU:\Software\WinUltix" -or $Path -eq "HKCU:\Software\WinUltix") { return $true }
            return (Microsoft.PowerShell.Management\Test-Path @PSBoundParameters)
        }
        function New-Item { throw "Unexpected New-Item call in read-only Set-UltixFontScale test" }
        function Set-ItemProperty {
            param([string]$LiteralPath, [string]$Name, [object]$Value, [string]$Type, [switch]$Force)
            if ($LiteralPath -eq "HKCU:\Software\WinUltix" -and $Name -eq "FontScaleOffset") {
                throw [System.UnauthorizedAccessException]::new("Simulated read-only registry block")
            }
            throw "Unexpected Set-ItemProperty call in read-only test: $LiteralPath"
        }

        $global:UltixTypography.ScaleOffset = 0.0
        Set-UltixFontScale -Delta 0.5
        $midScale   = $global:UltixTypography.ScaleOffset
        $warnLogged = (@($scaleLogs | Where-Object { $_ -match '\[!\]\s+Failed to persist UI font scale' -and $_ -match 'Simulated read-only' }).Count -eq 1)

        Set-UltixFontScale -Delta 10.0
        $maxClamped = $global:UltixTypography.ScaleOffset

        Set-UltixFontScale -Delta -10.0
        $minClamped = $global:UltixTypography.ScaleOffset

        Assert-UltixTest -Name "Set-UltixFontScale logs warning on registry failure and clamps bounds (-1.0..+1.5 pt)" `
            -Condition ($warnLogged -and ($midScale -eq 0.5) -and ($maxClamped -eq 1.5) -and ($minClamped -eq -1.0))
    } finally {
        $global:UltixTypography.ScaleOffset = $origScaleVal
        Remove-Item -Path Function:\Test-Path -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\New-Item -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Set-ItemProperty -ErrorAction SilentlyContinue
        if ($null -ne $origWgSc) { Set-Item -Path Function:\Write-GUI -Value $origWgSc -Force }
        if ($null -ne $origSdSc) { Set-Item -Path Function:\Show-Description -Value $origSdSc -Force }
    }

    # Invoke-UltixAuditFlow isolated Runspace checks (AuditOnly OptIn tagging, missing executor [ERROR], empty executor + PostExecuteScript)
    $auditFlowIso = Invoke-UltixIsolatedRunspace -PreloadFunctions @("Test-UltixItemOptIn", "Invoke-UltixAuditFlow") -ScriptBlock {
        Set-StrictMode -Off
        $script:AuditLogs = [System.Collections.Generic.List[string]]::new()
        $script:PostHit   = @{ Ran = $false; Count = 0; Action = "" }

        function global:Test-SmokeDummyScanner { }
        function global:Write-GUI { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) [void]$script:AuditLogs.Add($Message) }
        function global:Update-Progress { param([int]$Percent = 0) }
        function global:Show-ActionModal {
            param([string]$Title, [string]$Description, [array]$AuditResults, [switch]$EnableRevert)
            return [PSCustomObject]@{ Action = "Apply"; Items = @($AuditResults) }
        }
        function global:Invoke-AsyncTask {
            param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [System.Windows.Forms.Control[]]$ControlsToDisable = @(), [scriptblock]$OnComplete = $null)
            $mockOut = @(
                [PSCustomObject]@{ UIDisplayName = "RegularTarget";  IsDetected = $true; OptIn = $false },
                [PSCustomObject]@{ UIDisplayName = "OptionalTarget"; IsDetected = $true; OptIn = $true  }
            )
            if ($null -ne $OnComplete) { & $OnComplete $mockOut }
        }

        # 1. AuditOnly mode distinguishes regular [!] vs OptIn [*]
        $script:AuditLogs.Clear()
        Invoke-UltixAuditFlow -ScannerFunction "Test-SmokeDummyScanner" -AuditLabel "AuditOnlyTest" -AuditOnly
        $auditOnlyOk = (@($script:AuditLogs | Where-Object { $_ -match '\[!\]\s+Detected:\s+RegularTarget' }).Count -eq 1) -and
                       (@($script:AuditLogs | Where-Object { $_ -match '\[\*\]\s+Optional \(Detected\):\s+OptionalTarget' }).Count -eq 1) -and
                       (@($script:AuditLogs | Where-Object { $_ -match '-> STATUS:\s+1 recommended,\s+1 optional item\(s\) flagged' }).Count -eq 1)

        # 2. Non-empty missing ExecutorFunction logs [ERROR]
        $script:AuditLogs.Clear()
        Invoke-UltixAuditFlow -ScannerFunction "Test-SmokeDummyScanner" -AuditLabel "MissingExec" -ModalTitle "T" -ModalDescription "D" -ExecutorFunction "Invoke-DoesNotExist_XYZ"
        $missingExecOk = (@($script:AuditLogs | Where-Object { $_ -match '\[ERROR\]\s+Executor function ''Invoke-DoesNotExist_XYZ'' was not found' }).Count -eq 1)

        # 3. Empty ExecutorFunction with PostExecuteScript succeeds with 0 [ERROR]
        $script:AuditLogs.Clear()
        Invoke-UltixAuditFlow -ScannerFunction "Test-SmokeDummyScanner" -AuditLabel "PostExec" -ModalTitle "T" -ModalDescription "D" -ExecutorFunction "" `
            -PostExecuteScript ({ param($items, $act) $script:PostHit.Ran = $true; $script:PostHit.Count = @($items).Count; $script:PostHit.Action = $act }.GetNewClosure())
        $postExecOk = (@($script:AuditLogs | Where-Object { $_ -match '\[ERROR\]' }).Count -eq 0) -and
                      $script:PostHit.Ran -and ($script:PostHit.Count -eq 2) -and ($script:PostHit.Action -eq "Apply")

        return [PSCustomObject]@{ AuditOnlyOk = $auditOnlyOk; MissingExecOk = $missingExecOk; PostExecOk = $postExecOk }
    }

    $afObj = if ($auditFlowIso.Output.Count -gt 0) { $auditFlowIso.Output[-1] } else { $null }
    Assert-UltixTest -Name "Invoke-UltixAuditFlow handles AuditOnly OptIn labels, missing executor [ERROR] guard & PostExecuteScript" `
        -Condition ((-not $auditFlowIso.HadErrors) -and ($null -ne $afObj) -and $afObj.AuditOnlyOk -and $afObj.MissingExecOk -and $afObj.PostExecOk) `
        -Detail $(if ($auditFlowIso.HadErrors) { $auditFlowIso.Errors -join "; " } elseif ($null -ne $afObj) { "AuditOnly=$($afObj.AuditOnlyOk), MissingExec=$($afObj.MissingExecOk), PostExec=$($afObj.PostExecOk)" } else { "No result" })
} catch [System.OperationCanceledException] {
    # FailFast already recorded the failure
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 02_Core" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
} finally {
    for ($i = $disposables.Count - 1; $i -ge 0; $i--) {
        if ($null -ne $disposables[$i]) {
            try { $disposables[$i].Dispose() } catch { }
        }
    }
    if ((Test-Path -LiteralPath "Variable:\global:UltixFontCache") -and ($global:UltixFontCache -is [System.Collections.IDictionary])) {
        foreach ($fObj in @($global:UltixFontCache.Values)) {
            if ($null -ne $fObj -and ($fObj -is [System.IDisposable])) {
                try { $fObj.Dispose() } catch { }
            }
        }
        $global:UltixFontCache.Clear()
    }
    if (([System.Management.Automation.PSTypeName]'WinUltix.ExpertConsole').Type) {
        try { [WinUltix.ExpertConsole]::Shutdown() } catch { }
    }
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
