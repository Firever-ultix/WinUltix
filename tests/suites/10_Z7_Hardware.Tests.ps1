# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 10: Z7 HARDWARE FAMILY CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z7_Hardware.ps1, Z7A_PreFlight.ps1, Z7B_Diagnostics.ps1,
#         Z7C_BusNetwork.ps1, Z7D_UsbClassifier.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero Registry/File/SCM/BCD/PnP/NIC/Timer Mutations
# ==========================================

[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [switch]$EmitJsonResult,
    [switch]$FailFast
)

Set-StrictMode -Version Latest

$harnessPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath "TestHarness.ps1"
. $harnessPath

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Initialize-UltixTestSuite -Name "10_Z7_Hardware" -Tier "Mock" -FailFast:$FailFast

function Get-Z7AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z7CmdParamValueAst {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.CommandAst]$CmdAst,
        [Parameter(Mandatory=$true)][string]$ParamName
    )
    $elems = $CmdAst.CommandElements
    for ($i = 1; $i -lt $elems.Count; $i++) {
        $el = $elems[$i]
        if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -ieq $ParamName) {
            if ($null -ne $el.Argument) { return $el.Argument }
            if (($i + 1) -lt $elems.Count) { return $elems[$i + 1] }
        }
    }
    return $null
}

function Test-Z7PatternInFinally {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$ScopeAst,
        [Parameter(Mandatory=$true)][string]$Pattern
    )
    $tries = @($ScopeAst.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.TryStatementAst] -and
        $null -ne $n.Finally -and
        ($n.Finally.Extent.Text -match $Pattern)
    }, $true))
    return ($tries.Count -ge 1)
}

try {
    $root   = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $modDir = Join-Path -Path $root -ChildPath "src\Modules"

    $z7Paths = [ordered]@{
        Z7  = Join-Path -Path $modDir -ChildPath "Z7_Hardware.ps1"
        Z7A = Join-Path -Path $modDir -ChildPath "Z7A_PreFlight.ps1"
        Z7B = Join-Path -Path $modDir -ChildPath "Z7B_Diagnostics.ps1"
        Z7C = Join-Path -Path $modDir -ChildPath "Z7C_BusNetwork.ps1"
        Z7D = Join-Path -Path $modDir -ChildPath "Z7D_UsbClassifier.ps1"
    }

    $z7Raw = @{}
    $z7Ast = @{}
    foreach ($k in $z7Paths.Keys) {
        $raw = [System.IO.File]::ReadAllText($z7Paths[$k], [System.Text.UTF8Encoding]::new($false))
        $z7Raw[$k] = $raw
        $z7Ast[$k] = (Test-UltixAstString -Content $raw).Ast
    }

    # ------------------------------------------
    # 1. STATIC DOMAIN CONTRACTS (Z7 FAMILY)
    # ------------------------------------------

    # 1a. -Module tagging across Z7_Hardware, Z7A_PreFlight, Z7B_Diagnostics & Z7C_BusNetwork
    $trackedMutators = @(
        "Write-UltixExpertCommand",
        "Write-UltixExpertResult",
        "Set-UltixRegValue",
        "Remove-UltixRegItem",
        "New-UltixRegKey",
        "Invoke-UltixExe",
        "Invoke-UltixStep",
        "Set-ProtectedServiceStart",
        "Stop-UltixService",
        "Stop-UltixProcess",
        "Set-UltixMemoryCompression"
    )

    $moduleTagSpecs = @(
        @{ Key = "Z7";  Expected = "Z7_Hardware";   DelegateFn = "Set-UltixMemoryCompression"; MinCalls = 20 }
        @{ Key = "Z7A"; Expected = "Z7A_PreFlight"; DelegateFn = "";                           MinCalls = 1  }
        @{ Key = "Z7B"; Expected = "Z7B_Diag";      DelegateFn = "";                           MinCalls = 1  }
        @{ Key = "Z7C"; Expected = "Z7C_BusNet";    DelegateFn = "";                           MinCalls = 30 }
    )

    $badModTags  = [System.Collections.Generic.List[string]]::new()
    $totalTagged = 0
    $mmDefModOk  = $false

    $fnMmHelper = Get-Z7AstFunction -RootAst $z7Ast["Z7"] -Name "Set-UltixMemoryCompression"
    if ($null -ne $fnMmHelper -and $null -ne $fnMmHelper.Body.ParamBlock) {
        $mParam = @($fnMmHelper.Body.ParamBlock.Parameters | Where-Object -FilterScript { $_.Name.VariablePath.UserPath -eq "Module" }) | Select-Object -First 1
        if ($null -ne $mParam -and $null -ne $mParam.DefaultValue -and $mParam.DefaultValue.Extent.Text.Trim("'", '"') -eq "Z7_Hardware") {
            $mmDefModOk = $true
        }
    }

    foreach ($spec in $moduleTagSpecs) {
        $fAst  = $z7Ast[$spec.Key]
        $delFn = if (-not [string]::IsNullOrEmpty($spec.DelegateFn)) { Get-Z7AstFunction -RootAst $fAst -Name $spec.DelegateFn } else { $null }
        $calls = @($fAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and ($trackedMutators -contains $n.GetCommandName())
        }, $true))

        $totalTagged += $calls.Count
        if ($calls.Count -lt $spec.MinCalls) {
            [void]$badModTags.Add("$($spec.Key): expected >=$($spec.MinCalls) calls, found $($calls.Count)")
        }

        foreach ($mc in $calls) {
            $inDel = ($null -ne $delFn) -and
                     ($mc.Extent.StartOffset -ge $delFn.Extent.StartOffset) -and
                     ($mc.Extent.EndOffset -le $delFn.Extent.EndOffset)
            $mValAst = Get-Z7CmdParamValueAst -CmdAst $mc -ParamName "Module"
            $mValTxt = if ($null -ne $mValAst) { $mValAst.Extent.Text.Trim("'", '"') } else { "<missing>" }
            if ($inDel -and $mValTxt -eq '$Module') { continue }
            if ($mValTxt -ne $spec.Expected) {
                [void]$badModTags.Add("$($spec.Key):L$($mc.Extent.StartLineNumber):$($mc.GetCommandName())(-Module $mValTxt != $($spec.Expected))")
            }
        }
    }

    Assert-UltixTest -Name "[Static 1a] Z7 family mutators/streamers tag -Module correctly (Z7_Hardware / Z7A_PreFlight / Z7B_Diag / Z7C_BusNet)" `
        -Condition ($mmDefModOk -and ($badModTags.Count -eq 0)) `
        -Detail $(if ($badModTags.Count -eq 0) { "Verified $totalTagged calls across 4 modules (Set-UltixMemoryCompression default=$mmDefModOk)" } else { $badModTags -join "; " })

    # 1b. Deterministic .Dispose() / FinalReleaseComObject / Stop() in finally blocks & $tab.Add_Disposed
    $fnAffState   = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Get-HardwareState_Affinity"
    $fnSetAff     = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Set-AppAffinity"
    $fnRemAff     = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Remove-AppAffinity"
    $fnTimerState = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Get-HardwareState_Timer"
    $fnTimerModal = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Show-TimerModal"
    $fnExportSnap = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Export-UltixHardwareSnapshot"
    $fnInitZ7     = Get-Z7AstFunction -RootAst $z7Ast["Z7"]  -Name "Initialize-Z7UI"
    $fnPreFlight  = Get-Z7AstFunction -RootAst $z7Ast["Z7A"] -Name "New-PreFlightShortcut"
    $fnWheaState  = Get-Z7AstFunction -RootAst $z7Ast["Z7B"] -Name "Get-HardwareState_WHEA"
    $fnUsbMap     = Get-Z7AstFunction -RootAst $z7Ast["Z7B"] -Name "Get-UsbTopologyMap"
    $fnIrqState   = Get-Z7AstFunction -RootAst $z7Ast["Z7C"] -Name "Get-HardwareState_IRQ"
    $fnPciSum     = Get-Z7AstFunction -RootAst $z7Ast["Z7C"] -Name "Get-UltixPciEndpointSummary"
    $fnMsiModal   = Get-Z7AstFunction -RootAst $z7Ast["Z7C"] -Name "Show-MsiModal"
    $fnUsbWalk    = Get-Z7AstFunction -RootAst $z7Ast["Z7D"] -Name "Get-UltixUsbPhysicalDevices"

    $dispIssues = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $fnAffState -or -not (Test-Z7PatternInFinally -ScopeAst $fnAffState -Pattern '\$p\.Dispose\(\)')) { [void]$dispIssues.Add("Get-HardwareState_Affinity:`$p.Dispose") }
    if ($null -eq $fnSetAff   -or -not (Test-Z7PatternInFinally -ScopeAst $fnSetAff   -Pattern '\$p\.Dispose\(\)')) { [void]$dispIssues.Add("Set-AppAffinity:`$p.Dispose") }
    if ($null -eq $fnRemAff   -or -not (Test-Z7PatternInFinally -ScopeAst $fnRemAff   -Pattern '\$p\.Dispose\(\)')) { [void]$dispIssues.Add("Remove-AppAffinity:`$p.Dispose") }
    if ($null -eq $fnTimerState -or -not (Test-Z7PatternInFinally -ScopeAst $fnTimerState -Pattern '\$sub\.Dispose\(\)')) { [void]$dispIssues.Add("Get-HardwareState_Timer:HPET `$sub.Dispose") }
    if ($null -eq $fnTimerModal -or -not (Test-Z7PatternInFinally -ScopeAst $fnTimerModal -Pattern '\$sub\.Dispose\(\)')) { [void]$dispIssues.Add("Show-TimerModal:HPET `$sub.Dispose") }
    if ($null -eq $fnTimerModal -or -not (Test-Z7PatternInFinally -ScopeAst $fnTimerModal -Pattern 'SetTimerResolution\(5000,\s*\$false\)')) { [void]$dispIssues.Add("Show-TimerModal:SetTimerResolution(5000,`$false)") }
    if ($null -eq $fnTimerModal -or -not (Test-Z7PatternInFinally -ScopeAst $fnTimerModal -Pattern '\$timerPoll\.Dispose\(\)')) { [void]$dispIssues.Add("Show-TimerModal:`$timerPoll.Dispose") }
    if ($null -eq $fnExportSnap -or -not (Test-Z7PatternInFinally -ScopeAst $fnExportSnap -Pattern '\$regObj\.Dispose\(\)')) { [void]$dispIssues.Add("Export-UltixHardwareSnapshot:`$regObj.Dispose") }
    if ($null -eq $fnPreFlight -or -not (Test-Z7PatternInFinally -ScopeAst $fnPreFlight -Pattern 'FinalReleaseComObject\(\$Shortcut\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnPreFlight -Pattern 'FinalReleaseComObject\(\$WshShell\)')) {
        [void]$dispIssues.Add("New-PreFlightShortcut:FinalReleaseComObject")
    }
    if ($null -eq $fnWheaState -or -not (Test-Z7PatternInFinally -ScopeAst $fnWheaState -Pattern '\$cpuRegRoot\.Dispose\(\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnWheaState -Pattern '\$lpSub\.Dispose\(\)')) {
        [void]$dispIssues.Add("Get-HardwareState_WHEA:regKey.Dispose")
    }
    if ($null -eq $fnUsbMap -or -not (Test-Z7PatternInFinally -ScopeAst $fnUsbMap -Pattern '\$pciRoot\.Dispose\(\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnUsbMap -Pattern '\$enumRoot\.Dispose\(\)')) {
        [void]$dispIssues.Add("Get-UsbTopologyMap:regKey.Dispose")
    }
    if ($null -eq $fnIrqState -or -not (Test-Z7PatternInFinally -ScopeAst $fnIrqState -Pattern '\$pciRoot\.Dispose\(\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnIrqState -Pattern '\$enumRoot\.Dispose\(\)')) {
        [void]$dispIssues.Add("Get-HardwareState_IRQ:regKey.Dispose")
    }
    if ($null -eq $fnPciSum -or -not (Test-Z7PatternInFinally -ScopeAst $fnPciSum -Pattern '\$enumRoot\.Dispose\(\)')) {
        [void]$dispIssues.Add("Get-UltixPciEndpointSummary:`$enumRoot.Dispose")
    }
    if ($null -eq $fnMsiModal -or -not (Test-Z7PatternInFinally -ScopeAst $fnMsiModal -Pattern '\[WinUltix\.DpcDriverProfiler\]::Stop\(\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnMsiModal -Pattern '\$dpcTimer\.Dispose\(\)')) {
        [void]$dispIssues.Add("Show-MsiModal:DpcDriverProfiler.Stop/`$dpcTimer.Dispose")
    }
    if ($null -eq $fnUsbWalk -or -not (Test-Z7PatternInFinally -ScopeAst $fnUsbWalk -Pattern '\$dKey\.Dispose\(\)') -or -not (Test-Z7PatternInFinally -ScopeAst $fnUsbWalk -Pattern '\$EnumRoot\.Dispose\(\)')) {
        [void]$dispIssues.Add("Get-UltixUsbPhysicalDevices:regKey.Dispose")
    }
    $z7TabDisposeOk = ($null -ne $fnInitZ7) -and
                      ($fnInitZ7.Extent.Text -match '\$tab\.Add_Disposed\(') -and
                      ($fnInitZ7.Extent.Text -match '\$ctx\.Timer\.Stop\(\)') -and
                      ($fnInitZ7.Extent.Text -match '\$ctx\.Timer\.Dispose\(\)') -and
                      ($fnInitZ7.Extent.Text -match 'foreach\s*\(\$f\s+in\s+\$ctx\.Fonts\)') -and
                      ($fnInitZ7.Extent.Text -match '\$f\.Dispose\(\)')
    if (-not $z7TabDisposeOk) { [void]$dispIssues.Add("Initialize-Z7UI:`$tab.Add_Disposed(Timer+Fonts)") }

    Assert-UltixTest -Name "[Static 1b] Deterministic .Dispose() / FinalReleaseComObject / Stop() in finally blocks & Initialize-Z7UI Add_Disposed" `
        -Condition ($dispIssues.Count -eq 0) `
        -Detail $(if ($dispIssues.Count -eq 0) { "All 16 handle/COM/ETW/Timer/Font lifecycle contracts verified" } else { $dispIssues -join " ; " })

    # 1c. Zero -ErrorAction SilentlyContinue on mutating cmdlets & zero unauthorized -WindowStyle Hidden in Z7A_PreFlight
    $mutatingCmdlets = @(
        "Enable-MMAgent",
        "Disable-MMAgent",
        "Set-NetOffloadGlobalSetting",
        "Set-NetAdapterAdvancedProperty",
        "Enable-NetAdapterRss",
        "Disable-NetAdapterRss",
        "Enable-NetAdapterRsc",
        "Disable-NetAdapterRsc",
        "Enable-NetAdapterLso",
        "Disable-NetAdapterLso",
        "Enable-NetAdapterChecksumOffload",
        "Disable-NetAdapterChecksumOffload",
        "Restart-NetAdapter"
    )

    $eaViolations = [System.Collections.Generic.List[string]]::new()
    $mutCmdCount  = 0
    foreach ($k in $z7Paths.Keys) {
        $mCalls = @($z7Ast[$k].FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and ($mutatingCmdlets -contains $n.GetCommandName())
        }, $true))
        foreach ($mc in $mCalls) {
            $mutCmdCount++
            $eaAst = Get-Z7CmdParamValueAst -CmdAst $mc -ParamName "ErrorAction"
            $eaVal = if ($null -ne $eaAst) { $eaAst.Extent.Text.Trim("'", '"') } else { "<missing>" }
            if ($eaVal -ine "Stop") {
                [void]$eaViolations.Add("${k}:L$($mc.Extent.StartLineNumber):$($mc.GetCommandName())(-ErrorAction $eaVal)")
            }
        }
    }
    $z7aHasHidden = ($z7Raw["Z7A"] -match '(?i)-WindowStyle\s+Hidden')

    Assert-UltixTest -Name "[Static 1c] Zero -ErrorAction SilentlyContinue on mutating cmdlets (all use -ErrorAction Stop) & zero -WindowStyle Hidden in Z7A" `
        -Condition (($mutCmdCount -ge 12) -and ($eaViolations.Count -eq 0) -and (-not $z7aHasHidden)) `
        -Detail $(if ($eaViolations.Count -eq 0 -and -not $z7aHasHidden) { "Verified $mutCmdCount mutating cmdlet calls (-ErrorAction Stop); Z7A Hidden=False" } else { "Violations=[$($eaViolations -join '; ')], Z7AHidden=$z7aHasHidden" })

    # 1d. Embedded $tsCmd CPPC failsafe payload in Set-UltixCPPCState (AST + 7-bit ASCII)
    $fnSetCppc = Get-Z7AstFunction -RootAst $z7Ast["Z7"] -Name "Set-UltixCPPCState"
    $tsCmdAst  = if ($null -ne $fnSetCppc) {
        $fnSetCppc.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "tsCmd"
        }, $true)
    } else { $null }

    $tsCmdOk  = $false
    $tsCmdDet = "Assignment not found"
    if ($null -ne $tsCmdAst -and $null -ne $tsCmdAst.Right -and $null -ne $tsCmdAst.Right.Expression) {
        $tsExpr     = $tsCmdAst.Right.Expression
        $tsRendered = if ($tsExpr -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
            $ExecutionContext.InvokeCommand.ExpandString($tsExpr.Value)
        } else {
            [string]$tsExpr.Value
        }
        $tsParsed = Test-UltixAstString -Content $tsRendered
        $tsAscii  = ($tsRendered -notmatch '[^\x00-\x7F]')
        $tsHasKey = ($tsRendered -match 'WinUltix_CPPC_Failsafe') -and ($tsRendered -match 'powercfg\.exe')
        $tsCmdOk  = $tsParsed.Success -and $tsAscii -and $tsHasKey
        $tsCmdDet = if ($tsCmdOk) { "Parsed cleanly ($($tsParsed.Tokens.Count) tokens), 7-bit ASCII pure" } else { "AST=$($tsParsed.ErrorSummary), ASCII=$tsAscii, Key=$tsHasKey" }
    }
    Assert-UltixTest -Name "[Static 1d] Embedded `$tsCmd (WinUltix_CPPC_Failsafe) in Set-UltixCPPCState passes PS 5.1 AST + 7-bit ASCII" `
        -Condition $tsCmdOk `
        -Detail $tsCmdDet

    # ------------------------------------------
    # LOAD Z7 MODULE FAMILY + TEST MOCK TYPES IN ISOLATED TEST PROCESS
    # ------------------------------------------
    Set-StrictMode -Off

    if ($null -eq ([System.Management.Automation.PSTypeName]'WinUltix.TestMockProcess').Type) {
        Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;

namespace WinUltix {
    public sealed class TestMockProcess : IDisposable {
        private IntPtr _affinity;
        private ProcessPriorityClass _priority;
        public int Id { get; private set; }
        public string ProcessName { get; private set; }
        public bool HasExited { get; set; }
        public bool ThrowOnGet { get; set; }
        public bool ThrowOnSet { get; set; }
        public bool IsDisposed { get; private set; }
        public IntPtr ActualAffinity { get { return _affinity; } }
        public ProcessPriorityClass ActualPriority { get { return _priority; } }

        public TestMockProcess(int id, string name, IntPtr affinity, ProcessPriorityClass priority) {
            Id = id;
            ProcessName = name;
            _affinity = affinity;
            _priority = priority;
        }

        public IntPtr ProcessorAffinity {
            get {
                if (ThrowOnGet) throw new UnauthorizedAccessException("Simulated affinity read denied");
                return _affinity;
            }
            set {
                if (ThrowOnSet) throw new UnauthorizedAccessException("Simulated affinity write denied");
                _affinity = value;
            }
        }

        public ProcessPriorityClass PriorityClass {
            get {
                if (ThrowOnGet) throw new UnauthorizedAccessException("Simulated priority read denied");
                return _priority;
            }
            set {
                if (ThrowOnSet) throw new UnauthorizedAccessException("Simulated priority write denied");
                _priority = value;
            }
        }

        public void Dispose() {
            IsDisposed = true;
        }
    }

    public sealed class TestMockRegItem : IDisposable {
        public string[] Property { get; private set; }
        public bool IsDisposed { get; private set; }

        public TestMockRegItem(string[] props) {
            Property = props ?? new string[0];
        }

        public void Dispose() {
            IsDisposed = true;
        }
    }

    public sealed class TestMockApicRegNode : IDisposable {
        private readonly Dictionary<string, TestMockApicRegNode> _subs;
        private readonly Dictionary<string, object> _vals;
        public bool IsDisposed { get; private set; }

        public TestMockApicRegNode(System.Collections.IDictionary subs, System.Collections.IDictionary vals) {
            _subs = new Dictionary<string, TestMockApicRegNode>(StringComparer.OrdinalIgnoreCase);
            _vals = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
            if (subs != null) {
                foreach (System.Collections.DictionaryEntry de in subs) {
                    if (de.Key != null && de.Value is TestMockApicRegNode) {
                        _subs[de.Key.ToString()] = (TestMockApicRegNode)de.Value;
                    }
                }
            }
            if (vals != null) {
                foreach (System.Collections.DictionaryEntry de in vals) {
                    if (de.Key != null) {
                        _vals[de.Key.ToString()] = de.Value;
                    }
                }
            }
        }

        public string[] GetSubKeyNames() {
            string[] keys = new string[_subs.Count];
            _subs.Keys.CopyTo(keys, 0);
            return keys;
        }

        public TestMockApicRegNode OpenSubKey(string name, bool writable) {
            TestMockApicRegNode child;
            return _subs.TryGetValue(name, out child) ? child : null;
        }

        public object GetValue(string name, object defaultValue) {
            object val;
            return _vals.TryGetValue(name, out val) ? val : defaultValue;
        }

        public void Dispose() {
            IsDisposed = true;
        }
    }

    public static class TestMockMsgBox {
        public static int CallCount;
        public static void Reset() {
            CallCount = 0;
        }
        public static System.Windows.Forms.DialogResult Show(params object[] args) {
            CallCount++;
            return System.Windows.Forms.DialogResult.OK;
        }
    }
}
'@
    }

    $loadOk  = $false
    $loadErr = ""
    try {
        foreach ($loadKey in @("Z7D", "Z7A", "Z7B", "Z7C", "Z7")) {
            . $z7Paths[$loadKey]
        }
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }

    Assert-UltixTest -Name "Loaded all 5 Z7 modules (Z7D, Z7A, Z7B, Z7C, Z7_Hardware) cleanly in isolated test process" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z7 behavioral tests after module load failure.")
    }

    # ------------------------------------------
    # 2. Z7_HARDWARE: BCD, TIMER & MMAGENT / NVME
    # ------------------------------------------

    # 2a. Get-UltixBcdTimerFlags (EN Yes/No, PL Tak/Nie + useplatformtick, non-zero exit)
    $isoBcd = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-UltixBcdTimerFlags") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                ExitCode = 0
                Lines    = @()
            }

            Set-Item -Path "Function:\global:bcdedit.exe" -Value {
                param([Parameter(ValueFromRemainingArguments=$true)]$Rest)
                $null = $Rest
                Set-Variable -Name "LASTEXITCODE" -Scope Global -Value ([int]$st.ExitCode)
                return $st.Lines
            } -Force

            # EN: disabledynamictick Yes, useplatformclock No
            $st.ExitCode = 0
            $st.Lines = @(
                "Windows Boot Loader",
                "identifier              {current}",
                "disabledynamictick      Yes",
                "useplatformclock        No"
            )
            $rEn1 = Get-UltixBcdTimerFlags
            $en1Ok = $rEn1.EnumOk -and $rEn1.DisableDynamicTick -and (-not $rEn1.UsePlatformClock) -and
                     $rEn1.Present.Contains("disabledynamictick") -and $rEn1.Present.Contains("useplatformclock") -and
                     (-not $rEn1.Present.Contains("useplatformtick"))

            # EN inverted: disabledynamictick No, useplatformclock Yes
            $st.ExitCode = 0
            $st.Lines = @(
                "identifier              {current}",
                "disabledynamictick      No",
                "useplatformclock        Yes"
            )
            $rEn2 = Get-UltixBcdTimerFlags
            $en2Ok = $rEn2.EnumOk -and (-not $rEn2.DisableDynamicTick) -and $rEn2.UsePlatformClock

            # PL localized: Tak / Nie + useplatformtick
            $st.ExitCode = 0
            $st.Lines = @(
                "identyfikator           {current}",
                "disabledynamictick      Tak",
                "useplatformclock        Nie",
                "useplatformtick         Tak"
            )
            $rPl = Get-UltixBcdTimerFlags
            $plOk = $rPl.EnumOk -and $rPl.DisableDynamicTick -and (-not $rPl.UsePlatformClock) -and
                    $rPl.Present.Contains("disabledynamictick") -and $rPl.Present.Contains("useplatformclock") -and
                    $rPl.Present.Contains("useplatformtick")

            # Non-zero exit code guard + empty output guard
            $st.ExitCode = 1
            $st.Lines = @("Access is denied.")
            $rErr = Get-UltixBcdTimerFlags
            $errOk = (-not $rErr.EnumOk) -and ($rErr.Present.Count -eq 0) -and (-not $rErr.DisableDynamicTick) -and (-not $rErr.UsePlatformClock)

            $st.ExitCode = 0
            $st.Lines = @()
            $rEmpty = Get-UltixBcdTimerFlags
            $emptyOk = (-not $rEmpty.EnumOk) -and ($rEmpty.Present.Count -eq 0)

            return [PSCustomObject]@{
                Ok     = ($en1Ok -and $en2Ok -and $plOk -and $errOk -and $emptyOk)
                Detail = "EN_YesNo=$en1Ok, EN_NoYes=$en2Ok, PL_TakNie+Tick=$plOk, NonZeroExit=$errOk, EmptyOut=$emptyOk"
            }
        }
    $bcdObj = if ($isoBcd.Output.Count -gt 0) { $isoBcd.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 Timer 2a] Get-UltixBcdTimerFlags: EN (Yes/No), PL (Tak/Nie + useplatformtick) & non-zero exit guard" `
        -Condition ((-not $isoBcd.HadErrors) -and ($null -ne $bcdObj) -and $bcdObj.Ok) `
        -Detail $(if ($isoBcd.HadErrors) { $isoBcd.Errors -join "; " } elseif ($null -ne $bcdObj) { $bcdObj.Detail } else { "No result" })

    # 2b. Invoke-ApplyTimerTweaks -PassThru (skip absent useplatformclock, bcdedit error, pnputil 0/3010/err/silent-lie, reboot gating)
    $isoTimer = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-ApplyTimerTweaks", "Get-UltixBcdTimerFlags") `
        -ScriptBlock {
            Set-StrictMode -Off

            $origDef = (Get-Command -Name "Invoke-ApplyTimerTweaks" -CommandType Function).Definition
            $pnpCall = '[WinUltix.PnpTree]::IsDeviceDisabled($data.Instance)'
            $virtDef = $origDef.Replace($pnpCall, '(Invoke-UltixMockIsDeviceDisabled -Instance $data.Instance)')
            if ($virtDef -eq $origDef) {
                throw "Failed to virtualize [WinUltix.PnpTree]::IsDeviceDisabled in Invoke-ApplyTimerTweaks."
            }
            Set-Item -Path "Function:\local:Invoke-ApplyTimerTweaks_Virtual" -Value ([scriptblock]::Create($virtDef)) -Force

            $st = @{
                BcdLines    = @()
                BcdEnumEc   = 0
                ExeExitMap  = @{}
                ExeCalls    = [System.Collections.Generic.List[string]]::new()
                Reboots     = [System.Collections.Generic.List[string]]::new()
                GuiLogs     = [System.Collections.Generic.List[string]]::new()
                PnpDisabled = $true
            }

            Set-Item -Path "Function:\global:Invoke-UltixMockIsDeviceDisabled" -Value {
                param([string]$Instance)
                $null = $Instance
                return [bool]$st.PnpDisabled
            } -Force
            Set-Item -Path "Function:\global:bcdedit.exe" -Value {
                param([Parameter(ValueFromRemainingArguments=$true)]$Rest)
                $null = $Rest
                Set-Variable -Name "LASTEXITCODE" -Scope Global -Value ([int]$st.BcdEnumEc)
                return $st.BcdLines
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $Module
                $key = "$FilePath $($Arguments -join ' ')"
                [void]$st.ExeCalls.Add($key)
                if ($st.ExeExitMap.ContainsKey($FilePath)) { return [int]$st.ExeExitMap[$FilePath] }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", $Value = $null, [string]$Type = "DWord", [string]$Module = "")
                $null = $Path, $Name, $Value, $Type, $Module
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$st.Reboots.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            $itemPlatOff = [PSCustomObject]@{
                UIDisplayName = "Disable Platform Clock (Force TSC)"
                ActionData    = @{ Type = "BCD"; Cmd = "useplatformclock no" }
            }
            $itemDynTick = [PSCustomObject]@{
                UIDisplayName = "Disable Dynamic Tick (Power Saving)"
                ActionData    = @{ Type = "BCD"; Cmd = "disabledynamictick yes" }
            }
            $itemHpet = [PSCustomObject]@{
                UIDisplayName = "Disable HPET (Device Manager)"
                ActionData    = @{ Type = "PNP"; Instance = "ACPI\PNP0103\0" }
            }

            # Case 1: useplatformclock absent -> skip bcdedit /deletevalue (no-op, zero error, zero reboot)
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.BcdEnumEc = 0; $st.BcdLines = @("identifier {current}", "disabledynamictick Yes"); $st.ExeExitMap = @{}
            $rSkip = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemPlatOff) -PassThru
            $c1Ok = ($rSkip.Applied -eq 0) -and ($rSkip.Failed -eq 0) -and ($st.ExeCalls.Count -eq 0) -and
                    ($st.Reboots.Count -eq 0) -and (($st.GuiLogs -join "`n") -match '\[SKIPPED\]')

            # Case 2: bcdedit /set non-zero -> error propagated, Failed=1, Applied=0, zero reboot
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.ExeExitMap = @{ "bcdedit.exe" = 1 }
            $rBcdErr = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemDynTick) -PassThru
            $c2Ok = ($rBcdErr.Applied -eq 0) -and ($rBcdErr.Failed -eq 1) -and ($st.Reboots.Count -eq 0) -and
                    (($st.GuiLogs -join "`n") -match '\[ERROR\].*bcdedit /set disabledynamictick yes failed \(Exit: 1\)')

            # Case 3: pnputil exit 0 + verified disabled -> Applied=1, RebootRequired("BCD/Timer")
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.ExeExitMap = @{ "pnputil.exe" = 0 }; $st.PnpDisabled = $true
            $rPnp0 = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemHpet) -PassThru
            $c3Ok = ($rPnp0.Applied -eq 1) -and ($rPnp0.Failed -eq 0) -and ($st.Reboots.Count -eq 1) -and ($st.Reboots[0] -eq "BCD/Timer")

            # Case 4: pnputil exit 0 + IsDeviceDisabled=$false -> silent lie caught (Failed=1, zero reboot)
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.ExeExitMap = @{ "pnputil.exe" = 0 }; $st.PnpDisabled = $false
            $rPnpLie = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemHpet) -PassThru
            $c4Ok = ($rPnpLie.Applied -eq 0) -and ($rPnpLie.Failed -eq 1) -and ($st.Reboots.Count -eq 0) -and
                    (($st.GuiLogs -join "`n") -match 'did not report disabled state')

            # Case 5: pnputil exit 3010 (reboot needed) -> Applied=1, Failed=0, RebootRequired("BCD/Timer") even if live IsDeviceDisabled=$false
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.ExeExitMap = @{ "pnputil.exe" = 3010 }; $st.PnpDisabled = $false
            $rPnp3010 = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemHpet) -PassThru
            $c5Ok = ($rPnp3010.Applied -eq 1) -and ($rPnp3010.Failed -eq 0) -and ($st.Reboots.Count -eq 1) -and ($st.Reboots[0] -eq "BCD/Timer")

            # Case 6: pnputil exit 5 -> Failed=1, Applied=0, zero reboot
            $st.ExeCalls.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $st.ExeExitMap = @{ "pnputil.exe" = 5 }
            $rPnpErr = Invoke-ApplyTimerTweaks_Virtual -SelectedItems @($itemHpet) -PassThru
            $c6Ok = ($rPnpErr.Applied -eq 0) -and ($rPnpErr.Failed -eq 1) -and ($st.Reboots.Count -eq 0)

            return [PSCustomObject]@{
                Ok     = ($c1Ok -and $c2Ok -and $c3Ok -and $c4Ok -and $c5Ok -and $c6Ok)
                Detail = "SkipAbsent=$c1Ok, BcdErr=$c2Ok, Pnp0=$c3Ok, PnpLie=$c4Ok, Pnp3010=$c5Ok, PnpErr=$c6Ok"
            }
        }
    $tmrObj = if ($isoTimer.Output.Count -gt 0) { $isoTimer.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 Timer 2b] Invoke-ApplyTimerTweaks -PassThru: no-op skip, bcdedit error, pnputil (0/lie/3010/err) & reboot gating" `
        -Condition ((-not $isoTimer.HadErrors) -and ($null -ne $tmrObj) -and $tmrObj.Ok) `
        -Detail $(if ($isoTimer.HadErrors) { $isoTimer.Errors -join "; " } elseif ($null -ne $tmrObj) { $tmrObj.Detail } else { "No result" })

    # 2c. Get-HardwareState_NVMe (SysMain Start=4 + $null Get-MMAgent -> SysMainDisabled/IsOptimized=$false vs Unavailable vs live state)
    $isoNvmeState = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-HardwareState_NVMe") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                SysMainStart = 4
                MmAgentObj   = $null
                DisableAspm  = 1
                IdlePower    = 0
            }

            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Path, $Name
                if ($LiteralPath -like '*\PCI\Parameters')             { return [PSCustomObject]@{ DisableASPM = $st.DisableAspm } }
                if ($LiteralPath -like '*\stornvme\Parameters\Device') { return [PSCustomObject]@{ IdlePowerMode = $st.IdlePower } }
                if ($LiteralPath -like '*\Services\SysMain')           { return [PSCustomObject]@{ Start = $st.SysMainStart } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-MMAgent" -Value {
                [CmdletBinding()]
                param()
                return $st.MmAgentObj
            } -Force

            # SysMain Start=4 + $null Get-MMAgent -> SysMainDisabled & IsOptimized=$false (never false Optimized)
            $st.SysMainStart = 4; $st.MmAgentObj = $null
            $r1  = @(Get-HardwareState_NVMe)
            $mm1 = $r1[2]
            $v1Ok = ($r1.Count -eq 3) -and $r1[0].IsOptimized -and $r1[1].IsOptimized -and
                    ($mm1.State -eq "SysMainDisabled") -and ($mm1.IsOptimized -eq $false)

            # SysMain Start=2 + $null Get-MMAgent -> Unavailable & IsOptimized=$false
            $st.SysMainStart = 2; $st.MmAgentObj = $null
            $r2  = @(Get-HardwareState_NVMe)
            $mm2 = $r2[2]
            $v2Ok = ($mm2.State -eq "Unavailable") -and ($mm2.IsOptimized -eq $false)

            # Live Get-MMAgent: MemoryCompression=$false -> Optimized, $true -> Unoptimized
            $st.SysMainStart = 2; $st.MmAgentObj = [PSCustomObject]@{ MemoryCompression = $false }
            $mm3 = @(Get-HardwareState_NVMe)[2]
            $st.MmAgentObj = [PSCustomObject]@{ MemoryCompression = $true }
            $mm4 = @(Get-HardwareState_NVMe)[2]
            $v3Ok = ($mm3.State -eq "Optimized") -and ($mm3.IsOptimized -eq $true) -and
                    ($mm4.State -eq "Unoptimized") -and ($mm4.IsOptimized -eq $false)

            return [PSCustomObject]@{
                Ok     = ($v1Ok -and $v2Ok -and $v3Ok)
                Detail = "SysMainDisabled=$v1Ok, Unavailable=$v2Ok, LiveStates=$v3Ok"
            }
        }
    $nsObj = if ($isoNvmeState.Output.Count -gt 0) { $isoNvmeState.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 NVMe 2c] Get-HardwareState_NVMe: SysMainDisabled (never false Optimized) vs Unavailable vs live MMAgent" `
        -Condition ((-not $isoNvmeState.HadErrors) -and ($null -ne $nsObj) -and $nsObj.Ok) `
        -Detail $(if ($isoNvmeState.HadErrors) { $isoNvmeState.Errors -join "; " } elseif ($null -ne $nsObj) { $nsObj.Detail } else { "No result" })

    # 2d. Set-UltixMemoryCompression (6a-6d) + Invoke-ApplyNVMeTweaks -PassThru
    $isoMm = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-UltixMemoryCompression", "Invoke-ApplyNVMeTweaks") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                SysMainStart  = 4
                MmEnabled     = $true
                MmNullOnQuery = $false
                MutateApplies = $true
                RelockThrows  = $false
                Calls         = [System.Collections.Generic.List[string]]::new()
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
            }

            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                return [PSCustomObject]@{ Start = $st.SysMainStart }
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [string]$Module = "")
                $null = $Module
                [void]$st.Calls.Add("SetStart:${ServiceName}:${StartValue}")
                if ($StartValue -eq 4 -and $st.RelockThrows) {
                    throw [System.UnauthorizedAccessException]::new("Simulated SCM Access Denied on Start=4")
                }
                $st.SysMainStart = $StartValue
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixService" -Value {
                param([string]$ServiceName, [switch]$IncludePerUserInstances, [switch]$PassThru, [string]$Module = "")
                $null = $IncludePerUserInstances, $Module
                [void]$st.Calls.Add("StopSvc:${ServiceName}")
                if ($PassThru.IsPresent) { return $true }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $Module
                if ($null -ne $Action) { & $Action }
                return $SuccessOutput
            } -Force
            Set-Item -Path "Function:\global:Get-MMAgent" -Value {
                [CmdletBinding()]
                param()
                [void]$st.Calls.Add("Get-MMAgent")
                if ($st.MmNullOnQuery) { return $null }
                return [PSCustomObject]@{ MemoryCompression = [bool]$st.MmEnabled }
            } -Force
            Set-Item -Path "Function:\global:Disable-MMAgent" -Value {
                [CmdletBinding()]
                param([switch]$MemoryCompression)
                $null = $MemoryCompression
                [void]$st.Calls.Add("Disable-MMAgent")
                if ($st.MutateApplies) { $st.MmEnabled = $false }
            } -Force
            Set-Item -Path "Function:\global:Enable-MMAgent" -Value {
                [CmdletBinding()]
                param([switch]$MemoryCompression)
                $null = $MemoryCompression
                [void]$st.Calls.Add("Enable-MMAgent")
                if ($st.MutateApplies) { $st.MmEnabled = $true }
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", $Value = $null, [string]$Type = "DWord", [string]$Module = "")
                $null = $Path, $Name, $Value, $Type, $Module
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$st.Calls.Add("Reboot:$Reason")
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            $nvmeMmItem = @([PSCustomObject]@{
                UIDisplayName = "System Memory Compression (MMAgent)"
                ActionData    = @{ Type = "MMAgent" }
            })

            # 6a: SysMain Start=4 -> unlock Start=3 -> Disable-MMAgent -> verify -> finally relock Start=4 BEFORE Stop-UltixService
            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 4; $st.MmEnabled = $true; $st.MmNullOnQuery = $false; $st.MutateApplies = $true; $st.RelockThrows = $false
            $r6a = Set-UltixMemoryCompression -Mode Disable -Module "Z7_Hardware"
            $iUnl = $st.Calls.IndexOf("SetStart:SysMain:3")
            $iDis = $st.Calls.IndexOf("Disable-MMAgent")
            $iVer = $st.Calls.IndexOf("Get-MMAgent")
            $iRel = $st.Calls.IndexOf("SetStart:SysMain:4")
            $iStp = $st.Calls.IndexOf("StopSvc:SysMain")
            $ok6a = $r6a.Success -and $r6a.WasSysMainUnlocked -and ($r6a.VerifiedState -eq "Disabled") -and
                    ($iUnl -ge 0) -and ($iDis -gt $iUnl) -and ($iVer -gt $iDis) -and ($iRel -gt $iVer) -and ($iStp -gt $iRel)

            # 6b: SysMain Start=2 -> zero unlock & zero relock
            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 2; $st.MmEnabled = $false; $st.MmNullOnQuery = $false; $st.MutateApplies = $true; $st.RelockThrows = $false
            $r6b = Set-UltixMemoryCompression -Mode Enable -Module "Z7_Hardware"
            $touchedSm6b = @($st.Calls | Where-Object -FilterScript { $_ -like '*SysMain*' }).Count
            $ok6b = $r6b.Success -and (-not $r6b.WasSysMainUnlocked) -and ($r6b.VerifiedState -eq "Enabled") -and ($touchedSm6b -eq 0)

            # 6c: Post-apply verification failure (wrong state AND $null) -> ActionError set + guaranteed finally relock Start=4 -> Stop
            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 4; $st.MmEnabled = $true; $st.MmNullOnQuery = $false; $st.MutateApplies = $false; $st.RelockThrows = $false
            $r6cWrong = Set-UltixMemoryCompression -Mode Disable -Module "Z7_Hardware"
            $iRel6c1  = $st.Calls.IndexOf("SetStart:SysMain:4")
            $iStp6c1  = $st.Calls.IndexOf("StopSvc:SysMain")

            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 4; $st.MmEnabled = $true; $st.MmNullOnQuery = $true; $st.MutateApplies = $true; $st.RelockThrows = $false
            $r6cNull  = Invoke-ApplyNVMeTweaks -SelectedItems $nvmeMmItem -PassThru
            $iRel6c2  = $st.Calls.IndexOf("SetStart:SysMain:4")
            $iStp6c2  = $st.Calls.IndexOf("StopSvc:SysMain")
            $ok6c = (-not $r6cWrong.Success) -and (-not [string]::IsNullOrEmpty($r6cWrong.ActionError)) -and
                    ($iRel6c1 -ge 0) -and ($iStp6c1 -gt $iRel6c1) -and
                    ($r6cNull.Applied -eq 0) -and ($r6cNull.Failed -eq 1) -and ($null -eq $r6cNull.MmVerified) -and
                    ($iRel6c2 -ge 0) -and ($iStp6c2 -gt $iRel6c2)

            # 6d: Relock throws in finally -> RelockError set (Success=$false) & Invoke-ApplyNVMeTweaks reports Failed=1 + [ERROR]
            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 4; $st.MmEnabled = $true; $st.MmNullOnQuery = $false; $st.MutateApplies = $true; $st.RelockThrows = $true
            $r6dDir = Set-UltixMemoryCompression -Mode Disable -Module "Z7_Hardware"

            $st.Calls.Clear(); $st.GuiLogs.Clear()
            $st.SysMainStart = 4; $st.MmEnabled = $true; $st.MmNullOnQuery = $false; $st.MutateApplies = $true; $st.RelockThrows = $true
            $r6dApply = Invoke-ApplyNVMeTweaks -SelectedItems $nvmeMmItem -PassThru
            $ok6d = (-not $r6dDir.Success) -and (-not [string]::IsNullOrEmpty($r6dDir.RelockError)) -and
                    ($r6dApply.Applied -eq 0) -and ($r6dApply.Failed -eq 1) -and
                    (($st.GuiLogs -join "`n") -match '\[ERROR\].*Failed to re-lock SysMain')

            return [PSCustomObject]@{
                Ok6a   = $ok6a; Ok6b = $ok6b; Ok6c = $ok6c; Ok6d = $ok6d
                Detail = "6a=$ok6a, 6b=$ok6b, 6c=$ok6c, 6d=$ok6d"
            }
        }
    $mmObj = if ($isoMm.Output.Count -gt 0) { $isoMm.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 NVMe 2d] Set-UltixMemoryCompression (6a-6d) & Invoke-ApplyNVMeTweaks -PassThru (unlock/verify/relock order & error propagation)" `
        -Condition ((-not $isoMm.HadErrors) -and ($null -ne $mmObj) -and $mmObj.Ok6a -and $mmObj.Ok6b -and $mmObj.Ok6c -and $mmObj.Ok6d) `
        -Detail $(if ($isoMm.HadErrors) { $isoMm.Errors -join "; " } elseif ($null -ne $mmObj) { $mmObj.Detail } else { "No result" })

    # ------------------------------------------
    # 3. Z7_HARDWARE: CPPC, QUANTUM, AFFINITY & HARDWARE SNAPSHOT
    # ------------------------------------------

    # 3a & 3b. Set-UltixCPPCState (Engage + Release)
    $isoCppc = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-UltixCPPCState") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                AcVals         = @{ EPP = 50; Demote = 40; Promote = 60 }
                BackupKey      = $null
                RegWrites      = [System.Collections.Generic.List[string]]::new()
                RegDeletes     = [System.Collections.Generic.List[string]]::new()
                PcfgCalls      = [System.Collections.Generic.List[string]]::new()
                GuiLogs        = [System.Collections.Generic.List[string]]::new()
                RegTaskThrows  = $false
                TaskRegistered = $false
                TaskExists     = $true
                TaskUnregCount = 0
                FailPcfgAtCall = 0
            }

            Set-Item -Path "Function:\global:Get-UltixPowerAcIndex" -Value {
                param([string]$SettingGuid, [string]$SubGroupGuid = "SUB_PROCESSOR", [switch]$IncludeHidden)
                $null = $SubGroupGuid, $IncludeHidden
                switch ($SettingGuid) {
                    "36687f9e-e3a5-4dbf-b1dc-15eb381c6863" { return $st.AcVals.EPP }
                    "4b92d758-5a24-4851-a470-815d78aee119" { return $st.AcVals.Demote }
                    "7b224883-b3cc-4d79-819f-8374152cbe7c" { return $st.AcVals.Promote }
                }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return ($null -ne $st.BackupKey)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                return $st.BackupKey
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", $Value = $null, [string]$Type = "DWord", [string]$Module = "")
                $null = $Path, $Type, $Module
                [void]$st.RegWrites.Add("${Name}=${Value}")
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "")
                $null = $Path, $IgnoreMissing, $Module
                [void]$st.RegDeletes.Add($Name)
            } -Force
            Set-Item -Path "Function:\global:New-ScheduledTaskAction" -Value {
                param([string]$Execute, [string]$Argument)
                return [PSCustomObject]@{ Execute = $Execute; Argument = $Argument }
            } -Force
            Set-Item -Path "Function:\global:New-ScheduledTaskTrigger" -Value {
                param([switch]$AtStartup, [switch]$AtLogon)
                return [PSCustomObject]@{ AtStartup = $AtStartup.IsPresent; AtLogon = $AtLogon.IsPresent }
            } -Force
            Set-Item -Path "Function:\global:New-ScheduledTaskPrincipal" -Value {
                param([string]$UserId, [string]$LogonType, [string]$RunLevel)
                return [PSCustomObject]@{ UserId = $UserId; LogonType = $LogonType; RunLevel = $RunLevel }
            } -Force
            Set-Item -Path "Function:\global:Register-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName, $Action, $Trigger, $Principal, [switch]$Force)
                $null = $TaskName, $Action, $Trigger, $Principal, $Force
                if ($st.RegTaskThrows) { throw [System.UnauthorizedAccessException]::new("Simulated Task Scheduler Access Denied") }
                $st.TaskRegistered = $true
            } -Force
            Set-Item -Path "Function:\global:Get-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName)
                $null = $TaskName
                if ($st.TaskExists) { return [PSCustomObject]@{ TaskName = "WinUltix_CPPC_Failsafe" } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Unregister-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName, [bool]$Confirm = $false)
                $null = $TaskName, $Confirm
                $st.TaskUnregCount++
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $Module
                if ($null -ne $Action) { & $Action }
                return $SuccessOutput
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $FilePath, $Module
                [void]$st.PcfgCalls.Add($Arguments -join " ")
                if ($st.FailPcfgAtCall -gt 0 -and $st.PcfgCalls.Count -eq $st.FailPcfgAtCall) { return 5 }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            # Engage 1: Normal baseline (33/45/65) saved + failsafe armed + 7/7 powercfg calls
            $st.RegWrites.Clear(); $st.PcfgCalls.Clear(); $st.GuiLogs.Clear()
            $st.AcVals = @{ EPP = 33; Demote = 45; Promote = 65 }; $st.RegTaskThrows = $false; $st.TaskRegistered = $false; $st.FailPcfgAtCall = 0
            Set-UltixCPPCState -Mode Engage
            $eng1Ok = ($st.RegWrites -contains "EPP=33") -and ($st.RegWrites -contains "Demote=45") -and ($st.RegWrites -contains "Promote=65") -and
                      $st.TaskRegistered -and ($st.PcfgCalls.Count -eq 7) -and
                      ($st.PcfgCalls[6] -eq "/setactive SCHEME_CURRENT")

            # Engage 2: Guard against overwriting baseline when already Engaged (0/100/100) or corrupted (0/0/0)
            $st.RegWrites.Clear(); $st.PcfgCalls.Clear()
            $st.AcVals = @{ EPP = 0; Demote = 100; Promote = 100 }
            Set-UltixCPPCState -Mode Engage
            $noOvEng = ($st.RegWrites.Count -eq 0) -and ($st.PcfgCalls.Count -eq 7)

            $st.RegWrites.Clear(); $st.PcfgCalls.Clear()
            $st.AcVals = @{ EPP = 0; Demote = 0; Promote = 0 }
            Set-UltixCPPCState -Mode Engage
            $noOvZero = ($st.RegWrites.Count -eq 0) -and ($st.PcfgCalls.Count -eq 7)

            # Engage 3: Register-ScheduledTask throws -> aborts with ZERO powercfg calls
            $st.RegWrites.Clear(); $st.PcfgCalls.Clear(); $st.GuiLogs.Clear()
            $st.AcVals = @{ EPP = 50; Demote = 40; Promote = 60 }; $st.RegTaskThrows = $true
            Set-UltixCPPCState -Mode Engage
            $abortOk = ($st.PcfgCalls.Count -eq 0) -and (($st.GuiLogs -join "`n") -match 'Aborting CPPC Engage for safety')

            # Release 1: Self-heal corrupted 0/0/0 backup -> deletes EPP/Demote/Promote & restores fallback 50/40/60, disarms task (7/7 == 0)
            $st.RegDeletes.Clear(); $st.PcfgCalls.Clear(); $st.GuiLogs.Clear()
            $st.BackupKey = [PSCustomObject]@{ EPP = 0; Demote = 0; Promote = 0 }
            $st.TaskExists = $true; $st.TaskUnregCount = 0; $st.FailPcfgAtCall = 0
            Set-UltixCPPCState -Mode Release
            $relHealOk = ($st.RegDeletes -contains "EPP") -and ($st.RegDeletes -contains "Demote") -and ($st.RegDeletes -contains "Promote") -and
                         ($st.PcfgCalls.Count -eq 7) -and
                         ($st.PcfgCalls[0] -like '*36687f9e-e3a5-4dbf-b1dc-15eb381c6863 50') -and
                         ($st.PcfgCalls[2] -like '*4b92d758-5a24-4851-a470-815d78aee119 40') -and
                         ($st.PcfgCalls[4] -like '*7b224883-b3cc-4d79-819f-8374152cbe7c 60') -and
                         ($st.TaskUnregCount -eq 1)

            # Release 2 (CRITICAL GUARD): ANY powercfg failure MUST NOT disarm WinUltix_CPPC_Failsafe
            $st.PcfgCalls.Clear(); $st.GuiLogs.Clear()
            $st.BackupKey = [PSCustomObject]@{ EPP = 33; Demote = 45; Promote = 65 }
            $st.TaskExists = $true; $st.TaskUnregCount = 0; $st.FailPcfgAtCall = 4
            Set-UltixCPPCState -Mode Release
            $relGuardOk = ($st.PcfgCalls.Count -eq 7) -and ($st.TaskUnregCount -eq 0) -and
                          (($st.GuiLogs -join "`n") -match 'WinUltix_CPPC_Failsafe left ARMED for safety')

            # Release 3: 7/7 == 0 when task already absent -> skips Unregister-ScheduledTask
            $st.PcfgCalls.Clear(); $st.GuiLogs.Clear()
            $st.TaskExists = $false; $st.TaskUnregCount = 0; $st.FailPcfgAtCall = 0
            Set-UltixCPPCState -Mode Release
            $relAbsentOk = ($st.PcfgCalls.Count -eq 7) -and ($st.TaskUnregCount -eq 0) -and
                           (($st.GuiLogs -join "`n") -match 'Failsafe already inactive')

            return [PSCustomObject]@{
                EngageOk  = ($eng1Ok -and $noOvEng -and $noOvZero -and $abortOk)
                EngageDet = "Normal=$eng1Ok, Guard0_100_100=$noOvEng, Guard0_0_0=$noOvZero, AbortOnTaskErr=$abortOk"
                RelOk     = ($relHealOk -and $relGuardOk -and $relAbsentOk)
                RelDet    = "SelfHeal000=$relHealOk, CriticalFailsafeGuard=$relGuardOk, AbsentTaskSkip=$relAbsentOk"
            }
        }
    $cppcObj = if ($isoCppc.Output.Count -gt 0) { $isoCppc.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 CPPC 3a] Set-UltixCPPCState Engage: baseline archive guards (0/100/100 & 0/0/0), task-error abort & 7/7 powercfg" `
        -Condition ((-not $isoCppc.HadErrors) -and ($null -ne $cppcObj) -and $cppcObj.EngageOk) `
        -Detail $(if ($isoCppc.HadErrors) { $isoCppc.Errors -join "; " } elseif ($null -ne $cppcObj) { $cppcObj.EngageDet } else { "No result" })
    Assert-UltixTest -Name "[Z7 CPPC 3b] Set-UltixCPPCState Release: 0/0/0 self-heal (50/40/60), critical failsafe guard on powercfg error & absent-task skip" `
        -Condition ((-not $isoCppc.HadErrors) -and ($null -ne $cppcObj) -and $cppcObj.RelOk) `
        -Detail $(if ($null -ne $cppcObj) { $cppcObj.RelDet } else { "" })

    # 3c. Get-QuantumSchedulerInfo (0x26, 0x28, 0x2A, 0x16, 0x02 & $null -> 2)
    $isoQuantum = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-QuantumSchedulerInfo") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{ RawVal = $null }
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                if ($null -eq $st.RawVal) { return [PSCustomObject]@{} }
                return [PSCustomObject]@{ Win32PrioritySeparation = $st.RawVal }
            } -Force

            $cases = @(
                @{ In = 0x26;  Dec = 38; Hex = "0x26"; Mask = "10|01|10"; Len = "Short";      Var = "Variable";   Boost = "3:1" }
                @{ In = 0x28;  Dec = 40; Hex = "0x28"; Mask = "10|10|00"; Len = "Short";      Var = "Fixed";      Boost = "1:1" }
                @{ In = 0x2A;  Dec = 42; Hex = "0x2A"; Mask = "10|10|10"; Len = "Short";      Var = "Fixed";      Boost = "3:1" }
                @{ In = 0x16;  Dec = 22; Hex = "0x16"; Mask = "01|01|10"; Len = "Long";       Var = "Variable";   Boost = "3:1" }
                @{ In = 0x02;  Dec = 2;  Hex = "0x02"; Mask = "00|00|10"; Len = "OS Default"; Var = "OS Default"; Boost = "3:1" }
                @{ In = $null; Dec = 2;  Hex = "0x02"; Mask = "00|00|10"; Len = "OS Default"; Var = "OS Default"; Boost = "3:1" }
            )
            $bad = [System.Collections.Generic.List[string]]::new()
            foreach ($c in $cases) {
                $st.RawVal = $c.In
                $q = Get-QuantumSchedulerInfo
                $ok = ($q.DecimalValue -eq $c.Dec) -and ($q.HexValue -eq $c.Hex) -and ($q.BitMask -eq $c.Mask) -and
                      ($q.LengthDesc -like "*$($c.Len)*") -and ($q.VarDesc -like "*$($c.Var)*") -and ($q.BoostDesc -like "*$($c.Boost)*")
                if (-not $ok) {
                    [void]$bad.Add("In=$($c.In) -> $($q.HexValue)/$($q.BitMask)")
                }
            }
            return [PSCustomObject]@{
                Ok     = ($bad.Count -eq 0)
                Detail = $(if ($bad.Count -eq 0) { "All 6 quantum bitmasks decoded accurately" } else { $bad -join "; " })
            }
        }
    $qObj = if ($isoQuantum.Output.Count -gt 0) { $isoQuantum.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 Quantum 3c] Get-QuantumSchedulerInfo decodes 0x26, 0x28, 0x2A, 0x16, 0x02 & `$null -> 2 fallback" `
        -Condition ((-not $isoQuantum.HadErrors) -and ($null -ne $qObj) -and $qObj.Ok) `
        -Detail $(if ($isoQuantum.HadErrors) { $isoQuantum.Errors -join "; " } elseif ($null -ne $qObj) { $qObj.Detail } else { "No result" })

    # 3d. Set-AppAffinity / Remove-AppAffinity (Access Denied propagation, .Dispose() & -KeepConfig)
    $isoAff = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-AppAffinity", "Remove-AppAffinity") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Procs      = @()
                RegWrites  = [System.Collections.Generic.List[string]]::new()
                RegRemoves = [System.Collections.Generic.List[string]]::new()
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
            }

            Set-Item -Path "Function:\global:Get-CPUTopologyProfile" -Value {
                return [PSCustomObject]@{
                    IsSupported = $true
                    Mask        = [System.IntPtr]15
                    Label       = "AMD 8C Single-CCD"
                    CoreDesc    = "Cores 0-1 (Threads 0-3)"
                }
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $true
            } -Force
            Set-Item -Path "Function:\global:Get-Process" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $null = $Name
                return $st.Procs
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", $Value = $null, [string]$Type = "DWord", [string]$Module = "")
                $null = $Path, $Value, $Type, $Module
                [void]$st.RegWrites.Add($Name)
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "")
                $null = $Path, $IgnoreMissing, $Module
                [void]$st.RegRemoves.Add($Name)
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                if ($null -ne $Action) { return (& $Action) }
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            $appItem = @([PSCustomObject]@{
                IsDetected = $true
                ActionData = @{ ExeName = "Discord.exe"; ProcName = "Discord" }
            })

            # Set-AppAffinity: 1 unlocked + 1 Access Denied -> partial error logged, target locked, BOTH disposed
            $pOk   = [WinUltix.TestMockProcess]::new(1001, "Discord", [System.IntPtr]255, [System.Diagnostics.ProcessPriorityClass]::Normal)
            $pDeny = [WinUltix.TestMockProcess]::new(1002, "Discord", [System.IntPtr]255, [System.Diagnostics.ProcessPriorityClass]::Normal)
            $pDeny.ThrowOnSet = $true
            $st.Procs = @($pOk, $pDeny)
            $st.GuiLogs.Clear(); $st.RegWrites.Clear()
            Set-AppAffinity -SelectedItems $appItem -Execute $true
            $setPartLog = $st.GuiLogs -join "`n"
            $setPartOk  = ($pOk.ActualAffinity.ToInt64() -eq 15) -and
                          ($pOk.ActualPriority -eq [System.Diagnostics.ProcessPriorityClass]::BelowNormal) -and
                          $pOk.IsDisposed -and $pDeny.IsDisposed -and
                          ($setPartLog -match '\[ERROR\] Access denied: PID 1002') -and
                          ($setPartLog -match '\[ERROR\] Partial lock for Discord\.exe')

            # Set-AppAffinity: ALL Access Denied -> exception thrown by Invoke-UltixStep -> [ERROR] Failed to lock & disposed
            $pAllDeny = [WinUltix.TestMockProcess]::new(1003, "Discord", [System.IntPtr]255, [System.Diagnostics.ProcessPriorityClass]::Normal)
            $pAllDeny.ThrowOnSet = $true
            $st.Procs = @($pAllDeny)
            $st.GuiLogs.Clear()
            Set-AppAffinity -SelectedItems $appItem -Execute $true
            $setAllLog = $st.GuiLogs -join "`n"
            $setAllOk  = $pAllDeny.IsDisposed -and ($setAllLog -match '\[ERROR\] Failed to lock Discord\.exe: Access denied for all 1/1')

            # Remove-AppAffinity -KeepConfig $true -> does NOT remove registry entry, restores affinity, disposes handle
            $pLocked = [WinUltix.TestMockProcess]::new(1004, "Discord", [System.IntPtr]15, [System.Diagnostics.ProcessPriorityClass]::BelowNormal)
            $st.Procs = @($pLocked)
            $st.RegRemoves.Clear(); $st.GuiLogs.Clear()
            Remove-AppAffinity -SelectedItems $appItem -Execute $true -KeepConfig $true
            $remKeepOk = ($st.RegRemoves.Count -eq 0) -and $pLocked.IsDisposed -and
                         ($pLocked.ActualPriority -eq [System.Diagnostics.ProcessPriorityClass]::Normal) -and
                         ($pLocked.ActualAffinity.ToInt64() -ne 15)

            # Remove-AppAffinity -KeepConfig $false + Access Denied -> removes config, propagates error, disposes handle
            $pRemDeny = [WinUltix.TestMockProcess]::new(1005, "Discord", [System.IntPtr]15, [System.Diagnostics.ProcessPriorityClass]::BelowNormal)
            $pRemDeny.ThrowOnSet = $true
            $st.Procs = @($pRemDeny)
            $st.RegRemoves.Clear(); $st.GuiLogs.Clear()
            Remove-AppAffinity -SelectedItems $appItem -Execute $true -KeepConfig $false
            $remDenyLog = $st.GuiLogs -join "`n"
            $remDenyOk  = ($st.RegRemoves -contains "Discord.exe") -and $pRemDeny.IsDisposed -and
                          ($remDenyLog -match '\[\!\] Access denied restoring PID 1005') -and
                          ($remDenyLog -match '\[\!\] Failed to release CPU affinity for Discord\.exe')

            return [PSCustomObject]@{
                Ok     = ($setPartOk -and $setAllOk -and $remKeepOk -and $remDenyOk)
                Detail = "SetPartial=$setPartOk, SetAllDeny=$setAllOk, RemKeepCfg=$remKeepOk, RemDeny=$remDenyOk"
            }
        }
    $affObj = if ($isoAff.Output.Count -gt 0) { $isoAff.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 Affinity 3d] Set-AppAffinity / Remove-AppAffinity: Access Denied propagation, -KeepConfig & handle .Dispose()" `
        -Condition ((-not $isoAff.HadErrors) -and ($null -ne $affObj) -and $affObj.Ok) `
        -Detail $(if ($isoAff.HadErrors) { $isoAff.Errors -join "; " } elseif ($null -ne $affObj) { $affObj.Detail } else { "No result" })

    # 3e. Export-UltixHardwareSnapshot / Import-UltixHardwareSnapshot
    $isoSnap = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Export-UltixHardwareSnapshot", "Import-UltixHardwareSnapshot") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockRegObj = [WinUltix.TestMockRegItem]::new([string[]]@("Discord.exe", "Spotify.exe", "NonExeMeta"))
            $st = @{
                TopoSupported = $false
                SetAffCalls   = [System.Collections.Generic.List[string]]::new()
                CppcApplied   = [System.Collections.Generic.List[string]]::new()
                TimerApplied  = [System.Collections.Generic.List[string]]::new()
                NvmeApplied   = [System.Collections.Generic.List[string]]::new()
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                NetThrowRsc   = $true
            }

            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $true
            } -Force
            Set-Item -Path "Function:\global:Get-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $mockRegObj
            } -Force
            Set-Item -Path "Function:\global:Get-HardwareState_CPPC" -Value {
                return @(
                    [PSCustomObject]@{ IsDetected = $false; ActionData = @{ KeyId = "EPP" } }
                    [PSCustomObject]@{ IsDetected = $true;  ActionData = @{ KeyId = "Demote" } }
                )
            } -Force
            Set-Item -Path "Function:\global:Get-HardwareState_Timer" -Value {
                return @(
                    [PSCustomObject]@{ UIDisplayName = "Global Timer Resolution (Kernel Fix)"; IsOptimized = $true }
                    [PSCustomObject]@{ UIDisplayName = "Disable Dynamic Tick (Power Saving)";  IsOptimized = $false }
                )
            } -Force
            Set-Item -Path "Function:\global:Get-HardwareState_NVMe" -Value {
                return @(
                    [PSCustomObject]@{ UIDisplayName = "PCIe ASPM Global Bus Lock (DisableASPM)"; IsOptimized = $true }
                    [PSCustomObject]@{ UIDisplayName = "StorNVMe APST Driver Lock (IdlePowerMode)"; IsOptimized = $false }
                )
            } -Force
            Set-Item -Path "Function:\global:Get-NetOffloadGlobalSetting" -Value {
                [CmdletBinding()]
                param()
                return [PSCustomObject]@{ ReceiveSideScaling = "Enabled"; ReceiveSegmentCoalescing = "Disabled" }
            } -Force
            Set-Item -Path "Function:\global:Get-CPUTopologyProfile" -Value {
                return [PSCustomObject]@{ IsSupported = [bool]$st.TopoSupported; Mask = [System.IntPtr]15; Label = "Mock"; CoreDesc = "N/A" }
            } -Force
            Set-Item -Path "Function:\global:Set-AppAffinity" -Value {
                param([array]$SelectedItems, [bool]$Execute = $true)
                [void]$st.SetAffCalls.Add("Count=$($SelectedItems.Count):Execute=$Execute")
            } -Force
            Set-Item -Path "Function:\global:Invoke-ApplyCPPC" -Value {
                param([array]$SelectedItems)
                foreach ($x in $SelectedItems) { [void]$st.CppcApplied.Add([string]$x.ActionData.KeyId) }
            } -Force
            Set-Item -Path "Function:\global:Invoke-ApplyTimerTweaks" -Value {
                param([array]$SelectedItems)
                foreach ($x in $SelectedItems) { [void]$st.TimerApplied.Add([string]$x.UIDisplayName) }
            } -Force
            Set-Item -Path "Function:\global:Invoke-ApplyNVMeTweaks" -Value {
                param([array]$SelectedItems)
                foreach ($x in $SelectedItems) { [void]$st.NvmeApplied.Add([string]$x.UIDisplayName) }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                if ($null -ne $Action) { & $Action }
            } -Force
            Set-Item -Path "Function:\global:Set-NetOffloadGlobalSetting" -Value {
                [CmdletBinding()]
                param([string]$ReceiveSideScaling = "", [string]$ReceiveSegmentCoalescing = "")
                $null = $ReceiveSideScaling
                if ($st.NetThrowRsc -and $ReceiveSegmentCoalescing -eq "Disabled") {
                    throw [System.InvalidOperationException]::new("Simulated RSC NetOffload failure")
                }
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            # Export contract check + $regObj.Dispose()
            $exp     = Export-UltixHardwareSnapshot
            $expKeys = @($exp.Keys)
            $expOk   = ($expKeys.Count -eq 5) -and $mockRegObj.IsDisposed -and
                       ($exp.AffinityLasso.Count -eq 2) -and ($exp.AffinityLasso -notcontains "NonExeMeta") -and
                       ($exp.CPPCUnhidden.Count -eq 1) -and ($exp.CPPCUnhidden[0] -eq "EPP") -and
                       ($exp.TimerTweaks.Count -eq 1) -and ($exp.NVMeTweaks.Count -eq 1) -and
                       ($exp.GlobalNetwork.Count -eq 2)

            # Import on CPU <6C (IsSupported=$false) + Set-NetOffloadGlobalSetting failure propagation
            $profilePayload = [PSCustomObject]@{
                AffinityLasso = @("Discord.exe", "OBS64.exe")
                HardwareLocks = [PSCustomObject]@{
                    CPPCUnhidden  = @("EPP", "Demote")
                    TimerTweaks   = @("Global Timer Resolution (Kernel Fix)", "Disable Dynamic Tick (Power Saving)")
                    NVMeTweaks    = @("PCIe ASPM Global Bus Lock (DisableASPM)", "StorNVMe APST Driver Lock (IdlePowerMode)")
                    GlobalNetwork = @("[Global] TCP Receive-Side Scaling (RSS)", "[Global] TCP Recv Segment Coalescing (RSC)")
                }
            }
            $st.TopoSupported = $false; $st.NetThrowRsc = $true
            Import-UltixHardwareSnapshot -ProfileData $profilePayload
            $impLog = $st.GuiLogs -join "`n"
            $impOk  = ($st.SetAffCalls.Count -eq 1) -and ($st.SetAffCalls[0] -eq "Count=2:Execute=False") -and
                      ($st.CppcApplied.Count -eq 1) -and ($st.CppcApplied[0] -eq "Demote") -and
                      ($st.TimerApplied.Count -eq 1) -and ($st.TimerApplied[0] -eq "Disable Dynamic Tick (Power Saving)") -and
                      ($st.NvmeApplied.Count -eq 1) -and ($st.NvmeApplied[0] -eq "StorNVMe APST Driver Lock (IdlePowerMode)") -and
                      ($impLog -match 'CPU <6C: live locking skipped') -and
                      ($impLog -match '\[ERROR\] Failed to enforce Global TCP RSC') -and
                      ($impLog -match '\[ERROR\] Global TCP RSS/RSC offload profile completed with 1 error\(s\) \(1 applied\)')

            return [PSCustomObject]@{
                Ok     = ($expOk -and $impOk)
                Detail = "ExportContract+Dispose=$expOk, Import(<6C+NetErr)=$impOk"
            }
        }
    $snapObj = if ($isoSnap.Output.Count -gt 0) { $isoSnap.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7 Snapshot 3e] Export/Import-UltixHardwareSnapshot: 5-key contract, `$regObj.Dispose(), <6C Execute=`$false & NetOffload error reporting" `
        -Condition ((-not $isoSnap.HadErrors) -and ($null -ne $snapObj) -and $snapObj.Ok) `
        -Detail $(if ($isoSnap.HadErrors) { $isoSnap.Errors -join "; " } elseif ($null -ne $snapObj) { $snapObj.Detail } else { "No result" })

    # ------------------------------------------
    # 4. Z7A_PREFLIGHT: ISOLATED DRY-RUN OF PREFLIGHT.PS1 GENERATION
    # ------------------------------------------
    $isoPreFlight = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("New-PreFlightShortcut") `
        -ScriptBlock {
            Set-StrictMode -Off

            # Virtualize only the outer [System.Windows.Forms.MessageBox]::Show(...) AST calls, leaving $code here-string byte-for-byte untouched
            $origDef = (Get-Command -Name "New-PreFlightShortcut" -CommandType Function).Definition
            $toks    = $null
            $errs    = $null
            $pfAst   = [System.Management.Automation.Language.Parser]::ParseInput($origDef, [ref]$toks, [ref]$errs)
            $msgHits = @($pfAst.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
                $n.Static -and
                $n.Expression.Extent.Text -eq '[System.Windows.Forms.MessageBox]' -and
                $n.Member.Value -eq 'Show'
            }, $true) | Sort-Object -Property { $_.Extent.StartOffset } -Descending)

            if ($msgHits.Count -lt 3) {
                throw "Expected >=3 outer MessageBox::Show calls in New-PreFlightShortcut, found $($msgHits.Count)."
            }
            $virtDef = $origDef
            foreach ($mh in $msgHits) {
                $prefix  = $virtDef.Substring(0, $mh.Extent.StartOffset)
                $callTxt = $virtDef.Substring($mh.Extent.StartOffset, $mh.Extent.EndOffset - $mh.Extent.StartOffset)
                $suffix  = $virtDef.Substring($mh.Extent.EndOffset)
                $patched = $callTxt -replace '^\[System\.Windows\.Forms\.MessageBox\]::Show\(', '[WinUltix.TestMockMsgBox]::Show('
                $virtDef = $prefix + $patched + $suffix
            }
            Set-Item -Path "Function:\local:New-PreFlightShortcut_Virtual" -Value ([scriptblock]::Create($virtDef)) -Force

            $st = @{
                TopoSupported = $true
                CapturedCode  = ""
                SavedPath     = ""
                Shortcut      = $null
                ShortcutSaved = $false
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
            }
            Set-Item -Path "Function:\global:Get-CPUTopologyProfile" -Value {
                if ($st.TopoSupported) {
                    return [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]15; Label = "AMD 8C Single-CCD"; CoreDesc = "Cores 0-1 (Threads 0-3)" }
                }
                return [PSCustomObject]@{ IsSupported = $false; Mask = [System.IntPtr]15; Label = "Standard (<6C - Lasso Off)"; CoreDesc = "N/A" }
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $true
            } -Force
            Set-Item -Path "Function:\global:Get-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return [PSCustomObject]@{ Length = 4096 }
            } -Force
            Set-Item -Path "Function:\global:Set-Content" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string]$Value = "", [string]$Encoding = "")
                $null = $Path, $Encoding
                $st.SavedPath    = $LiteralPath
                $st.CapturedCode = $Value
            } -Force
            Set-Item -Path "Function:\global:New-Object" -Value {
                [CmdletBinding()]
                param([Parameter(Position=0)][string]$TypeName = "", [string]$ComObject = "", [object[]]$ArgumentList = @())
                if ($ComObject -ieq "WScript.Shell") {
                    $shellMock = [PSCustomObject]@{ StateRef = $st }
                    $shellMock | Add-Member -MemberType ScriptMethod -Name CreateShortcut -Value {
                        param([string]$LnkPath)
                        $sc = [PSCustomObject]@{
                            FullName     = $LnkPath
                            TargetPath   = ""
                            Arguments    = ""
                            WindowStyle  = 0
                            IconLocation = ""
                            StateRef     = $this.StateRef
                        }
                        $sc | Add-Member -MemberType ScriptMethod -Name Save -Value {
                            $this.StateRef.ShortcutSaved = $true
                        }
                        $this.StateRef.Shortcut = $sc
                        return $sc
                    }
                    return $shellMock
                }
                if ($ArgumentList.Count -gt 0) {
                    return (Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName -ArgumentList $ArgumentList)
                }
                return (Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName)
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                if ($null -ne $Action) { & $Action }
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            # Run 1: CPU IsSupported=$true
            [WinUltix.TestMockMsgBox]::Reset()
            $st.TopoSupported = $true; $st.CapturedCode = ""; $st.Shortcut = $null; $st.ShortcutSaved = $false
            New-PreFlightShortcut_Virtual
            $codeTrue = $st.CapturedCode
            $scTrue   = $st.Shortcut
            $saved1   = $st.ShortcutSaved

            # Run 2: CPU IsSupported=$false (<6C)
            $st.TopoSupported = $false; $st.CapturedCode = ""; $st.Shortcut = $null; $st.ShortcutSaved = $false
            New-PreFlightShortcut_Virtual
            $codeFalse = $st.CapturedCode
            $scFalse   = $st.Shortcut
            $saved2    = $st.ShortcutSaved

            return [PSCustomObject]@{
                CodeTrue    = $codeTrue
                CodeFalse   = $codeFalse
                WinStyle1   = if ($null -ne $scTrue)  { [int]$scTrue.WindowStyle }  else { -1 }
                WinStyle2   = if ($null -ne $scFalse) { [int]$scFalse.WindowStyle } else { -1 }
                Saved1      = $saved1
                Saved2      = $saved2
                MsgBoxCalls = [WinUltix.TestMockMsgBox]::CallCount
            }
        }

    $pfObj = if ($isoPreFlight.Output.Count -gt 0) { $isoPreFlight.Output[-1] } else { $null }
    $pfTrueParse  = if ($null -ne $pfObj -and -not [string]::IsNullOrEmpty($pfObj.CodeTrue))  { Test-UltixAstString -Content $pfObj.CodeTrue }  else { $null }
    $pfFalseParse = if ($null -ne $pfObj -and -not [string]::IsNullOrEmpty($pfObj.CodeFalse)) { Test-UltixAstString -Content $pfObj.CodeFalse } else { $null }

    $pfAstAsciiOk = (-not $isoPreFlight.HadErrors) -and ($null -ne $pfObj) -and
                    ($null -ne $pfTrueParse) -and $pfTrueParse.Success -and ($pfObj.CodeTrue -notmatch '[^\x00-\x7F]') -and
                    ($null -ne $pfFalseParse) -and $pfFalseParse.Success -and ($pfObj.CodeFalse -notmatch '[^\x00-\x7F]') -and
                    ($pfObj.CodeTrue -match '\$chkAff\.Checked\s*=\s*\$true') -and
                    ($pfObj.CodeFalse -match '\$chkAff\.Checked\s*=\s*\$false') -and
                    ($pfObj.CodeFalse -match '\$chkAff\.Enabled\s*=\s*\$false')

    $pfTsCmdOk = $false
    $pfOrderOk = $false
    $pfElevOk  = $false
    if ($pfAstAsciiOk) {
        $pfTsNode = $pfTrueParse.Ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "tsCmd"
        }, $true)
        if ($null -ne $pfTsNode -and $pfTsNode.Right.Expression -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
            $nestedTs     = $pfTsNode.Right.Expression.Value
            $nestedParsed = Test-UltixAstString -Content $nestedTs
            $pfTsCmdOk    = $nestedParsed.Success -and ($nestedTs -notmatch '[^\x00-\x7F]') -and
                            ($nestedTs -match 'WinUltix_CPPC_Failsafe') -and ($nestedTs -match 'powercfg\.exe')
        }

        $mAff  = [regex]::Match($pfObj.CodeTrue, '\$doAff\s*=\s*\$chkAff\.Checked')
        $mCppc = [regex]::Match($pfObj.CodeTrue, '\$doCppc\s*=\s*\$chkCPPC\.Checked')
        $mDisp = [regex]::Match($pfObj.CodeTrue, '\$frm\.Dispose\(\)')
        $pfOrderOk = $mAff.Success -and $mCppc.Success -and $mDisp.Success -and
                     ($mAff.Index -lt $mDisp.Index) -and ($mCppc.Index -lt $mDisp.Index)

        $pfElevOk = ($pfObj.CodeTrue -match '-Verb\s+RunAs\s+-WindowStyle\s+Minimized') -and
                    ($pfObj.CodeTrue -notmatch '(?i)-WindowStyle\s+Hidden') -and
                    ($pfObj.CodeFalse -notmatch '(?i)-WindowStyle\s+Hidden') -and
                    $pfObj.Saved1 -and $pfObj.Saved2 -and
                    ($pfObj.WinStyle1 -eq 7) -and ($pfObj.WinStyle2 -eq 7) -and
                    ($pfObj.MsgBoxCalls -eq 2)
    }

    Assert-UltixTest -Name "[Z7A PreFlight 4a] Dry-run PreFlight.ps1 (IsSupported=`$true/`$false): AST + 7-bit ASCII (outer + `$tsCmd), read-before-Dispose, Minimized & WindowStyle=7" `
        -Condition ($pfAstAsciiOk -and $pfTsCmdOk -and $pfOrderOk -and $pfElevOk) `
        -Detail $(if ($isoPreFlight.HadErrors) { $isoPreFlight.Errors -join "; " } else { "AstAscii=$pfAstAsciiOk, NestedTsCmd=$pfTsCmdOk, ReadBeforeDispose=$pfOrderOk, Elev+WinStyle7=$pfElevOk" })

    # ------------------------------------------
    # 5. Z7B_DIAGNOSTICS: DPC MONITOR & WHEA OC ERROR DECODER
    # ------------------------------------------

    # 5a. Get-KernelInterruptSnapshot (per-core math, HotThread, uint32 wrap-around, LP#63 & >64 safety)
    $isoDpc = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-KernelInterruptSnapshot") `
        -ScriptBlock {
            Set-StrictMode -Off

            $origDef = (Get-Command -Name "Get-KernelInterruptSnapshot" -CommandType Function).Definition
            $dpcCall = '[WinUltix.NtDll]::GetProcessorDpcCounts()'
            $virtDef = $origDef.Replace($dpcCall, '(Invoke-UltixMockGetDpcCounts)')
            if ($virtDef -eq $origDef) {
                throw "Failed to virtualize [WinUltix.NtDll]::GetProcessorDpcCounts in Get-KernelInterruptSnapshot."
            }
            Set-Item -Path "Function:\local:Get-KernelInterruptSnapshot_Virtual" -Value ([scriptblock]::Create($virtDef)) -Force

            $st = @{
                Counts = [uint32[]]@()
                Masks  = [int64[]]@()
            }

            Set-Item -Path "Function:\global:Invoke-UltixMockGetDpcCounts" -Value {
                return [uint32[]]$st.Counts
            } -Force
            Set-Item -Path "Function:\global:Get-UltixPhysicalCoreMasks" -Value {
                return [int64[]]$st.Masks
            } -Force

            # Scenario 1: 4-core SMT (8 LP), boot baseline + live 1s delta + 32-bit uint32 wrap-around
            $st.Masks  = [int64[]]@(0x03, 0x0C, 0x30, 0xC0)
            [uint32]$nearMax = [uint32]([uint32]::MaxValue - 9)
            $prevCounts = [uint32[]]@(100, 100, $nearMax, 200, 50, 50, 50, 50)
            # Deltas: LP0=+10, LP1=+10 (C0=20/100=20%), LP2=wrap(10+45=55, HotThread=2, 55%), LP3=+5 (C1=60%), LP4=+10, LP5=+0 (C2=10%), LP6=+5, LP7=+5 (C3=10%) => Total=100
            $st.Counts = [uint32[]]@(110, 110, 45, 205, 60, 50, 55, 55)

            $bootSnap = Get-KernelInterruptSnapshot_Virtual
            $liveSnap = Get-KernelInterruptSnapshot_Virtual -PreviousCounts $prevCounts

            $wrapOk = (-not $bootSnap.HasLiveDelta) -and $liveSnap.HasLiveDelta -and
                      ($liveSnap.DpcRatePerSec -eq 100) -and
                      ($liveSnap.Core0SharePct -eq 20.0) -and
                      ($liveSnap.HotThread -eq 2) -and
                      ($liveSnap.HotThreadPct -eq 55.0) -and
                      ($liveSnap.LiveCorePcts[0] -eq 20.0) -and
                      ($liveSnap.LiveCorePcts[1] -eq 60.0) -and
                      ($liveSnap.LiveCorePcts[2] -eq 10.0) -and
                      ($liveSnap.LiveCorePcts[3] -eq 10.0)

            # Scenario 2: 64-LP (32 cores) + LP#63 high-bit mask + LP#64 (>63 group boundary safety)
            $masks64 = New-Object int64[] 32
            for ($c = 0; $c -lt 31; $c++) {
                $masks64[$c] = ([int64]3 -shl ($c * 2))
            }
            $masks64[31] = ([int64]1 -shl 62) -bor [int64]::MinValue
            $st.Masks = $masks64

            $prev65 = New-Object uint32[] 65
            $curr65 = New-Object uint32[] 65
            $curr65[0]  = 20
            $curr65[63] = 70
            $curr65[64] = 10
            $st.Counts = $curr65

            $snap64 = Get-KernelInterruptSnapshot_Virtual -PreviousCounts $prev65
            $lp63Ok = $snap64.HasLiveDelta -and ($snap64.DpcRatePerSec -eq 100) -and
                      ($snap64.HotThread -eq 63) -and ($snap64.HotThreadPct -eq 70.0) -and
                      ($snap64.LiveCorePcts[0] -eq 20.0) -and ($snap64.LiveCorePcts[31] -eq 70.0)

            return [PSCustomObject]@{
                Ok     = ($wrapOk -and $lp63Ok)
                Detail = "PerCore+HotThread+Wrap32=$wrapOk, LP63+Group64Safe=$lp63Ok"
            }
        }
    $dpcObj = if ($isoDpc.Output.Count -gt 0) { $isoDpc.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7B DPC 5a] Get-KernelInterruptSnapshot: per-core shares, HotThread, uint32 wrap-around & LP#63/64 safety" `
        -Condition ((-not $isoDpc.HadErrors) -and ($null -ne $dpcObj) -and $dpcObj.Ok) `
        -Detail $(if ($isoDpc.HadErrors) { $isoDpc.Errors -join "; " } elseif ($null -ne $dpcObj) { $dpcObj.Detail } else { "No result" })

    # 5b. Get-HardwareState_WHEA (APIC->Core/LP# incl. LP#63 & >=64, XML dec/hex vs regex fallback, IDs 18/19/47/1/17, NoMatchingEventsFound vs throw)
    $isoWhea = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-HardwareState_WHEA") `
        -ScriptBlock {
            Set-StrictMode -Off

            $origDef  = (Get-Command -Name "Get-HardwareState_WHEA" -CommandType Function).Definition
            $regCall  = '[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("HARDWARE\DESCRIPTION\System\CentralProcessor", $false)'
            $virtDef  = $origDef.Replace($regCall, '(Get-UltixMockCpuRegRoot)')
            if ($virtDef -eq $origDef) {
                throw "Failed to virtualize CentralProcessor registry open in Get-HardwareState_WHEA."
            }
            Set-Item -Path "Function:\local:Get-HardwareState_WHEA_Virtual" -Value ([scriptblock]::Create($virtDef)) -Force

            $st = @{
                Mode       = "Events"
                Events     = @()
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
                LastRoot   = $null
                LastLeaves = @()
            }

            Set-Item -Path "Function:\global:Get-UltixPhysicalCoreMasks" -Value {
                $m = New-Object int64[] 32
                for ($c = 0; $c -lt 31; $c++) { $m[$c] = ([int64]3 -shl ($c * 2)) }
                $m[31] = ([int64]1 -shl 62) -bor [int64]::MinValue
                return $m
            } -Force
            Set-Item -Path "Function:\global:Get-UltixMockCpuRegRoot" -Value {
                $n2  = [WinUltix.TestMockApicRegNode]::new($null, @{ "~ApicId" = 10 })
                $n63 = [WinUltix.TestMockApicRegNode]::new($null, @{ "InitialApicId" = 126 })
                $n64 = [WinUltix.TestMockApicRegNode]::new($null, @{ "ApicId" = 128 })
                $subMap = [System.Collections.Generic.Dictionary[string, WinUltix.TestMockApicRegNode]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $subMap["2"]  = $n2
                $subMap["63"] = $n63
                $subMap["64"] = $n64
                $rootNode = [WinUltix.TestMockApicRegNode]::new($subMap, $null)
                $st.LastRoot   = $rootNode
                $st.LastLeaves = @($n2, $n63, $n64)
                return $rootNode
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Get-WinEvent" -Value {
                [CmdletBinding()]
                param([hashtable]$FilterHashtable, [int]$MaxEvents = 500)
                $null = $FilterHashtable, $MaxEvents
                if ($st.Mode -eq "NoEvents") {
                    $ex = [System.Exception]::new("Localized empty event log message (ID match only).")
                    $er = [System.Management.Automation.ErrorRecord]::new($ex, "NoMatchingEventsFound,Microsoft.PowerShell.Commands.GetWinEventCommand", [System.Management.Automation.ErrorCategory]::ObjectNotFound, $null)
                    throw $er
                }
                if ($st.Mode -eq "RealError") {
                    throw [System.UnauthorizedAccessException]::new("Simulated System Event Log Access Denied")
                }
                return $st.Events
            } -Force

            $newMockEvt = {
                param([int]$Id, [string]$Xml, [string]$Msg)
                $obj = [PSCustomObject]@{
                    Id          = $Id
                    Message     = $Msg
                    RawXml      = $Xml
                    TimeCreated = [DateTime]::new(2026, 12, 12, 12, 0, 0)
                }
                $obj | Add-Member -MemberType ScriptMethod -Name ToXml -Value { return $this.RawXml }
                return $obj
            }

            # Case 1: Full decode matrix (XML dec, XML hex -> LP#63, XML -> LP#64 fallback, broken XML -> regex fallback, IDs 18/19/47/1/17)
            $st.Mode = "Events"; $st.GuiLogs.Clear()
            $st.Events = @(
                (& $newMockEvt 18 '<Event><EventData><Data Name="APICId">10</Data></EventData></Event>' 'CPU core fault')
                (& $newMockEvt 19 '<Event><EventData><Data Name="ProcessorId">0x7E</Data></EventData></Event>' 'FCLK interconnect')
                (& $newMockEvt 47 '<Event><EventData><Data Name="APICId">128</Data></EventData></Event>' 'RAM ECC fault')
                (& $newMockEvt 1  '<Event><BrokenXml' 'PCIe link issue. APIC ID: 10 end')
                (& $newMockEvt 17 '<Event><EventData></EventData></Event>' 'PCIe corrected error')
            )
            $rows = @(Get-HardwareState_WHEA_Virtual)
            $regDisposed = $st.LastRoot.IsDisposed -and (@($st.LastLeaves | Where-Object -FilterScript { $_.IsDisposed }).Count -eq 3)

            $c1Ok = ($rows.Count -eq 5) -and $regDisposed -and
                    ($rows[0].ApicID -eq "10 (Core 1 / LP#2)") -and ($rows[0].ErrorType -match '^\[CPU\]') -and
                    ($rows[1].ApicID -eq "126 (Core 31 / LP#63)") -and ($rows[1].ErrorType -match '^\[IF/SoC\]') -and
                    ($rows[2].ApicID -eq "128 (LP#64)") -and ($rows[2].ErrorType -match '^\[RAM\]') -and
                    ($rows[3].ApicID -eq "10 (Core 1 / LP#2)") -and ($rows[3].ErrorType -match '^\[PCIe\]') -and
                    ($rows[4].ApicID -eq "N/A") -and ($rows[4].ErrorType -match '^\[PCIe\]') -and
                    (($st.GuiLogs -join "`n") -match '\[\!\] WHEA XML decode failed on 1 event\(s\); used message regex fallback')

            # Case 2: NoMatchingEventsFound -> empty array (no throw)
            $st.Mode = "NoEvents"
            $emptyRows = @(Get-HardwareState_WHEA_Virtual)
            $c2Ok = ($emptyRows.Count -eq 0)

            # Case 3: Real Get-WinEvent exception -> propagated
            $st.Mode = "RealError"
            $threwReal = $false
            try {
                [void](Get-HardwareState_WHEA_Virtual)
            } catch {
                if ($_.Exception.Message -match 'Simulated System Event Log Access Denied') { $threwReal = $true }
            }

            return [PSCustomObject]@{
                Ok     = ($c1Ok -and $c2Ok -and $threwReal)
                Detail = "Matrix+LP63+BrokenXml+Dispose=$c1Ok, NoMatchingEvents=$c2Ok, RealErrProp=$threwReal"
            }
        }
    $whObj = if ($isoWhea.Output.Count -gt 0) { $isoWhea.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7B WHEA 5b] Get-HardwareState_WHEA: APIC->Core/LP# (incl. LP#63 & >=64), XML dec/hex vs regex fallback, IDs 18/19/47/1/17 & error guards" `
        -Condition (($isoWhea.Errors.Count -eq 0) -and ($null -ne $whObj) -and $whObj.Ok) `
        -Detail $(if ($isoWhea.Errors.Count -gt 0) { $isoWhea.Errors -join "; " } elseif ($null -ne $whObj) { $whObj.Detail } else { "No result (HadErrors=$($isoWhea.HadErrors))" })

    # 5c. Clear-WHEALogs (exit 0 -> $true vs non-zero -> $false)
    $isoClearWhea = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Clear-WHEALogs") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{ Ec = 0; LastMod = ""; LastArgs = "" }
            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $st.LastMod  = $Module
                $st.LastArgs = "$FilePath $($Arguments -join ' ')"
                return [int]$st.Ec
            } -Force

            $st.Ec = 0
            $rTrue = Clear-WHEALogs
            $st.Ec = 5
            $rFalse = Clear-WHEALogs

            return [PSCustomObject]@{
                Ok     = ($rTrue -eq $true) -and ($rFalse -eq $false) -and ($st.LastMod -eq "Z7B_Diag") -and ($st.LastArgs -eq "wevtutil.exe cl System")
                Detail = "Exit0=$rTrue, Exit5=$rFalse, Mod=$($st.LastMod)"
            }
        }
    $cwObj = if ($isoClearWhea.Output.Count -gt 0) { $isoClearWhea.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7B WHEA 5c] Clear-WHEALogs returns `$true on wevtutil exit 0 and `$false on non-zero exit" `
        -Condition ((-not $isoClearWhea.HadErrors) -and ($null -ne $cwObj) -and $cwObj.Ok) `
        -Detail $(if ($isoClearWhea.HadErrors) { $isoClearWhea.Errors -join "; " } elseif ($null -ne $cwObj) { $cwObj.Detail } else { "No result" })

    # ------------------------------------------
    # 6. Z7C_BUSNETWORK: MSI/IRQ BACKUP ROLLBACK & NETWORK NDIS/WDF TUNER
    # ------------------------------------------

    # 6a. MSI apply & revert workers extracted directly from Show-MsiModal AST
    $applyWorkerAst = if ($null -ne $fnMsiModal) {
        $fnMsiModal.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "applyWorker"
        }, $true)
    } else { $null }
    $revertWorkerAst = if ($null -ne $fnMsiModal) {
        $fnMsiModal.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "revertWorker"
        }, $true)
    } else { $null }

    $msiApplySrc  = if ($null -ne $applyWorkerAst)  { $applyWorkerAst.Right.Extent.Text }  else { "" }
    $msiRevertSrc = if ($null -ne $revertWorkerAst) { $revertWorkerAst.Right.Extent.Text } else { "" }

    $isoMsi = Invoke-UltixIsolatedRunspace `
        -Variables @{ ApplySrc = $msiApplySrc; RevertSrc = $msiRevertSrc } `
        -ScriptBlock {
            Set-StrictMode -Off

            if ([string]::IsNullOrWhiteSpace($ApplySrc) -or [string]::IsNullOrWhiteSpace($RevertSrc)) {
                throw "Failed to extract `$applyWorker / `$revertWorker from Show-MsiModal AST."
            }
            $applySb  = [scriptblock]::Create(($ApplySrc.Trim().TrimStart('{').TrimEnd('}')))
            $revertSb = [scriptblock]::Create(($RevertSrc.Trim().TrimStart('{').TrimEnd('}')))

            $st = @{
                Reg         = @{}
                ThrowOnPath = ""
                Reboots     = [System.Collections.Generic.List[string]]::new()
                GuiLogs     = [System.Collections.Generic.List[string]]::new()
            }

            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $st.Reg.ContainsKey($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Name
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if (-not $st.Reg.ContainsKey($p)) { return $null }
                return [PSCustomObject]$st.Reg[$p]
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", [AllowEmptyString()][AllowEmptyCollection()]$Value = $null, [string]$Type = "DWord", [switch]$EscalateAcl, [string]$Module = "")
                $null = $Type, $EscalateAcl, $Module
                if (-not [string]::IsNullOrEmpty($st.ThrowOnPath) -and $Path -eq $st.ThrowOnPath) {
                    throw [System.UnauthorizedAccessException]::new("Simulated MSI write failure on $Path")
                }
                if (-not $st.Reg.ContainsKey($Path)) { $st.Reg[$Path] = @{} }
                $st.Reg[$Path][$Name] = $Value
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [switch]$EscalateAcl, [string]$Module = "")
                $null = $IgnoreMissing, $EscalateAcl, $Module
                if (-not $st.Reg.ContainsKey($Path)) { return }
                if ([string]::IsNullOrEmpty($Name)) {
                    [void]$st.Reg.Remove($Path)
                } else {
                    [void]$st.Reg[$Path].Remove($Name)
                }
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$st.Reboots.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force

            $bRoot   = "HKLM:\SOFTWARE\WinUltix\MSI_Backup"
            $gpuMsi  = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_10DE\0001\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            $gpuAff  = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_10DE\0001\Device Parameters\Interrupt Management\Affinity Policy"
            $nvmeMsi = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_144D\0001\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            $nvmeAff = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_144D\0001\Device Parameters\Interrupt Management\Affinity Policy"

            $gpuTarget = [PSCustomObject]@{
                RawDeviceName = "Mock GPU"
                DeviceRole    = "GPU"
                DevicePolicy  = $null
                MsiPath       = $gpuMsi
                AffinityPath  = $gpuAff
                SafeKey       = "GPU_KEY_1"
            }
            $nvmeTarget = [PSCustomObject]@{
                RawDeviceName = "Mock NVMe"
                DeviceRole    = "Storage"
                DevicePolicy  = 4
                MsiPath       = $nvmeMsi
                AffinityPath  = $nvmeAff
                SafeKey       = "NVME_KEY_1"
            }

            # Case 1: Newly created backup ($createdNewBackup=$true) MUST be rolled back atomically on MSI write failure
            $st.Reg = @{ $gpuMsi = @{ MSISupported = 0 } }
            $st.ThrowOnPath = $gpuMsi; $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $resRollback = & $applySb @($gpuTarget) "High (3)" "Pin" ([byte[]]@(0x0C))
            $c1Ok = ($resRollback.Changed -eq 0) -and ($resRollback.Failed -eq 1) -and
                    (-not $st.Reg.ContainsKey("$bRoot\GPU_KEY_1")) -and ($st.Reboots.Count -eq 0)

            # Case 2: Pre-existing factory backup ($createdNewBackup=$false) MUST be preserved on subsequent apply failure
            $st.Reg = @{
                $gpuMsi              = @{ MSISupported = 1 }
                "$bRoot\GPU_KEY_1"   = @{ DeviceName = "Mock GPU"; MSISupported = 0; AffinityKeyExisted = 0 }
            }
            $st.ThrowOnPath = $gpuMsi; $st.Reboots.Clear()
            $resPreserve = & $applySb @($gpuTarget) "High (3)" "Pin" ([byte[]]@(0x0C))
            $c2Ok = ($resPreserve.Changed -eq 0) -and ($resPreserve.Failed -eq 1) -and
                    $st.Reg.ContainsKey("$bRoot\GPU_KEY_1") -and ($st.Reg["$bRoot\GPU_KEY_1"]["MSISupported"] -eq 0)

            # Case 3: Storage protection (DevicePolicy=5 Spread preserved even in Pin mode) + GPU Pin apply + Revert round-trip
            $st.Reg = @{
                $gpuMsi  = @{ MSISupported = 0 }
                $nvmeMsi = @{ MSISupported = 1 }
                $nvmeAff = @{ DevicePolicy = 4; AssignmentSetOverride = [byte[]]@(0x03) }
            }
            $st.ThrowOnPath = ""; $st.Reboots.Clear(); $st.GuiLogs.Clear()
            $resApply = & $applySb @($gpuTarget, $nvmeTarget) "High (3)" "Pin" ([byte[]]@(0x0C))
            $c3ApplyOk = ($resApply.Changed -eq 2) -and ($resApply.Failed -eq 0) -and
                         ($st.Reg[$gpuMsi]["MSISupported"] -eq 1) -and
                         ($st.Reg[$gpuAff]["InterruptPriority"] -eq 3) -and
                         ($st.Reg[$gpuAff]["DevicePolicy"] -eq 4) -and
                         ($st.Reg[$gpuAff]["AssignmentSetOverride"][0] -eq 0x0C) -and
                         ($st.Reg[$nvmeAff]["DevicePolicy"] -eq 5) -and
                         (-not $st.Reg[$nvmeAff].ContainsKey("AssignmentSetOverride")) -and
                         ($st.Reboots -contains "MSI/IRQ")

            # Revert GPU (AffinityKeyExisted=0 -> deletes Affinity Policy & restores MSISupported=0, deletes backup)
            # Revert Storage WITHOUT backup -> restores MSI=1 + DevicePolicy=5 Spread
            [void]$st.Reg.Remove("$bRoot\NVME_KEY_1")
            $st.Reg[$nvmeAff]["DevicePolicy"] = 4
            $st.Reboots.Clear()
            $resRev = & $revertSb @($gpuTarget, $nvmeTarget)
            $c4RevOk = ($resRev.Reverted -eq 2) -and ($resRev.Failed -eq 0) -and
                       ($st.Reg[$gpuMsi]["MSISupported"] -eq 0) -and
                       (-not $st.Reg.ContainsKey($gpuAff)) -and
                       (-not $st.Reg.ContainsKey("$bRoot\GPU_KEY_1")) -and
                       ($st.Reg[$nvmeMsi]["MSISupported"] -eq 1) -and
                       ($st.Reg[$nvmeAff]["DevicePolicy"] -eq 5) -and
                       ($st.Reboots -contains "MSI/IRQ")

            return [PSCustomObject]@{
                Ok     = ($c1Ok -and $c2Ok -and $c3ApplyOk -and $c4RevOk)
                Detail = "RollbackNew=$c1Ok, PreserveOld=$c2Ok, StorageSpread+GpuPin=$c3ApplyOk, RevertRoundTrip=$c4RevOk"
            }
        }
    $msiObj = if ($isoMsi.Output.Count -gt 0) { $isoMsi.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7C MSI 6a] MSI apply/revert workers: atomic rollback of new backup, preserve existing backup, Storage Spread=5 guard & revert" `
        -Condition ((-not $isoMsi.HadErrors) -and ($null -ne $msiObj) -and $msiObj.Ok) `
        -Detail $(if ($isoMsi.HadErrors) { $isoMsi.Errors -join "; " } elseif ($null -ne $msiObj) { $msiObj.Detail } else { "No result" })

    # 6b. Get-HardwareState_Network (WDF vs NDIS Power bitmask -band 24, CSO 3-field RxTxEnabled, ValidRegistryValues & exact -eq *EEE)
    $isoNetScan = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-HardwareState_Network") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                WdfPath  = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_10EC&DEV_8126\0001\Device Parameters\WDF"
                NdisEnum = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_8086&DEV_15F3\0001"
                NdisCls  = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}\0002"
                NdisCaps = 280
            }

            Set-Item -Path "Function:\global:Get-NetOffloadGlobalSetting" -Value {
                [CmdletBinding()]
                param()
                return [PSCustomObject]@{ ReceiveSideScaling = "Enabled"; ReceiveSegmentCoalescing = "Enabled" }
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapter" -Value {
                [CmdletBinding()]
                param([switch]$Physical)
                $null = $Physical
                return @(
                    [PSCustomObject]@{ Name = "EthWDF";  Status = "Up"; InterfaceGuid = "{GUID-WDF}";  PnPDeviceID = "PCI\VEN_10EC&DEV_8126\0001" }
                    [PSCustomObject]@{ Name = "EthNDIS"; Status = "Up"; InterfaceGuid = "{GUID-NDIS}"; PnPDeviceID = "PCI\VEN_8086&DEV_15F3\0001" }
                )
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -eq $st.WdfPath -or $p -eq $st.NdisCls)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Path, $Name
                if ($LiteralPath -eq $st.WdfPath)  { return [PSCustomObject]@{ IdleInWorkingState = 0 } }
                if ($LiteralPath -eq $st.NdisEnum) { return [PSCustomObject]@{ Driver = "{4d36e972-e325-11ce-bfc1-08002be10318}\0002" } }
                if ($LiteralPath -eq $st.NdisCls)  { return [PSCustomObject]@{ PnPCapabilities = $st.NdisCaps } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterAdvancedProperty" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                if ($Name -eq "EthWDF") {
                    return @(
                        [PSCustomObject]@{ RegistryKeyword = "*EEE";        DisplayName = "Energy-Efficient Ethernet"; RegistryValue = @("0"); ValidRegistryValues = @("0", "1") }
                        [PSCustomObject]@{ RegistryKeyword = "AdvancedEEE"; DisplayName = "Advanced EEE";              RegistryValue = @("1"); ValidRegistryValues = @("0", "1") }
                        [PSCustomObject]@{ RegistryKeyword = "FooEEE";      DisplayName = "Wildcard Trap EEE";         RegistryValue = @("1"); ValidRegistryValues = @("0", "1") }
                        [PSCustomObject]@{ RegistryKeyword = "*FlowControl"; DisplayName = "Flow Control";             RegistryValue = @("2"); ValidRegistryValues = @("0", "1", "2") }
                        [PSCustomObject]@{ RegistryKeyword = "*JumboPacket"; DisplayName = "Jumbo Packet";             RegistryValue = @("4088"); ValidRegistryValues = @("4088", "9014") }
                    )
                }
                return @()
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterRss" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $null = $Name
                return [PSCustomObject]@{ Enabled = $true }
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterRsc" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $null = $Name
                return [PSCustomObject]@{ IPv4Enabled = $false }
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterLso" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $null = $Name
                return [PSCustomObject]@{ IPv4Enabled = $false }
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterChecksumOffload" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                if ($Name -eq "EthWDF") {
                    return [PSCustomObject]@{ IpIPv4Enabled = "RxTxEnabled"; TcpIPv4Enabled = "RxTxEnabled"; UdpIPv4Enabled = "RxTxEnabled" }
                }
                return [PSCustomObject]@{ IpIPv4Enabled = "RxTxEnabled"; TcpIPv4Enabled = "TxEnabled"; UdpIPv4Enabled = "RxTxEnabled" }
            } -Force

            # Run 1: NDIS PnPCapabilities = 280 (0x118 -> 280 -band 24 == 24 -> Optimized)
            $st.NdisCaps = 280
            $items1 = @(Get-HardwareState_Network)

            $pwrWdf  = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "Power" -and $_.ActionData.AdapterName -eq "EthWDF" }  | Select-Object -First 1
            $pwrNdis = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "Power" -and $_.ActionData.AdapterName -eq "EthNDIS" } | Select-Object -First 1
            $csoWdf  = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "CSO"   -and $_.ActionData.AdapterName -eq "EthWDF" }  | Select-Object -First 1
            $csoNdis = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "CSO"   -and $_.ActionData.AdapterName -eq "EthNDIS" } | Select-Object -First 1
            $ndEee   = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "NDIS"  -and $_.ActionData.Key -eq "*EEE" }            | Select-Object -First 1
            $ndAdv   = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "NDIS"  -and $_.ActionData.Key -eq "AdvancedEEE" }     | Select-Object -First 1
            $ndFlow  = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "NDIS"  -and $_.ActionData.Key -eq "*FlowControl" }    | Select-Object -First 1
            $ndJumbo = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "NDIS"  -and $_.ActionData.Key -eq "*JumboPacket" }    | Select-Object -First 1
            $ndTrap  = $items1 | Where-Object -FilterScript { $_.ActionData.Type -eq "NDIS"  -and $_.ActionData.Key -eq "FooEEE" }          | Select-Object -First 1

            # Run 2: NDIS PnPCapabilities = 16 (only 1 of 2 bits -> Unoptimized)
            $st.NdisCaps = 16
            $items2  = @(Get-HardwareState_Network)
            $pwrNdis2 = $items2 | Where-Object -FilterScript { $_.ActionData.Type -eq "Power" -and $_.ActionData.AdapterName -eq "EthNDIS" } | Select-Object -First 1

            $pwrOk  = ($null -ne $pwrWdf) -and ($pwrWdf.ActionData.PowerMode -eq "WDF") -and $pwrWdf.IsOptimized -and
                      ($null -ne $pwrNdis) -and ($pwrNdis.ActionData.PowerMode -eq "NDIS") -and $pwrNdis.IsOptimized -and
                      ($null -ne $pwrNdis2) -and (-not $pwrNdis2.IsOptimized)
            $csoOk  = ($null -ne $csoWdf) -and $csoWdf.IsOptimized -and ($null -ne $csoNdis) -and (-not $csoNdis.IsOptimized)
            $ndisOk = ($null -ne $ndEee) -and $ndEee.IsOptimized -and
                      ($null -ne $ndAdv) -and (-not $ndAdv.IsOptimized) -and
                      ($null -ne $ndFlow) -and ($ndFlow.ActionData.DefaultValue -eq "2") -and
                      ($null -eq $ndJumbo) -and ($null -eq $ndTrap)

            return [PSCustomObject]@{
                Ok     = ($pwrOk -and $csoOk -and $ndisOk)
                Detail = "PowerWdfVsNdis=$pwrOk, Cso3Field=$csoOk, NdisValidVals+ExactEEE=$ndisOk"
            }
        }
    $netScanObj = if ($isoNetScan.Output.Count -gt 0) { $isoNetScan.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7C Net 6b] Get-HardwareState_Network: WDF vs NDIS Power (-band 24), 3-field RxTxEnabled CSO, ValidRegistryValues & exact -eq *EEE" `
        -Condition ((-not $isoNetScan.HadErrors) -and ($null -ne $netScanObj) -and $netScanObj.Ok) `
        -Detail $(if ($isoNetScan.HadErrors) { $isoNetScan.Errors -join "; " } elseif ($null -ne $netScanObj) { $netScanObj.Detail } else { "No result" })

    # 6c. Start-NetworkOptimizationAsync (Apply + Revert: WDF vs NDIS Power + NIC Power reboot, TCP sentinels -1/4294967295, -IPv4 RSC/LSO, Restart dedup, fault isolation)
    $isoNetAsync = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Start-NetworkOptimizationAsync") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Reg          = @{}
                Calls        = [System.Collections.Generic.List[string]]::new()
                Restarts     = [System.Collections.Generic.List[string]]::new()
                Reboots      = [System.Collections.Generic.List[string]]::new()
                GuiLogs      = [System.Collections.Generic.List[string]]::new()
                RefreshCount = 0
                FailNdisKey  = ""
            }

            Set-Item -Path "Function:\global:Start-Sleep" -Value { param([int]$Seconds = 0, [int]$Milliseconds = 0) $null = $Seconds, $Milliseconds } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$st.Reboots.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Update-NetworkModalList" -Value {
                param($Modal, $ChkList, $LocalData, $ControlsToDisable, $NoteLabel)
                $null = $Modal, $ChkList, $LocalData, $ControlsToDisable, $NoteLabel
                $st.RefreshCount++
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $st.Reg.ContainsKey($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Name
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if (-not $st.Reg.ContainsKey($p)) { return $null }
                return [PSCustomObject]$st.Reg[$p]
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", [AllowEmptyString()][AllowEmptyCollection()]$Value = $null, [string]$Type = "DWord", [switch]$EscalateAcl, [string]$Module = "")
                $null = $Type, $Module
                if (-not $st.Reg.ContainsKey($Path)) { $st.Reg[$Path] = @{} }
                $st.Reg[$Path][$Name] = $Value
                [void]$st.Calls.Add("SetReg:${Name}=${Value}:Acl=$($EscalateAcl.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [switch]$EscalateAcl, [string]$Module = "")
                $null = $IgnoreMissing, $EscalateAcl, $Module
                if ($st.Reg.ContainsKey($Path)) {
                    if ([string]::IsNullOrEmpty($Name)) { [void]$st.Reg.Remove($Path) }
                    else { [void]$st.Reg[$Path].Remove($Name) }
                }
                [void]$st.Calls.Add("DelReg:${Path}\${Name}")
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                if ($null -ne $Action) { & $Action }
            } -Force
            Set-Item -Path "Function:\global:Set-NetOffloadGlobalSetting" -Value {
                [CmdletBinding()]
                param([string]$ReceiveSideScaling = "", [string]$ReceiveSegmentCoalescing = "")
                [void]$st.Calls.Add("GlobalNet:RSS=${ReceiveSideScaling}:RSC=${ReceiveSegmentCoalescing}")
            } -Force
            Set-Item -Path "Function:\global:Get-NetAdapterAdvancedProperty" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $null = $Name
                return @(
                    [PSCustomObject]@{ RegistryKeyword = "*EEE";        RegistryValue = @("1") }
                    [PSCustomObject]@{ RegistryKeyword = "*FlowControl"; RegistryValue = @("3") }
                )
            } -Force
            Set-Item -Path "Function:\global:Set-NetAdapterAdvancedProperty" -Value {
                [CmdletBinding()]
                param([Parameter(ValueFromPipeline=$true)]$InputObject, [string]$RegistryValue = "", [switch]$NoRestart)
                process {
                    $kw = if ($null -ne $InputObject) { [string]$InputObject.RegistryKeyword } else { "" }
                    if (-not [string]::IsNullOrEmpty($st.FailNdisKey) -and $kw -eq $st.FailNdisKey) {
                        throw [System.InvalidOperationException]::new("Simulated NDIS property write error on $kw")
                    }
                    [void]$st.Calls.Add("SetNdis:${kw}=${RegistryValue}:NoRestart=$($NoRestart.IsPresent)")
                }
            } -Force
            Set-Item -Path "Function:\global:Disable-NetAdapterRsc" -Value {
                [CmdletBinding()]
                param([string]$Name = "", [switch]$IPv4, [switch]$NoRestart)
                [void]$st.Calls.Add("DisRsc:${Name}:IPv4=$($IPv4.IsPresent):NoRestart=$($NoRestart.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Enable-NetAdapterRsc" -Value {
                [CmdletBinding()]
                param([string]$Name = "", [switch]$IPv4, [switch]$NoRestart)
                [void]$st.Calls.Add("EnRsc:${Name}:IPv4=$($IPv4.IsPresent):NoRestart=$($NoRestart.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Disable-NetAdapterLso" -Value {
                [CmdletBinding()]
                param([string]$Name = "", [switch]$IPv4, [switch]$NoRestart)
                [void]$st.Calls.Add("DisLso:${Name}:IPv4=$($IPv4.IsPresent):NoRestart=$($NoRestart.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Enable-NetAdapterLso" -Value {
                [CmdletBinding()]
                param([string]$Name = "", [switch]$IPv4, [switch]$NoRestart)
                [void]$st.Calls.Add("EnLso:${Name}:IPv4=$($IPv4.IsPresent):NoRestart=$($NoRestart.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Restart-NetAdapter" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                [void]$st.Restarts.Add($Name)
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [scriptblock]$OnError = $null, [object[]]$ControlsToDisable = @())
                $null = $OnError, $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $mockForm = New-Object System.Windows.Forms.Form
            $mockClb  = New-Object System.Windows.Forms.CheckedListBox
            $mockArr  = New-Object System.Collections.ArrayList
            try {
                $wdfReg  = "HKLM:\SYSTEM\CurrentControlSet\Enum\PCI\VEN_10EC\0\Device Parameters\WDF"
                $ndisReg = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{NET}\0001"
                $tcpPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\{G1}"
                $bKey1   = "HKLM:\SOFTWARE\WinUltix\Network_Backup\{G1}"

                $applyItems = @(
                    [PSCustomObject]@{ UIDisplayName = "[Global] RSC";          ActionData = @{ Type = "GlobalRSC" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] Power WDF";      ActionData = @{ Type = "Power"; PowerMode = "WDF";  AdapterName = "Eth1"; RegPath = $wdfReg;  InterfaceGuid = "{G1}" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] TCP";            ActionData = @{ Type = "TCP";   AdapterName = "Eth1"; InterfaceGuid = "{G1}" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] RSC";            ActionData = @{ Type = "RSC";   AdapterName = "Eth1" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] LSO";            ActionData = @{ Type = "LSO";   AdapterName = "Eth1" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] NDIS Fail";      ActionData = @{ Type = "NDIS";  AdapterName = "Eth1"; InterfaceGuid = "{G1}"; Key = "*FlowControl"; Value = "0"; DefaultValue = "3" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth2] Power NDIS";     ActionData = @{ Type = "Power"; PowerMode = "NDIS"; AdapterName = "Eth2"; RegPath = $ndisReg; InterfaceGuid = "{G2}" } }
                )

                # Apply with 1 fault-injected NDIS item -> isolates fault, deduplicates Restart-NetAdapter (Eth1 once + Eth2 once), sets NIC Power reboot
                $st.Reg = @{ $wdfReg = @{}; $ndisReg = @{ PnPCapabilities = 0 }; $tcpPath = @{} }
                $st.FailNdisKey = "*FlowControl"
                Start-NetworkOptimizationAsync -SelectedItems $applyItems -Mode "Apply" -Modal $mockForm -ChkList $mockClb -LocalData $mockArr
                $applyLog = $st.GuiLogs -join "`n"
                $applyOk  = ($st.Reg[$wdfReg]["IdleInWorkingState"] -eq 0) -and
                            ($st.Reg[$ndisReg]["PnPCapabilities"] -eq 24) -and
                            ($st.Reg[$tcpPath]["TCPNoDelay"] -eq 1) -and ($st.Reg[$tcpPath]["TcpAckFrequency"] -eq 1) -and
                            ($st.Calls -contains "DisRsc:Eth1:IPv4=True:NoRestart=True") -and
                            ($st.Calls -contains "DisLso:Eth1:IPv4=True:NoRestart=True") -and
                            ($st.Reboots -contains "NIC Power") -and
                            ($st.Restarts.Count -eq 2) -and ($st.Restarts -contains "Eth1") -and ($st.Restarts -contains "Eth2") -and
                            ($applyLog -match 'completed with 1 error\(s\)') -and ($st.RefreshCount -eq 1)

                # Revert: TCP sentinels -1 (TcpAckFrequency) & 4294967295 (TCPNoDelay) -> deleted; WDF sentinel -1 -> deleted; NDIS Power -> restored to 0; RSC/LSO explicit -IPv4
                $st.Calls.Clear(); $st.Restarts.Clear(); $st.Reboots.Clear(); $st.GuiLogs.Clear()
                $st.FailNdisKey = ""
                $st.Reg[$bKey1]["TcpAckFrequency"] = -1
                $st.Reg[$bKey1]["TCPNoDelay"]      = [uint32]::MaxValue
                $revertItems = @(
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] TCP";        ActionData = @{ Type = "TCP";   AdapterName = "Eth1"; InterfaceGuid = "{G1}" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] Power WDF";  ActionData = @{ Type = "Power"; PowerMode = "WDF";  AdapterName = "Eth1"; RegPath = $wdfReg;  InterfaceGuid = "{G1}" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] RSC";        ActionData = @{ Type = "RSC";   AdapterName = "Eth1" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth1] LSO";        ActionData = @{ Type = "LSO";   AdapterName = "Eth1" } }
                    [PSCustomObject]@{ UIDisplayName = "[Eth2] Power NDIS"; ActionData = @{ Type = "Power"; PowerMode = "NDIS"; AdapterName = "Eth2"; RegPath = $ndisReg; InterfaceGuid = "{G2}" } }
                )
                Start-NetworkOptimizationAsync -SelectedItems $revertItems -Mode "Revert" -Modal $mockForm -ChkList $mockClb -LocalData $mockArr
                $revOk = (-not $st.Reg[$tcpPath].ContainsKey("TcpAckFrequency")) -and
                         (-not $st.Reg[$tcpPath].ContainsKey("TCPNoDelay")) -and
                         (-not $st.Reg[$wdfReg].ContainsKey("IdleInWorkingState")) -and
                         ($st.Reg[$ndisReg]["PnPCapabilities"] -eq 0) -and
                         ($st.Calls -contains "EnRsc:Eth1:IPv4=True:NoRestart=True") -and
                         ($st.Calls -contains "EnLso:Eth1:IPv4=True:NoRestart=True") -and
                         ($st.Reboots -contains "NIC Power") -and
                         ($st.Restarts.Count -eq 2) -and ($st.RefreshCount -eq 2)

                return [PSCustomObject]@{
                    Ok     = ($applyOk -and $revOk)
                    Detail = "Apply(WdfNdis+Dedup+FaultIso)=$applyOk, Revert(Sentinels-1/MaxUInt32+IPv4)=$revOk"
                }
            } finally {
                if ($null -ne $mockClb)  { $mockClb.Dispose() }
                if ($null -ne $mockForm) { $mockForm.Dispose() }
            }
        }
    $netAsyncObj = if ($isoNetAsync.Output.Count -gt 0) { $isoNetAsync.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7C Net 6c] Start-NetworkOptimizationAsync (Apply+Revert): WDF/NDIS Power, TCP sentinels (-1/4294967295), -IPv4 RSC/LSO, Restart dedup & fault isolation" `
        -Condition ((-not $isoNetAsync.HadErrors) -and ($null -ne $netAsyncObj) -and $netAsyncObj.Ok) `
        -Detail $(if ($isoNetAsync.HadErrors) { $isoNetAsync.Errors -join "; " } elseif ($null -ne $netAsyncObj) { $netAsyncObj.Detail } else { "No result" })

    # ------------------------------------------
    # 7. Z7D_USBCLASSIFIER: 10-TIER PRIORITY MATRIX & $BESTNAME RESOLUTION
    # ------------------------------------------
    $isoUsb = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Resolve-UltixUsbEndpointInfo") `
        -ScriptBlock {
            Set-StrictMode -Off

            $newPhys = {
                param(
                    [string]$DevId,
                    [string]$BaseName,
                    [string]$BusName = "",
                    [string]$BaseSvc = "",
                    [string]$BaseCls = "USB",
                    [string]$Speed   = "",
                    [array]$Children = @()
                )
                return [PSCustomObject]@{
                    DevId       = $DevId
                    BaseName    = $BaseName
                    BusName     = $BusName
                    BaseService = $BaseSvc
                    BaseClass   = $BaseCls
                    LinkSpeed   = $Speed
                    Children    = $Children
                }
            }

            $expectedProps = @(
                "BestName", "Role", "ShortTag", "ActiveService",
                "IsHub", "IsStorage", "IsThrottledStorage", "IsVr",
                "IsAudio", "IsCam", "IsMouse", "MouseIsHighSpeed", "IsHeavy"
            )

            # 1. [USB HUB] (highest priority, overrides child nodes)
            $rHub = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_174C&PID_2074\1" "Generic USB Hub" "ASM107x" "USBHUB3" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\1\MI_00"; Name = "AURA LED"; BusName = ""; Service = "mouhid"; Class = "Mouse" }
            ))
            $actualProps = @($rHub.PSObject.Properties.Name)
            $contractOk  = ($actualProps.Count -eq 13) -and (@(Compare-Object -ReferenceObject $expectedProps -DifferenceObject $actualProps).Count -eq 0)
            $t1Hub = ($rHub.Role -eq "[USB HUB]") -and ($rHub.ShortTag -eq "[HUB]") -and $rHub.IsHub

            # 2. [ONBOARD MCU]
            $rMcu = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_0B05&PID_19AF\1" "USB Input Device" "AURA LED Controller" "HidUsb" "HIDClass")
            $t2Mcu = ($rMcu.Role -eq "[ONBOARD MCU]") -and ($rMcu.ShortTag -eq "[MCU]") -and ($rMcu.ActiveService -eq "Internal PCB RGB - Idle")

            # 3. [BLUETOOTH] (breaks child loop; overrides child mouse)
            $rBt = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_8087&PID_0033\1" "Intel Wireless Bluetooth" "" "BTHUSB" "Bluetooth" "" @(
                [PSCustomObject]@{ DevId = "USB\BT\MI_00"; Name = "HID-compliant mouse"; BusName = ""; Service = "mouhid"; Class = "Mouse" }
            ))
            $t3Bt = ($rBt.Role -eq "[BLUETOOTH]") -and ($rBt.ShortTag -eq "[BT]") -and (-not $rBt.IsMouse)

            # 4. [CARD READER] (overrides DiskDrive / USBSTOR)
            $rCard = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_0BDA&PID_0316\1" "Realtek Card Reader" "USB Card Reader" "rtsuer" "USB" "" @(
                [PSCustomObject]@{ DevId = "SCSI\DISK\1"; Name = "SD Disk"; BusName = ""; Service = "USBSTOR"; Class = "DiskDrive" }
            ))
            $t4Card = ($rCard.Role -eq "[CARD READER]") -and ($rCard.ShortTag -eq "[CARD]") -and (-not $rCard.IsStorage)

            # 5. [STORAGE] (IsThrottledStorage=$true for High-Speed 480 Mbps vs $false for SuperSpeed)
            $rStorSlow = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_0781&PID_5581\1" "USB Mass Storage Device" "SanDisk Ultra" "USBSTOR" "USB" "High-Speed (480 Mbps)")
            $rStorFast = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_0781&PID_5581\2" "USB Mass Storage Device" "Samsung T7" "UASPStor" "USB" "SuperSpeed (10 Gbps)")
            $t5Stor = ($rStorSlow.Role -eq "[STORAGE]") -and $rStorSlow.IsStorage -and $rStorSlow.IsHeavy -and $rStorSlow.IsThrottledStorage -and
                      ($rStorFast.Role -eq "[STORAGE]") -and $rStorFast.IsStorage -and $rStorFast.IsHeavy -and (-not $rStorFast.IsThrottledStorage)

            # 6. [VR / HMD]
            $rVr = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_28DE&PID_2300\1" "USB Composite Device" "" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\VR\MI_00"; Name = "Valve Index HMD"; BusName = "Steam Frame"; Service = "HidUsb"; Class = "HIDClass" }
                [PSCustomObject]@{ DevId = "USB\VR\MI_01"; Name = "USB Audio"; BusName = ""; Service = "usbaudio"; Class = "Media" }
            ))
            $t6Vr = ($rVr.Role -eq "[VR / HMD]") -and ($rVr.ShortTag -eq "[VR]") -and $rVr.IsVr -and (-not $rVr.IsAudio)

            # 7. [AUDIO / DAC] + exclusion of AudioEndpoint / SoftwareDevice
            $rAudio = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_20B1&PID_3008\1" "USB Composite Device" "iFi Zen DAC V2" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\DAC\MI_00"; Name = "iFi Audio"; BusName = ""; Service = "iFiUsbAudio"; Class = "Media" }
            ))
            $rAudioExcl = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_9999&PID_0001\1" "Generic Control" "Generic" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "SWD\MMDEVAPI\1"; Name = "Headset Audio Endpoint"; BusName = ""; Service = ""; Class = "AudioEndpoint" }
                [PSCustomObject]@{ DevId = "SWD\SOFT\1";     Name = "Virtual Sound Device";   BusName = ""; Service = ""; Class = "SoftwareDevice" }
            ))
            $t7Audio = ($rAudio.Role -eq "[AUDIO / DAC]") -and ($rAudio.ShortTag -eq "[AUDIO]") -and $rAudio.IsAudio -and $rAudio.IsHeavy -and
                       (-not $rAudioExcl.IsAudio) -and ($rAudioExcl.Role -eq "[USB DEVICE]")

            # 8. [VIDEO / CAM]
            $rCam = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_046D&PID_0892\1" "Logitech Brio" "" "usbvideo" "Camera")
            $t8Cam = ($rCam.Role -eq "[VIDEO / CAM]") -and ($rCam.ShortTag -eq "[CAM]") -and $rCam.IsCam -and $rCam.IsHeavy

            # 9. [MOUSE / HID] vs [KEYBOARD] (composite Wireless Rx, wired MI_00 mouse vs MI_00 keyboard, standalone Rx, MouseIsHighSpeed)
            $rCompRx = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_046D&PID_C547\1" "USB Composite Device" "Lightspeed Receiver" "usbccgp" "USB" "High-Speed (480 Mbps)" @(
                [PSCustomObject]@{ DevId = "USB\VID_046D&PID_C547&MI_00\1"; Name = "HID Keyboard Device"; BusName = ""; Service = "kbdhid"; Class = "Keyboard" }
                [PSCustomObject]@{ DevId = "USB\VID_046D&PID_C547&MI_01\2"; Name = "HID-compliant mouse"; BusName = ""; Service = "mouhid"; Class = "Mouse" }
            ))
            $rCompMou0 = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_1532&PID_00B6\1" "USB Composite Device" "DeathAdder V3" "usbccgp" "USB" "Full-Speed (12 Mbps)" @(
                [PSCustomObject]@{ DevId = "USB\VID_1532&PID_00B6&MI_00\1"; Name = "HID-compliant mouse"; BusName = ""; Service = "mouhid"; Class = "Mouse" }
                [PSCustomObject]@{ DevId = "USB\VID_1532&PID_00B6&MI_01\2"; Name = "HID Keyboard Device"; BusName = ""; Service = "kbdhid"; Class = "Keyboard" }
            ))
            $rCompKbd0 = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_31E3&PID_1312\1" "USB Composite Device" "Wooting 60HE" "usbccgp" "USB" "Full-Speed (12 Mbps)" @(
                [PSCustomObject]@{ DevId = "USB\VID_31E3&PID_1312&MI_00\1"; Name = "HID Keyboard Device"; BusName = ""; Service = "kbdhid"; Class = "Keyboard" }
                [PSCustomObject]@{ DevId = "USB\VID_31E3&PID_1312&MI_01\2"; Name = "HID-compliant mouse"; BusName = ""; Service = "mouhid"; Class = "Mouse" }
            ))
            $rAloneRx = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_046D&PID_C548\1" "USB Input Device" "2.4G Dongle" "HidUsb" "HIDClass" "SuperSpeed (5 Gbps)")
            $t9MouKbd = ($rCompRx.Role -eq "[MOUSE / HID]") -and $rCompRx.IsMouse -and $rCompRx.MouseIsHighSpeed -and
                        ($rCompMou0.Role -eq "[MOUSE / HID]") -and $rCompMou0.IsMouse -and (-not $rCompMou0.MouseIsHighSpeed) -and
                        ($rCompKbd0.Role -eq "[KEYBOARD]") -and ($rCompKbd0.ShortTag -eq "[KBD]") -and (-not $rCompKbd0.IsMouse) -and
                        ($rAloneRx.Role -eq "[MOUSE / HID]") -and ($rAloneRx.ActiveService -eq "2.4GHz Wireless Rx") -and $rAloneRx.MouseIsHighSpeed

            # 10. Fallbacks: [HID / INPUT] vs [USB DEVICE]
            $rHidFb = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_1234&PID_0001\1" "USB Composite Device" "Generic" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\HID\1"; Name = "Custom Macro Pad"; BusName = ""; Service = "HidUsb"; Class = "HIDClass" }
            ))
            $rUsbFb = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_1234&PID_0002\1" "Unknown Sensor" "" "WinUSB" "USBDevice")
            $t10Fb  = ($rHidFb.Role -eq "[HID / INPUT]") -and ($rHidFb.ActiveService -eq "HidUsb") -and
                      ($rUsbFb.Role -eq "[USB DEVICE]") -and ($rUsbFb.ShortTag -eq "[HID]")

            # $bestName non-generic resolution (skipping generic BusName -> child BusName -> child Name -> BaseName)
            $rName1 = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_046D&PID_C547\9" "USB Composite Device" "USB Receiver" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\1"; Name = "HID-compliant mouse"; BusName = "G PRO X Superlight"; Service = "mouhid"; Class = "Mouse" }
            ))
            $rName2 = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_31E3&PID_1312\9" "USB Composite Device" "USB Composite Device" "usbccgp" "USB" "" @(
                [PSCustomObject]@{ DevId = "USB\2"; Name = "Wooting 60HE+"; BusName = ""; Service = "kbdhid"; Class = "Keyboard" }
            ))
            $rName3 = Resolve-UltixUsbEndpointInfo -PhysDevice (& $newPhys "USB\VID_1234&PID_0009\9" "Fallback Base Name" "" "WinUSB" "USB")
            $bestNameOk = ($rName1.BestName -eq "G PRO X Superlight") -and ($rName2.BestName -eq "Wooting 60HE+") -and ($rName3.BestName -eq "Fallback Base Name")

            return [PSCustomObject]@{
                ContractOk = ($contractOk -and $bestNameOk)
                ContractDet = "Props=$($actualProps.Count)/13, BestName=$bestNameOk"
                MatrixOk   = ($t1Hub -and $t2Mcu -and $t3Bt -and $t4Card -and $t5Stor -and $t6Vr -and $t7Audio -and $t8Cam -and $t9MouKbd -and $t10Fb)
                MatrixDet  = "Hub=$t1Hub, Mcu=$t2Mcu, Bt=$t3Bt, Card=$t4Card, Stor=$t5Stor, Vr=$t6Vr, Audio=$t7Audio, Cam=$t8Cam, MouKbd=$t9MouKbd, Fb=$t10Fb"
            }
        }
    $usbObj = if ($isoUsb.Output.Count -gt 0) { $isoUsb.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Z7D USB 7a] Resolve-UltixUsbEndpointInfo: 13-property output contract & non-generic `$bestName resolution" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.ContractOk) `
        -Detail $(if ($isoUsb.HadErrors) { $isoUsb.Errors -join "; " } elseif ($null -ne $usbObj) { $usbObj.ContractDet } else { "No result" })
    Assert-UltixTest -Name "[Z7D USB 7b] Resolve-UltixUsbEndpointInfo: all 10 priority tiers (HUB..FALLBACK, throttled storage, AudioEndpoint exclusion & composite mouse/kbd)" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.MatrixOk) `
        -Detail $(if ($null -ne $usbObj) { $usbObj.MatrixDet } else { "" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 10_Z7_Hardware" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
