# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 03: CORE PROFILES SNAPSHOT ENGINE TESTS (TIER 2)
# Scope : src\Modules\Core_Profiles.ps1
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

Initialize-UltixTestSuite -Name "03_CoreProfiles" -Tier "Mock" -FailFast:$FailFast

$disposables = [System.Collections.Generic.List[System.IDisposable]]::new()

function Get-ProfileAstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name
    }, $true) | Select-Object -First 1)
}

function Get-AsyncTaskParamScript {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.FunctionDefinitionAst]$FunctionAst,
        [Parameter(Mandatory=$true)][string]$ParamName
    )
    $asyncCmd = $FunctionAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq "Invoke-AsyncTask"
    }, $true)
    if ($null -eq $asyncCmd) { return $null }

    $elems = $asyncCmd.CommandElements
    for ($i = 0; $i -lt ($elems.Count - 1); $i++) {
        $el = $elems[$i]
        if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -eq $ParamName) {
            $argEl  = $elems[$i + 1]
            $sbExpr = $argEl.Find({
                param($n)
                $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
            }, $true)
            if ($null -ne $sbExpr) {
                $ext = $sbExpr.ScriptBlock.Extent.Text
                return $ext.Substring(1, $ext.Length - 2)
            }
        }
    }
    return $null
}

try {
    $root         = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $modulesDir   = Join-Path $root "src\Modules"
    $runtimePath  = Join-Path $modulesDir "Core_Runtime.ps1"
    $enginePath   = Join-Path $modulesDir "Core_Engine.ps1"
    $uiPath       = Join-Path $modulesDir "Core_UI.ps1"
    $profilesPath = Join-Path $modulesDir "Core_Profiles.ps1"

    $mainRaw     = [System.IO.File]::ReadAllText((Join-Path $root "src\WinUltix.ps1"), [System.Text.UTF8Encoding]::new($false))
    $verMatch    = [regex]::Match($mainRaw, '\$Global:AppVersion\s*=\s*["'']([^"'']+)["'']')
    $appVersion  = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { "v0.0" }

    $profilesRaw = [System.IO.File]::ReadAllText($profilesPath, [System.Text.UTF8Encoding]::new($false))
    $profilesAst = (Test-UltixAstString -Content $profilesRaw).Ast

    $fnExportAst = Get-ProfileAstFunction -RootAst $profilesAst -Name "Export-WinUltixProfile"
    $fnModalAst  = Get-ProfileAstFunction -RootAst $profilesAst -Name "Show-WinUltixProfileImportModal"
    $fnImportAst = Get-ProfileAstFunction -RootAst $profilesAst -Name "Import-WinUltixProfile"

    # ------------------------------------------
    # 1. STATIC ARCHITECTURAL INVARIANTS (CORE_PROFILES.PS1)
    # ------------------------------------------
    $usesTaskResult = (([regex]::Matches($profilesRaw, '\bGet-UltixTaskResult\b')).Count -eq 2) -and
                      ($profilesRaw -match 'Get-UltixTaskResult[^\r\n]*-MarkerProperty\s+"UltixExportResult"') -and
                      ($profilesRaw -match 'Get-UltixTaskResult[^\r\n]*-MarkerProperty\s+"UltixImportResult"') -and
                      ($profilesRaw -notmatch 'Properties\.Match\("Ultix(Export|Import)Result"\)')
    Assert-UltixTest -Name "Core_Profiles uses Get-UltixTaskResult for both Export and Import" `
        -Condition $usesTaskResult

    $usesRegValueMap = ($profilesRaw -match 'Get-UltixRegValueMap\s+-Path\s+"HKLM:\\SOFTWARE\\WinUltix\\SRP"') -and
                       ($profilesRaw -notmatch '\$regObj\.Property')
    Assert-UltixTest -Name "Core_Profiles reads custom SRP roster via Get-UltixRegValueMap" `
        -Condition $usesRegValueMap

    $modalTxt          = if ($null -ne $fnModalAst) { $fnModalAst.Extent.Text } else { "" }
    $expectedFontRoles = @("ModalDesc", "ModalLabel", "ModalMono", "GridText", "ToolbarButton", "ModalAction")
    $missingModalRoles = @($expectedFontRoles | Where-Object { $modalTxt -notmatch "-Role\s+[`"']$_[`"']" })
    Assert-UltixTest -Name "Show-WinUltixProfileImportModal uses modal factory, Show-UltixModalDialog & cached font roles" `
        -Condition (($modalTxt -match '\bNew-UltixModalDialog\b') -and
                    ($modalTxt -match '\bShow-UltixModalDialog\b') -and
                    ($modalTxt -notmatch '\$modal\.ShowDialog\s*\(') -and
                    ($modalTxt -notmatch 'New-Object\s+System\.Drawing\.Font\b') -and
                    ($missingModalRoles.Count -eq 0)) `
        -Detail $(if ($missingModalRoles.Count -eq 0) { "6/6 roles verified" } else { "Missing: $($missingModalRoles -join ', ')" })

    $guardedFns = @(
        "Invoke-ApplyRegistry",
        "Invoke-ApplyPowerDisplay",
        "Invoke-ApplyUsbSecurity",
        "Invoke-ApplySRP",
        "Invoke-ApplyServices",
        "Invoke-ApplyTasks",
        "Get-StartMenuState"
    )
    $missingGuards = [System.Collections.Generic.List[string]]::new()
    foreach ($gFn in $guardedFns) {
        $hasCmd = ($profilesRaw -match ("Get-Command\s+" + [regex]::Escape($gFn) + "\s+-ErrorAction\s+SilentlyContinue"))
        $hasLog = ($profilesRaw -match ("\[ERROR\]\s+Missing function '" + [regex]::Escape($gFn) + "'"))
        if (-not ($hasCmd -and $hasLog)) { [void]$missingGuards.Add($gFn) }
    }
    Assert-UltixTest -Name "Import-WinUltixProfile declares Get-Command guard + [ERROR] log for all 7 external functions" `
        -Condition ($missingGuards.Count -eq 0) `
        -Detail $(if ($missingGuards.Count -eq 0) { "7/7 guarded" } else { "Missing: $($missingGuards -join ', ')" })

    $exportWorkerCode     = if ($null -ne $fnExportAst) { Get-AsyncTaskParamScript -FunctionAst $fnExportAst -ParamName "ScriptBlock" } else { $null }
    $importWorkerCode     = if ($null -ne $fnImportAst) { Get-AsyncTaskParamScript -FunctionAst $fnImportAst -ParamName "ScriptBlock" } else { $null }
    $importOnCompleteCode = if ($null -ne $fnImportAst) { Get-AsyncTaskParamScript -FunctionAst $fnImportAst -ParamName "OnComplete" } else { $null }

    Assert-UltixTest -Name "Extracted Export/Import worker and OnComplete ScriptBlocks from Core_Profiles AST" `
        -Condition ((-not [string]::IsNullOrWhiteSpace($exportWorkerCode)) -and
                    (-not [string]::IsNullOrWhiteSpace($importWorkerCode)) -and
                    (-not [string]::IsNullOrWhiteSpace($importOnCompleteCode)))

    # ------------------------------------------
    # 2. LOAD CORE MODULES & HEADLESS IMPORT MODAL TESTS
    # ------------------------------------------
    Set-StrictMode -Off

    $Global:AppVersion = $appVersion
    $script:ScriptDir  = Join-Path $root "src"

    $loadOk  = $false
    $loadErr = ""
    try {
        . $runtimePath
        . $enginePath
        . $uiPath
        . $profilesPath
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Dot-sourced Core_Runtime, Core_Engine, Core_UI and Core_Profiles cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Core_Profiles tests after load failure.")
    }

    # 2a. Headless Show-WinUltixProfileImportModal: Sparse Snapshot under StrictMode + Cancel + Dispose
    $sparseCheck = & {
        Set-StrictMode -Version Latest

        $ctx = @{
            Modal           = $null
            ImportEnabled   = $true
            SelAllEnabled   = $true
            SelNoneEnabled  = $true
            PreviewFontName = ""
            PreviewText     = ""
            RowCount        = -1
        }

        function Enable-WinUltixDarkTitleBar { param($Form) }
        function Enable-UltixDoubleBuffer    { param($Control) }
        function Show-UltixModalDialog {
            param([System.Windows.Forms.Form]$Form, $Owner = $null)
            $ctx.Modal = $Form
            $btnImp  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "Import Selected Categories" }) | Select-Object -First 1
            $btnAll  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "Select All" }) | Select-Object -First 1
            $btnNone = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "Deselect All" }) | Select-Object -First 1
            $txtPrv  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] }) | Select-Object -First 1
            $lvCats  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.ListView] }) | Select-Object -First 1

            $ctx.ImportEnabled   = if ($null -ne $btnImp)  { [bool]$btnImp.Enabled }  else { $true }
            $ctx.SelAllEnabled   = if ($null -ne $btnAll)  { [bool]$btnAll.Enabled }  else { $true }
            $ctx.SelNoneEnabled  = if ($null -ne $btnNone) { [bool]$btnNone.Enabled } else { $true }
            $ctx.PreviewFontName = if ($null -ne $txtPrv -and $null -ne $txtPrv.Font) { [string]$txtPrv.Font.FontFamily.Name } else { "" }
            $ctx.PreviewText     = if ($null -ne $txtPrv)  { [string]$txtPrv.Text }   else { "" }
            $ctx.RowCount        = if ($null -ne $lvCats)  { [int]$lvCats.Items.Count } else { -1 }
            return [System.Windows.Forms.DialogResult]::Cancel
        }

        $sparseProfile = [PSCustomObject]@{
            SchemaVersion   = "WinUltix_Snapshot_v1"
            AppVersion      = $appVersion
            ExportTimestamp = "2026-12-11 12:00:00"
            SourceMachine   = "TEST-SPARSE"
        }
        $retVal = Show-WinUltixProfileImportModal -ProfileData $sparseProfile
        return [PSCustomObject]@{
            ReturnedNull    = ($null -eq $retVal)
            Disposed        = ($null -ne $ctx.Modal -and $ctx.Modal.IsDisposed)
            ImportDisabled  = (-not $ctx.ImportEnabled)
            SelAllDisabled  = (-not $ctx.SelAllEnabled)
            SelNoneDisabled = (-not $ctx.SelNoneEnabled)
            RowCountZero    = ($ctx.RowCount -eq 0)
            PreviewOk       = (($ctx.PreviewFontName -eq "Consolas") -and ($ctx.PreviewText -match 'zero active settings'))
        }
    }
    Assert-UltixTest -Name "Headless Show-WinUltixProfileImportModal handles sparse StrictMode snapshot, disables actions & disposes modal" `
        -Condition ($sparseCheck.ReturnedNull -and $sparseCheck.Disposed -and $sparseCheck.ImportDisabled -and
                    $sparseCheck.SelAllDisabled -and $sparseCheck.SelNoneDisabled -and $sparseCheck.RowCountZero -and $sparseCheck.PreviewOk)

    # 2b. Headless Show-WinUltixProfileImportModal: Full 11-Category Snapshot, Toolbar Toggle, Selective Uncheck & Dispose
    $fullCheck = & {
        Set-StrictMode -Version Latest

        $ctx = @{
            Modal          = $null
            TotalRows      = 0
            CheckedAfterNo = -1
            CheckedAfterAl = -1
            QuantumOk      = $false
            SrpOk          = $false
            HwSplitOk      = $false
            InitPreviewOk  = $false
        }

        function Enable-WinUltixDarkTitleBar { param($Form) }
        function Enable-UltixDoubleBuffer    { param($Control) }
        function Show-UltixModalDialog {
            param([System.Windows.Forms.Form]$Form, $Owner = $null)
            $ctx.Modal = $Form

            $lvCats  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.ListView] }) | Select-Object -First 1
            $btnAll  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "Select All" }) | Select-Object -First 1
            $btnNone = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq "Deselect All" }) | Select-Object -First 1
            $txtPrv  = @($Form.Controls | Where-Object { $_ -is [System.Windows.Forms.TextBox] }) | Select-Object -First 1

            $ctx.TotalRows     = $lvCats.Items.Count
            $ctx.InitPreviewOk = ($txtPrv.Text -match 'Taskbar: Disable Widgets')

            $tagMap = @{}
            foreach ($it in $lvCats.Items) {
                if ($null -ne $it.Tag) { $tagMap[$it.Tag.Key] = $it.Tag }
            }
            $ctx.QuantumOk = $tagMap.ContainsKey("QuantumScheduler") -and ($tagMap["QuantumScheduler"].Count -eq "0x26") -and ($tagMap["QuantumScheduler"].Details -match '38 dec')
            $ctx.SrpOk     = $tagMap.ContainsKey("SrpLocks") -and ($tagMap["SrpLocks"].Details -match 'CompatTelRunner') -and ($tagMap["SrpLocks"].Details -match '\[Custom\] custom\.exe => C:\\Tools\\custom\.exe')
            $ctx.HwSplitOk = $tagMap.ContainsKey("AffinityLasso") -and $tagMap.ContainsKey("HardwareLocks") -and
                             ($tagMap["HardwareLocks"].Details -match '\[CPPC\]') -and
                             ($tagMap["HardwareLocks"].Details -match '\[Timer\]') -and
                             ($tagMap["HardwareLocks"].Details -match '\[NVMe/IO\]') -and
                             ($tagMap["HardwareLocks"].Details -match '\[TCP\]')

            $onClickMi = [System.Windows.Forms.Button].GetMethod("OnClick", [System.Reflection.BindingFlags]"Instance,NonPublic")
            [void]$onClickMi.Invoke($btnNone, @([System.EventArgs]::Empty))
            $ctx.CheckedAfterNo = @($lvCats.Items | Where-Object { $_.Checked }).Count

            [void]$onClickMi.Invoke($btnAll, @([System.EventArgs]::Empty))
            $ctx.CheckedAfterAl = @($lvCats.Items | Where-Object { $_.Checked }).Count

            foreach ($it in $lvCats.Items) {
                if ($null -ne $it.Tag -and $it.Tag.Key -in @("StartMenu", "DnsProfile")) {
                    $it.Checked = $false
                }
            }
            return [System.Windows.Forms.DialogResult]::OK
        }

        $fullProfile = [PSCustomObject]@{
            SchemaVersion           = "WinUltix_Snapshot_v1"
            AppVersion              = $appVersion
            ExportTimestamp         = "2026-12-11 12:05:00"
            SourceMachine           = "TEST-FULL-RIG"
            Win32PrioritySeparation = 0x26
            StartMenuClean          = $true
            DnsProfile              = [PSCustomObject]@{ Provider = "Quad9 (9.9.9.9)"; EnableDoH = $true; EnableIPv6 = $true }
            RegistryTweaks          = @("Taskbar: Disable Widgets")
            PowerDisplayTweaks      = @("Disable Hibernation")
            UsbSecurityLocks        = @("USBSTOR")
            CustomSrpRoster         = [PSCustomObject]@{ "custom.exe" = "C:\Tools\custom.exe" }
            ActiveSrpLocks          = @("Block CompatTelRunner")
            DisabledServices        = @("DiagTrack", "SysMain")
            DisabledTasks           = @("Customer Experience Improvement")
            AffinityLasso           = @("game.exe")
            HardwareLocks           = [PSCustomObject]@{
                CPPCUnhidden  = @("CPPC Preferred Cores")
                TimerTweaks   = @("TSC 0.5ms")
                NVMeTweaks    = @("Disable SysMain")
                GlobalNetwork = @("Disable RSC")
            }
        }
        $selectedKeys = @(Show-WinUltixProfileImportModal -ProfileData $fullProfile)
        return [PSCustomObject]@{
            SelectedKeys   = $selectedKeys
            Disposed       = ($null -ne $ctx.Modal -and $ctx.Modal.IsDisposed)
            TotalRows      = $ctx.TotalRows
            CheckedAfterNo = $ctx.CheckedAfterNo
            CheckedAfterAl = $ctx.CheckedAfterAl
            QuantumOk      = $ctx.QuantumOk
            SrpOk          = $ctx.SrpOk
            HwSplitOk      = $ctx.HwSplitOk
            InitPreviewOk  = $ctx.InitPreviewOk
        }
    }
    $selKeys = @($fullCheck.SelectedKeys)
    Assert-UltixTest -Name "Headless Show-WinUltixProfileImportModal renders all 11 categories, splits Affinity/HW, toggles toolbar & returns selective subset" `
        -Condition (($fullCheck.TotalRows -eq 11) -and ($fullCheck.CheckedAfterNo -eq 0) -and ($fullCheck.CheckedAfterAl -eq 11) -and
                    $fullCheck.QuantumOk -and $fullCheck.SrpOk -and $fullCheck.HwSplitOk -and $fullCheck.InitPreviewOk -and
                    ($selKeys.Count -eq 9) -and ($selKeys -contains "AffinityLasso") -and ($selKeys -contains "HardwareLocks") -and
                    ($selKeys -notcontains "StartMenu") -and ($selKeys -notcontains "DnsProfile") -and $fullCheck.Disposed) `
        -Detail "Rows=$($fullCheck.TotalRows), Selected=$($selKeys.Count)/11, Disposed=$($fullCheck.Disposed)"

    # ------------------------------------------
    # 3. ISOLATED DRY-RUN: IMPORT-WINULTIXPROFILE WORKER & ONCOMPLETE
    # ------------------------------------------

    # 3A. Missing-function guards (7/7), mutation traps & TrackFailureLogs regex verification
    $mockSyncA = [hashtable]::Synchronized(@{
        Logs              = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        RebootReasons     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        NestedErrors      = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        Progress          = -1
        LockProgress      = $false
        TrackFailureLogs  = $false
        TrackedFailures   = 0
        ExplorerRestarted = $false
    })
    $mockExpertHitsA = [System.Collections.Concurrent.ConcurrentQueue[PSCustomObject]]::new()

    $mockSnapA = [PSCustomObject]@{
        SchemaVersion           = "WinUltix_Snapshot_v1"
        SourceMachine           = "TEST-GUARDS"
        Win32PrioritySeparation = $null
        StartMenuClean          = $true
        DnsProfile              = $null
        RegistryTweaks          = @("MockReg")
        PowerDisplayTweaks      = @("MockPwr")
        UsbSecurityLocks        = @("MockLayer")
        CustomSrpRoster         = $null
        ActiveSrpLocks          = @("MockSrp")
        DisabledServices        = @("MockSvc")
        DisabledTasks           = @("MockTask")
        AffinityLasso           = @()
        HardwareLocks           = $null
    }
    $mockCatsA = @("RegistryTweaks", "PowerDisplay", "UsbSecurity", "SrpLocks", "Services", "Tasks", "StartMenu")

    $iso3A = Invoke-UltixIsolatedRunspace `
        -Variables @{ UltixSync = $mockSyncA; UltixTestExpertHits = $mockExpertHitsA } `
        -Arguments @($importWorkerCode, $mockSnapA, $mockCatsA) `
        -ScriptBlock {
            param([string]$WorkerCode, $Snap, [string[]]$Cats)
            Set-StrictMode -Off

            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                $UltixTestExpertHits.Enqueue([PSCustomObject]@{ Output = $OutputText; ExitCode = $ExitCode; Module = $Module })
            }
            function global:Set-UltixRegValue       { throw "MUTATION_BLOCKED: Set-UltixRegValue" }
            function global:Remove-UltixRegItem     { throw "MUTATION_BLOCKED: Remove-UltixRegItem" }
            function global:Invoke-UltixExe         { throw "MUTATION_BLOCKED: Invoke-UltixExe" }
            function global:Clear-StartMenu         { throw "GUARD_BYPASSED: Clear-StartMenu called despite missing Get-StartMenuState" }

            function global:Get-RegState_Taskbar    { return @([PSCustomObject]@{ UIDisplayName = "MockReg"; IsDetected = $true; ActionData = @{ Name = "NotQuantum" } }) }
            function global:Get-PowerDisplayState   { return @([PSCustomObject]@{ UIDisplayName = "MockPwr (Current: 0)"; IsDetected = $true }) }
            function global:Get-UsbSecurityState    { return @([PSCustomObject]@{ UIDisplayName = "MockUsb"; IsDetected = $true; ActionData = @{ Layer = "MockLayer" } }) }
            function global:Get-RegState_SRP        { return @([PSCustomObject]@{ UIDisplayName = "MockSrp"; IsDetected = $true }) }
            function global:Get-ServicesState_Light { return @([PSCustomObject]@{ UIDisplayName = "MockSvc"; IsDetected = $true; ActionData = @{ Name = "MockSvc" } }) }
            function global:Get-TelemetryTasksState { return @([PSCustomObject]@{ UIDisplayName = "MockTask"; IsDetected = $true }) }

            & ([scriptblock]::Create($WorkerCode)) $Snap $Cats
        }

    $res3A = Get-UltixTaskResult -Output $iso3A.Output -MarkerProperty "UltixImportResult"
    Assert-UltixTest -Name "Import-WinUltixProfile dry-run completes with 0 stream errors & 0 unhandled CategoryErrors" `
        -Condition ((-not $iso3A.HadErrors) -and ($null -ne $res3A) -and ($res3A.UltixImportResult -eq $true) -and ($res3A.CategoryErrors -eq 0) -and (-not $res3A.DidClearStartMenu)) `
        -Detail $(if ($iso3A.HadErrors) { $iso3A.Errors -join "; " } else { "CategoryErrors=$($res3A.CategoryErrors)" })

    $logs3A = @($mockSyncA.Logs.ToArray())
    $hits3A = @($mockExpertHitsA.ToArray())
    $guardFailures = [System.Collections.Generic.List[string]]::new()
    foreach ($fn in $guardedFns) {
        $logMatch = @($logs3A | Where-Object { $_ -match ("\[ERROR\]\s+Missing function '" + [regex]::Escape($fn) + "'") }).Count
        $expMatch = @($hits3A | Where-Object { $_.ExitCode -eq 1 -and $_.Module -eq "PROFILE" -and $_.Output -eq "Missing function '$fn'" }).Count
        if ($logMatch -ne 1 -or $expMatch -ne 1) {
            [void]$guardFailures.Add("${fn}(Log=$logMatch,Exp=$expMatch)")
        }
    }
    Assert-UltixTest -Name "Import-WinUltixProfile missing-function guards fire cleanly for all 7 functions & block Clear-StartMenu" `
        -Condition ($guardFailures.Count -eq 0) `
        -Detail $(if ($guardFailures.Count -eq 0) { "7/7 GUI [ERROR] + Expert [EXIT: 1]" } else { $guardFailures -join "; " })

    $trackedCount3A = 0
    foreach ($line in $logs3A) {
        if ($line -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
            $line -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
            $trackedCount3A++
        }
    }
    Assert-UltixTest -Name "Core_Engine TrackFailureLogs filter catches all 7 missing-function [ERROR] logs" `
        -Condition ($mockSyncA.TrackFailureLogs -eq $true -and $trackedCount3A -eq 7) `
        -Detail "TrackedFailures=$trackedCount3A/7"

    # 3B. Domain contracts: per-category fault isolation, Quantum exclusion, service dedup, selective HW filter & StartMenu flag
    $mockSyncB = [hashtable]::Synchronized(@{
        Logs              = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        RebootReasons     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        NestedErrors      = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        Progress          = -1
        LockProgress      = $false
        TrackFailureLogs  = $false
        TrackedFailures   = 0
        ExplorerRestarted = $false
    })
    $recorderB = @{
        RegWrites    = [System.Collections.Generic.List[PSCustomObject]]::new()
        AppliedReg   = @()
        AppliedPwr   = @()
        AppliedSrp   = @()
        AppliedSvc   = @()
        AppliedTasks = @()
        DnsCall      = $null
        HwCall       = $null
        ExpertErrors = [System.Collections.Generic.List[PSCustomObject]]::new()
    }

    $mockSnapB = [PSCustomObject]@{
        SchemaVersion           = "WinUltix_Snapshot_v1"
        SourceMachine           = "TEST-DOMAIN"
        Win32PrioritySeparation = 0x26
        StartMenuClean          = $true
        DnsProfile              = [PSCustomObject]@{ Provider = "Quad9 (9.9.9.9)"; EnableDoH = $true; EnableIPv6 = $true }
        RegistryTweaks          = @("MockReg", "QuantumRule")
        PowerDisplayTweaks      = @("Hibernate")
        UsbSecurityLocks        = @("USBSTOR")
        CustomSrpRoster         = [PSCustomObject]@{ "bad.exe" = "C:\Tools\bad.exe" }
        ActiveSrpLocks          = @("MockSrp")
        DisabledServices        = @("DiagTrack", "SysMain")
        DisabledTasks           = @("MockTask")
        AffinityLasso           = @("game.exe")
        HardwareLocks           = [PSCustomObject]@{
            CPPCUnhidden  = @("CPPC1")
            TimerTweaks   = @("TSC")
            NVMeTweaks    = @()
            GlobalNetwork = @()
        }
    }
    # Deliberately select AffinityLasso WITHOUT HardwareLocks to verify selective hardware filtering
    $mockCatsB = @("RegistryTweaks", "QuantumScheduler", "PowerDisplay", "UsbSecurity", "SrpLocks", "Services", "Tasks", "StartMenu", "DnsProfile", "AffinityLasso")

    $iso3B = Invoke-UltixIsolatedRunspace `
        -Variables @{ UltixSync = $mockSyncB; UltixRec = $recorderB } `
        -Arguments @($importWorkerCode, $mockSnapB, $mockCatsB) `
        -ScriptBlock {
            param([string]$WorkerCode, $Snap, [string[]]$Cats)
            Set-StrictMode -Off

            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                if ($ExitCode -ne 0) {
                    $UltixRec.ExpertErrors.Add([PSCustomObject]@{ Output = $OutputText; ExitCode = $ExitCode; Module = $Module })
                }
            }
            function global:Set-UltixRegValue {
                param($Path, $Name, $Value, $Type, $Module)
                $UltixRec.RegWrites.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type; Module = $Module })
            }
            function global:Get-RegState_Taskbar {
                return @(
                    [PSCustomObject]@{ UIDisplayName = "MockReg";     IsDetected = $true; ActionData = @{ Name = "SomeVal" } },
                    [PSCustomObject]@{ UIDisplayName = "QuantumRule"; IsDetected = $true; ActionData = @{ Name = "Win32PrioritySeparation" } }
                )
            }
            function global:Invoke-ApplyRegistry {
                param([array]$SelectedItems, [string]$CategoryName, [string]$Operation)
                $UltixRec.AppliedReg = @($SelectedItems | Select-Object -ExpandProperty UIDisplayName)
            }
            function global:Get-PowerDisplayState {
                return @([PSCustomObject]@{ UIDisplayName = "Hibernate (Current: Enabled)"; IsDetected = $true })
            }
            function global:Invoke-ApplyPowerDisplay {
                param([array]$SelectedItems, [string]$Operation)
                $UltixRec.AppliedPwr = @($SelectedItems | Select-Object -ExpandProperty UIDisplayName)
            }
            function global:Get-UsbSecurityState {
                throw "Simulated USB category crash"
            }
            function global:Get-RegState_SRP {
                return @([PSCustomObject]@{ UIDisplayName = "MockSrp"; IsDetected = $true })
            }
            function global:Invoke-ApplySRP {
                param([array]$SelectedItems, [string]$Operation)
                $UltixRec.AppliedSrp = @($SelectedItems | Select-Object -ExpandProperty UIDisplayName)
            }
            function global:Get-ServicesState_Light {
                return @([PSCustomObject]@{ UIDisplayName = "DiagTrack"; IsDetected = $true; ActionData = @{ Name = "DiagTrack" } })
            }
            function global:Get-ServicesState_Heavy {
                return @(
                    [PSCustomObject]@{ UIDisplayName = "DiagTrack"; IsDetected = $true; ActionData = @{ Name = "DiagTrack" } },
                    [PSCustomObject]@{ UIDisplayName = "SysMain";   IsDetected = $true; ActionData = @{ Name = "SysMain" } }
                )
            }
            function global:Invoke-ApplyServices {
                param([array]$SelectedItems, [string]$ProfileName, [string]$Operation)
                $UltixRec.AppliedSvc = @($SelectedItems | ForEach-Object { $_.ActionData.Name })
            }
            function global:Get-TelemetryTasksState {
                return @([PSCustomObject]@{ UIDisplayName = "MockTask"; IsDetected = $true })
            }
            function global:Invoke-ApplyTasks {
                param([array]$SelectedItems, [string]$Operation)
                $UltixRec.AppliedTasks = @($SelectedItems | Select-Object -ExpandProperty UIDisplayName)
            }
            function global:Get-StartMenuState {
                return @([PSCustomObject]@{ UIDisplayName = "StartMenu"; IsDetected = $true })
            }
            function global:Clear-StartMenu {
                param([string]$Operation)
                $UltixSync.ExplorerRestarted = $true
            }
            function global:Set-CustomDNS {
                param([string]$Provider, [bool]$EnableDoH, [bool]$EnableIPv6)
                $UltixRec.DnsCall = [PSCustomObject]@{ Provider = $Provider; EnableDoH = $EnableDoH; EnableIPv6 = $EnableIPv6 }
            }
            function global:Import-UltixHardwareSnapshot {
                param($ProfileData)
                $UltixRec.HwCall = $ProfileData
            }

            & ([scriptblock]::Create($WorkerCode)) $Snap $Cats
        }

    $res3B  = Get-UltixTaskResult -Output $iso3B.Output -MarkerProperty "UltixImportResult"
    $logs3B = @($mockSyncB.Logs.ToArray())

    $catTrackedDoubleCount = 0
    foreach ($line in $logs3B) {
        if ($line -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
            $line -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
            $catTrackedDoubleCount++
        }
    }
    $catIsolationOk = (-not $iso3B.HadErrors) -and ($null -ne $res3B) -and
                      ($res3B.CategoryErrors -eq 1) -and (@($res3B.FailedCategories) -contains "UsbSecurity") -and
                      (-not $mockSyncB.LockProgress) -and ($mockSyncB.Progress -eq 100) -and
                      (@($logs3B | Where-Object { $_ -match "\[ERROR\]\s+Category 'UsbSecurity' failed:\s+Simulated USB category crash" }).Count -eq 1) -and
                      ($catTrackedDoubleCount -eq 0)
    Assert-UltixTest -Name "Import-WinUltixProfile isolates category exceptions, unlocks progress, prevents TrackFailureLogs double-count & continues" `
        -Condition $catIsolationOk `
        -Detail "CategoryErrors=$(if($res3B){$res3B.CategoryErrors}else{'null'}), DoubleCount=$catTrackedDoubleCount"

    $quantumWriteOk = (@($recorderB.RegWrites | Where-Object { $_.Path -eq "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -and $_.Name -eq "Win32PrioritySeparation" -and $_.Value -eq 0x26 -and $_.Type -eq "DWord" -and $_.Module -eq "PROFILE" }).Count -eq 1)
    $srpWriteOk     = (@($recorderB.RegWrites | Where-Object { $_.Path -eq "HKLM:\SOFTWARE\WinUltix\SRP" -and $_.Name -eq "bad.exe" -and $_.Value -eq "C:\Tools\bad.exe" -and $_.Type -eq "String" -and $_.Module -eq "PROFILE" }).Count -eq 1)
    $regFilterOk    = (@($recorderB.AppliedReg).Count -eq 1) -and ($recorderB.AppliedReg[0] -eq "MockReg")
    $pwrMatchOk     = (@($recorderB.AppliedPwr).Count -eq 1) -and ($recorderB.AppliedPwr[0] -eq "Hibernate (Current: Enabled)")
    $svcDedupOk     = (@($recorderB.AppliedSvc).Count -eq 2) -and ($recorderB.AppliedSvc -contains "DiagTrack") -and ($recorderB.AppliedSvc -contains "SysMain")
    Assert-UltixTest -Name "Import-WinUltixProfile filters Win32PrioritySeparation from RegistryTweaks, strips PowerDisplay suffix, deduplicates Light+Heavy services & restores SRP/Quantum" `
        -Condition ($quantumWriteOk -and $srpWriteOk -and $regFilterOk -and $pwrMatchOk -and $svcDedupOk -and
                    (@($recorderB.AppliedSrp).Count -eq 1) -and (@($recorderB.AppliedTasks).Count -eq 1))

    $startAndDnsOk = ($null -ne $res3B) -and ($res3B.DidClearStartMenu -eq $true) -and
                     ($null -ne $recorderB.DnsCall) -and ($recorderB.DnsCall.Provider -eq "Quad9 (9.9.9.9)") -and
                     $recorderB.DnsCall.EnableDoH -and $recorderB.DnsCall.EnableIPv6
    $hwAffList     = @(if ($null -ne $recorderB.HwCall) { $recorderB.HwCall.AffinityLasso })
    $hwSelectiveOk = ($null -ne $recorderB.HwCall) -and
                     ($hwAffList.Count -eq 1) -and ($hwAffList[0] -eq "game.exe") -and
                     ($null -eq $recorderB.HwCall.HardwareLocks)
    Assert-UltixTest -Name "Import-WinUltixProfile tracks DidClearStartMenu, forwards DNS/DoH flags & isolates AffinityLasso from unchecked HardwareLocks" `
        -Condition ($startAndDnsOk -and $hwSelectiveOk) `
        -Detail "StartDns=$startAndDnsOk, HwSelective=$hwSelectiveOk"

    # 3C. Import-WinUltixProfile -OnComplete: Explorer restart deduplication + error summary formatting
    $iso3C = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-UltixTaskResult") `
        -Arguments @($importOnCompleteCode) `
        -ScriptBlock {
            param([string]$OnCompleteCode)
            Set-StrictMode -Off

            $rec = @{
                Logs          = [System.Collections.Generic.List[string]]::new()
                BroadcastHits = 0
                SearchStopHit = 0
                ShellEnvHits  = 0
                ShellEnvMod   = ""
                DnsRefreshHit = 0
                ProgVal       = -1
            }

            function global:Write-GUI { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) [void]$rec.Logs.Add($Message) }
            function global:Update-Progress { param([int]$Percent) $rec.ProgVal = $Percent }
            function global:Update-DNSLabel { $rec.DnsRefreshHit++ }
            function global:Invoke-UltixStep {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                if ($Command -match 'BroadcastShellRefresh') { $rec.BroadcastHits++ }
            }
            function global:Stop-UltixProcess {
                param([string[]]$Name, [string]$Module = "")
                if ($Name -contains "SearchHost") { $rec.SearchStopHit++ }
                return 1
            }
            function global:Update-ShellEnvironment {
                param([array]$ModifiedItems, [string]$Module = "")
                $rec.ShellEnvHits++
                $rec.ShellEnvMod = $Module
            }

            $ocSb = [scriptblock]::Create($OnCompleteCode)

            # Case 1: DidClearStartMenu = $true + RestartSearch = $true + 0 errors
            $out1 = @([PSCustomObject]@{
                UltixImportResult = $true
                ModifiedRegItems  = @([PSCustomObject]@{ ActionData = @{ RestartSearch = $true } })
                DidClearStartMenu = $true
                CategoryErrors    = 0
                FailedCategories  = @()
                SyncRef           = @{ TrackedFailures = 0 }
            })
            & $ocSb $out1
            $case1Ok = ($rec.BroadcastHits -eq 1) -and ($rec.SearchStopHit -eq 1) -and ($rec.ShellEnvHits -eq 0) -and
                       ($rec.DnsRefreshHit -eq 1) -and ($rec.ProgVal -eq 0) -and
                       (@($rec.Logs | Where-Object { $_ -match 'ALL CATEGORIES SUCCEEDED' }).Count -eq 1)

            # Case 2: DidClearStartMenu = $false + CategoryErrors = 1 + TrackedFailures = 2
            $rec.Logs.Clear()
            $out2 = @([PSCustomObject]@{
                UltixImportResult = $true
                ModifiedRegItems  = @([PSCustomObject]@{ ActionData = @{ RestartSearch = $false } })
                DidClearStartMenu = $false
                CategoryErrors    = 1
                FailedCategories  = @("UsbSecurity")
                SyncRef           = @{ TrackedFailures = 2 }
            })
            & $ocSb $out2
            $case2Ok = ($rec.ShellEnvHits -eq 1) -and ($rec.ShellEnvMod -eq "PROFILE") -and ($rec.DnsRefreshHit -eq 2) -and
                       (@($rec.Logs | Where-Object { $_ -match 'Categories with fatal errors:\s+UsbSecurity' }).Count -eq 1) -and
                       (@($rec.Logs | Where-Object { $_ -match 'Category errors:\s+1 \| Item/Stream errors:\s+2' }).Count -eq 1)

            return [PSCustomObject]@{ Case1Ok = $case1Ok; Case2Ok = $case2Ok }
        }

    $ocRes = if ($iso3C.Output.Count -gt 0) { $iso3C.Output[-1] } else { $null }
    Assert-UltixTest -Name "Import-WinUltixProfile -OnComplete deduplicates Explorer restart after Clear-StartMenu & reports partial errors accurately" `
        -Condition ((-not $iso3C.HadErrors) -and ($null -ne $ocRes) -and $ocRes.Case1Ok -and $ocRes.Case2Ok) `
        -Detail $(if ($iso3C.HadErrors) { $iso3C.Errors -join "; " } elseif ($null -ne $ocRes) { "DedupCase=$($ocRes.Case1Ok), ErrorSummaryCase=$($ocRes.Case2Ok)" } else { "No result" })

    # ------------------------------------------
    # 4. ISOLATED DRY-RUN: EXPORT-WINULTIXPROFILE WORKER (IN-MEMORY, ZERO DISK WRITES)
    # ------------------------------------------
    $runExportMock = {
        param([string]$DnsProviderName, [bool]$DnsDoh, [string]$DnsV6)

        $syncExp = [hashtable]::Synchronized(@{
            Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
            Progress = -1
        })
        $capture = @{ Path = ""; Json = "" }

        $isoExp = Invoke-UltixIsolatedRunspace `
            -Variables @{
                UltixSync          = $syncExp
                AppVersion         = $appVersion
                UltixExportCapture = $capture
                MockDnsProvider    = $DnsProviderName
                MockDnsDoh         = $DnsDoh
                MockDnsV6          = $DnsV6
            } `
            -Arguments @($exportWorkerCode, "Z:\__WinUltix_Mock_NoDisk__\profile.json") `
            -ScriptBlock {
                param([string]$WorkerCode, [string]$OutFile)
                Set-StrictMode -Off

                function global:Get-RegState_Taskbar {
                    return @(
                        [PSCustomObject]@{ UIDisplayName = "Reg: AppliedOne";  IsDetected = $false },
                        [PSCustomObject]@{ UIDisplayName = "Reg: Unapplied";   IsDetected = $true  }
                    )
                }
                function global:Get-UltixRegValueMap {
                    param([string]$Path)
                    return [ordered]@{ "blocked.exe" = "C:\Blocked\blocked.exe" }
                }
                function global:Get-RegState_SRP {
                    return @([PSCustomObject]@{ UIDisplayName = "SRP: ActiveRule"; IsDetected = $false })
                }
                function global:Get-ServicesState_Light {
                    return @(
                        [PSCustomObject]@{ UIDisplayName = "SvcExisting"; IsDetected = $false; ActionData = @{ Name = "MockSvcExisting" } },
                        [PSCustomObject]@{ UIDisplayName = "SvcAbsent";   IsDetected = $false; ActionData = @{ Name = "MockSvcAbsent" } }
                    )
                }
                function global:Get-ServicesState_Heavy {
                    return @(
                        [PSCustomObject]@{ UIDisplayName = "SvcExistingDup"; IsDetected = $false; ActionData = @{ Name = "MockSvcExisting" } }
                    )
                }
                function global:Test-Path {
                    [CmdletBinding()]
                    param([string]$LiteralPath, [string]$Path)
                    $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                    return ($p -eq "HKLM:\SYSTEM\CurrentControlSet\Services\MockSvcExisting")
                }
                function global:Get-ScheduledTask {
                    [CmdletBinding()]
                    param()
                    return @([PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Mock\Telemetry"; State = "Disabled" })
                }
                function global:Get-TelemetryTasksState {
                    return @(
                        [PSCustomObject]@{ UIDisplayName = "MockTelemetryGroup"; IsDetected = $false; ActionData = @{ TaskPath = "\Microsoft\Windows\Mock\*" } },
                        [PSCustomObject]@{ UIDisplayName = "MockMissingGroup";   IsDetected = $false; ActionData = @{ TaskPath = "\Microsoft\Windows\NoMatch\*" } }
                    )
                }
                function global:Get-PowerDisplayState {
                    return @(
                        [PSCustomObject]@{ UIDisplayName = "Disable Hibernation (Current: Disabled)"; IsDetected = $false },
                        [PSCustomObject]@{ UIDisplayName = "Display Timeout (Current: 15m)";          IsDetected = $true  }
                    )
                }
                function global:Get-UsbSecurityState {
                    return @([PSCustomObject]@{ UIDisplayName = "Block USB Storage"; IsDetected = $false; ActionData = @{ Layer = "USBSTOR" } })
                }
                function global:Export-UltixHardwareSnapshot {
                    return @{
                        AffinityLasso = @("game.exe")
                        CPPCUnhidden  = @("CPPC1")
                        TimerTweaks   = @("TSC")
                        NVMeTweaks    = @()
                        GlobalNetwork = @("RSC")
                    }
                }
                function global:Get-StartMenuState {
                    return @([PSCustomObject]@{ UIDisplayName = "Clean Start Menu"; IsDetected = $false })
                }
                function global:Get-UltixActiveNetworkAdapters {
                    return @([PSCustomObject]@{
                        ProviderName       = $MockDnsProvider
                        IsDohActive        = $MockDnsDoh
                        StaticNameServerV6 = $MockDnsV6
                    })
                }
                function global:Set-Content {
                    [CmdletBinding()]
                    param(
                        [Parameter(ValueFromPipeline=$true)]$Value,
                        [string]$LiteralPath,
                        [string]$Encoding,
                        [switch]$Force
                    )
                    process {
                        $UltixExportCapture.Path = $LiteralPath
                        $UltixExportCapture.Json = [string]$Value
                    }
                }
                function global:Invoke-UltixStep {
                    param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                    & $Action
                }

                & ([scriptblock]::Create($WorkerCode)) $OutFile
            }

        return [PSCustomObject]@{
            Iso     = $isoExp
            Capture = $capture
            Sync    = $syncExp
        }
    }

    $expDoh  = & $runExportMock "Quad9 (9.9.9.9)" $true "2620:fe::fe"
    $resExp1 = Get-UltixTaskResult -Output $expDoh.Iso.Output -MarkerProperty "UltixExportResult"
    $json1   = if (-not [string]::IsNullOrWhiteSpace($expDoh.Capture.Json)) { $expDoh.Capture.Json | ConvertFrom-Json } else { $null }

    $expSchemaOk = (-not $expDoh.Iso.HadErrors) -and ($null -ne $resExp1) -and ($null -ne $json1) -and
                   ($json1.SchemaVersion -eq "WinUltix_Snapshot_v1") -and ($json1.AppVersion -eq $appVersion) -and
                   ($resExp1.RegCount -eq 1) -and ($resExp1.PwrCount -eq 1) -and ($resExp1.UsbCount -eq 1) -and
                   ($resExp1.SvcCount -eq 1) -and ($resExp1.AffCount -eq 1) -and ($resExp1.HwCount -eq 3) -and
                   (@($json1.RegistryTweaks) -contains "Reg: AppliedOne") -and
                   (@($json1.PowerDisplayTweaks).Count -eq 1) -and ($json1.PowerDisplayTweaks[0] -eq "Disable Hibernation") -and
                   (@($json1.UsbSecurityLocks) -contains "USBSTOR") -and
                   (@($json1.DisabledServices).Count -eq 1) -and ($json1.DisabledServices[0] -eq "MockSvcExisting") -and
                   (@($json1.DisabledTasks).Count -eq 1) -and ($json1.DisabledTasks[0] -eq "MockTelemetryGroup") -and
                   ($json1.StartMenuClean -eq $true) -and ($expDoh.Sync.Progress -eq 100)
    Assert-UltixTest -Name "Export-WinUltixProfile serializes WinUltix_Snapshot_v1, strips PowerDisplay suffix, filters absent services & counts HW locks" `
        -Condition $expSchemaOk `
        -Detail $(if ($expDoh.Iso.HadErrors) { $expDoh.Iso.Errors -join "; " } elseif ($null -ne $resExp1) { "Reg=$($resExp1.RegCount), Pwr=$($resExp1.PwrCount), Svc=$($resExp1.SvcCount), Hw=$($resExp1.HwCount)" } else { "No result" })

    $expDhcp = & $runExportMock "Default (DHCP)" $false ""
    $json2   = if (-not [string]::IsNullOrWhiteSpace($expDhcp.Capture.Json)) { $expDhcp.Capture.Json | ConvertFrom-Json } else { $null }
    $dnsExportOk = (-not $expDhcp.Iso.HadErrors) -and ($null -ne $json1) -and ($null -ne $json2) -and
                   ($null -ne $json1.DnsProfile) -and ($json1.DnsProfile.Provider -eq "Quad9 (9.9.9.9)") -and
                   ($json1.DnsProfile.EnableDoH -eq $true) -and ($json1.DnsProfile.EnableIPv6 -eq $true) -and
                   ($null -eq $json2.DnsProfile)
    Assert-UltixTest -Name "Export-WinUltixProfile captures static DoH/IPv6 DnsProfile and emits null for Default (DHCP)" `
        -Condition $dnsExportOk
} catch [System.OperationCanceledException] {
    # FailFast already recorded the failure
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 03_CoreProfiles" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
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
