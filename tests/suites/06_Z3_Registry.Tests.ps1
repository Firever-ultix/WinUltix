# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 06: Z3_REGISTRY MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z3_Registry.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero Registry/Disk/Process/PowerCfg Mutations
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

Add-Type -AssemblyName System.Windows.Forms

Initialize-UltixTestSuite -Name "06_Z3_Registry" -Tier "Mock" -FailFast:$FailFast

function Get-Z3AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z3CmdParamValueAst {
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

function Get-Z3MockSyncBag {
    return [hashtable]::Synchronized(@{
        Logs              = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        RebootReasons     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        NestedErrors      = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        Progress          = -1
        LockProgress      = $false
        TrackFailureLogs  = $false
        TrackedFailures   = 0
        ExplorerRestarted = $false
    })
}

try {
    $root   = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $z3Path = Join-Path -Path (Join-Path -Path $root -ChildPath "src\Modules") -ChildPath "Z3_Registry.ps1"
    $z3Raw  = [System.IO.File]::ReadAllText($z3Path, [System.Text.UTF8Encoding]::new($false))
    $z3Ast  = (Test-UltixAstString -Content $z3Raw).Ast

    $fnClearStart = Get-Z3AstFunction -RootAst $z3Ast -Name "Clear-StartMenu"
    $fnApplyPower = Get-Z3AstFunction -RootAst $z3Ast -Name "Invoke-ApplyPowerDisplay"

    # ------------------------------------------
    # 1. EMBEDDED START MENU JSON PAYLOAD (cleanPinsJson)
    # ------------------------------------------
    $pinsAssign = if ($null -ne $fnClearStart) {
        $fnClearStart.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "cleanPinsJson"
        }, $true)
    } else { $null }

    $pinsOk     = $false
    $pinsDetail = "cleanPinsJson assignment not found"
    if ($null -ne $pinsAssign -and $pinsAssign.Right.Expression -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        try {
            $parsedPins = $pinsAssign.Right.Expression.Value | ConvertFrom-Json
            $pinList    = @($parsedPins.pinnedList)
            $p0Ok = ($pinList.Count -eq 3) -and ($pinList[0].desktopAppId -eq "MSEdge")
            $p1Ok = ($pinList.Count -eq 3) -and ($pinList[1].packagedAppId -eq "windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel")
            $p2Ok = ($pinList.Count -eq 3) -and ($pinList[2].desktopAppId -eq "Microsoft.Windows.Explorer")
            $pinsOk     = ($p0Ok -and $p1Ok -and $p2Ok)
            $pinsDetail = "Count=$($pinList.Count) [Edge=$p0Ok, Settings=$p1Ok, Explorer=$p2Ok]"
        } catch {
            $pinsDetail = "JSON parse error: $($_.Exception.Message)"
        }
    }
    Assert-UltixTest -Name "Embedded Start Menu JSON payload (cleanPinsJson) defines exact 3 pins (Edge, Settings, Explorer)" `
        -Condition $pinsOk `
        -Detail $pinsDetail

    # ------------------------------------------
    # 2. STATIC DOMAIN CONTRACTS (CLEAR-STARTMENU & POWER/DISPLAY)
    # ------------------------------------------

    # 2a. Remove-Item -ErrorAction Stop & handle-safe CloudStore OpenSubKey/GetSubKeyNames/Dispose
    $startRemItems = @(if ($null -ne $fnClearStart) {
        $fnClearStart.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Remove-Item"
        }, $true)
    })
    $badRemItems = [System.Collections.Generic.List[string]]::new()
    foreach ($ri in $startRemItems) {
        $eaArg = Get-Z3CmdParamValueAst -CmdAst $ri -ParamName "ErrorAction"
        $eaVal = if ($null -ne $eaArg) { $eaArg.Extent.Text.Trim("'", '"') } else { "<none>" }
        if ($eaVal -ine "Stop") {
            [void]$badRemItems.Add("L$($ri.Extent.StartLineNumber): -ErrorAction $eaVal")
        }
    }
    $csSafeTry = @(if ($null -ne $fnClearStart) {
        $fnClearStart.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.TryStatementAst] -and
            $null -ne $n.Finally -and
            $n.Body.Extent.Text -match 'CurrentUser\.OpenSubKey' -and
            $n.Body.Extent.Text -match 'GetSubKeyNames' -and
            $n.Finally.Extent.Text -match '\.Dispose\(\)'
        }, $true)
    })
    Assert-UltixTest -Name "Clear-StartMenu enforces Remove-Item -ErrorAction Stop and handle-safe CloudStore OpenSubKey/Dispose" `
        -Condition (($startRemItems.Count -ge 5) -and ($badRemItems.Count -eq 0) -and ($csSafeTry.Count -ge 1)) `
        -Detail $(if ($badRemItems.Count -eq 0) { "RemoveItem=$($startRemItems.Count), CloudStoreSafeTry=$($csSafeTry.Count)" } else { $badRemItems -join "; " })

    # 2b. Stop-UltixProcess decoupled from Invoke-UltixStep, tagged -Module Z3_Registry, plus Restart-UltixExplorerSafe & COM release
    $startSteps = @(if ($null -ne $fnClearStart) {
        $fnClearStart.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Invoke-UltixStep"
        }, $true)
    })
    $nestedStops = [System.Collections.Generic.List[string]]::new()
    foreach ($st in $startSteps) {
        $inner = @($st.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Stop-UltixProcess"
        }, $true))
        if ($inner.Count -gt 0) { [void]$nestedStops.Add("L$($st.Extent.StartLineNumber)") }
    }
    $allStartStops = @(if ($null -ne $fnClearStart) {
        $fnClearStart.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Stop-UltixProcess"
        }, $true)
    })
    $missingModStops = [System.Collections.Generic.List[string]]::new()
    foreach ($sp in $allStartStops) {
        $modArg = Get-Z3CmdParamValueAst -CmdAst $sp -ParamName "Module"
        if ($null -eq $modArg -or $modArg.Extent.Text -notmatch 'Z3_Registry') {
            [void]$missingModStops.Add("L$($sp.Extent.StartLineNumber)")
        }
    }
    $safeRestartCnt = if ($null -ne $fnClearStart) { ([regex]::Matches($fnClearStart.Extent.Text, 'Restart-UltixExplorerSafe\s+-Module\s+"Z3_Registry"')).Count } else { 0 }
    $hasComRelease  = ($null -ne $fnClearStart) -and ($fnClearStart.Extent.Text -match 'FinalReleaseComObject\(\$appActivator\)')
    Assert-UltixTest -Name "Clear-StartMenu decouples Stop-UltixProcess from Invoke-UltixStep, uses Restart-UltixExplorerSafe & releases COM" `
        -Condition (($nestedStops.Count -eq 0) -and ($allStartStops.Count -ge 6) -and ($missingModStops.Count -eq 0) -and ($safeRestartCnt -ge 3) -and $hasComRelease) `
        -Detail "Nested=$($nestedStops.Count), Stops=$($allStartStops.Count), SafeRestarts=$safeRestartCnt, ComRelease=$hasComRelease"

    # 2c. expKill.Killed/Exited guard (Apply + Revert), %TEMP% WinUltix_StartBin_*.tmp cleanup, >1024 B check & finally MDM cleanup
    $startText       = if ($null -ne $fnClearStart) { $fnClearStart.Extent.Text } else { "" }
    $expKillMatches  = [regex]::Matches($startText, '\$expKill\.Killed\s+-gt\s+0\s+-or\s+\$expKill\.Exited\s+-gt\s+0')
    $hasTempCleanup  = ($startText -match 'WinUltix_StartBin_\*\.tmp') -and ($startText -match 'Temp start\*\.bin cleanup in %TEMP%')
    $hasSizeCheck    = ($startText -match '\$newBinSize\s+-gt\s+1024') -and ($startText -match 'StartMenuClearedSize')
    $hasExpFlagSync  = ($startText -match '\$shellState\.ExplorerRestarted\s*=\s*\$true') -and ($startText -match '\$UltixSync\.ExplorerRestarted\s*=\s*\$true')
    $mdmFinallyBlock = @(if ($null -ne $fnClearStart) {
        $fnClearStart.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.TryStatementAst] -and
            $null -ne $n.Finally -and
            $n.Finally.Extent.Text -match '-not\s+\$hadEnrollmentBefore' -and
            $n.Finally.Extent.Text -match 'PolicyManager\\Providers' -and
            $n.Finally.Extent.Text -match 'Restart-UltixExplorerSafe'
        }, $true)
    })
    Assert-UltixTest -Name "Clear-StartMenu enforces expKill.Killed/Exited guard (2/2), %TEMP% cleanup, >1024 B check & finally MDM cleanup" `
        -Condition (($expKillMatches.Count -eq 2) -and $hasTempCleanup -and $hasSizeCheck -and $hasExpFlagSync -and ($mdmFinallyBlock.Count -eq 1)) `
        -Detail "ExpKillGuards=$($expKillMatches.Count)/2, TempCleanup=$hasTempCleanup, SizeCheck=$hasSizeCheck, MdmFinally=$($mdmFinallyBlock.Count)"

    # 2d. -OnComplete blank-line gating by $null -eq $UltixSync and Get-UltixTaskResult markers
    $onCompleteTargets = @(
        @{ Fn = $fnClearStart; Name = "Clear-StartMenu";          Marker = "UltixStartMenuResult"; ExpectedAsync = 2 }
        @{ Fn = $fnApplyPower; Name = "Invoke-ApplyPowerDisplay"; Marker = "UltixPowerResult";     ExpectedAsync = 1 }
    )
    $ocIssues = [System.Collections.Generic.List[string]]::new()
    foreach ($tgt in $onCompleteTargets) {
        if ($null -eq $tgt.Fn) {
            [void]$ocIssues.Add("$($tgt.Name): function missing")
            continue
        }
        $asyncCalls = @($tgt.Fn.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Invoke-AsyncTask"
        }, $true))
        if ($asyncCalls.Count -ne $tgt.ExpectedAsync) {
            [void]$ocIssues.Add("$($tgt.Name): expected $($tgt.ExpectedAsync) Invoke-AsyncTask call(s), got $($asyncCalls.Count)")
        }
        foreach ($ac in $asyncCalls) {
            $ocArg = Get-Z3CmdParamValueAst -CmdAst $ac -ParamName "OnComplete"
            if ($null -eq $ocArg) {
                [void]$ocIssues.Add("$($tgt.Name) L$($ac.Extent.StartLineNumber): missing -OnComplete")
                continue
            }
            $ocTxt = $ocArg.Extent.Text
            if ($ocTxt -match '`n"') {
                [void]$ocIssues.Add("$($tgt.Name) L$($ac.Extent.StartLineNumber): raw trailing newline")
            }
            if ($ocTxt -notmatch 'if\s*\(\$null\s+-eq\s+\$UltixSync\)\s*\{\s*Write-GUI\s+""\s*\}') {
                [void]$ocIssues.Add("$($tgt.Name) L$($ac.Extent.StartLineNumber): missing UltixSync blank-line guard")
            }
            $markerPat = 'Get-UltixTaskResult\s+-Output\s+\$taskOut\s+-MarkerProperty\s+"' + [regex]::Escape($tgt.Marker) + '"'
            if ($ocTxt -notmatch $markerPat) {
                [void]$ocIssues.Add("$($tgt.Name) L$($ac.Extent.StartLineNumber): missing Get-UltixTaskResult($($tgt.Marker))")
            }
        }
    }
    Assert-UltixTest -Name "Clear-StartMenu & Invoke-ApplyPowerDisplay gate -OnComplete blank lines on `$UltixSync and use Get-UltixTaskResult" `
        -Condition ($ocIssues.Count -eq 0) `
        -Detail $(if ($ocIssues.Count -eq 0) { "3/3 async completion blocks verified" } else { $ocIssues -join " | " })

    # ------------------------------------------
    # 3. LOAD Z3_REGISTRY & VERIFY RULE CATALOG CONTRACTS (HERMETIC)
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        [void](Import-UltixModuleFunctions -RepoRoot $root -FunctionNames @("Get-UltixTaskResult"))
        . $z3Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Loaded Z3_Registry.ps1 and auto-discovered Get-UltixTaskResult cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z3_Registry behavioral tests after load failure.")
    }

    $catalogIso = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @(
            "Get-RegState_Taskbar",
            "Get-RegState_Explorer",
            "Get-RegState_Annoyances",
            "Get-RegState_Mouse",
            "Get-RegState_Gaming"
        ) `
        -ScriptBlock {
            Set-StrictMode -Off

            # Hermetic pass-through mock: returns raw rule definitions without touching the Windows registry
            Set-Item -Path "Function:\global:Invoke-RegistryAudit" -Value {
                param([array]$Rules)
                return @($Rules)
            } -Force

            $cats = [ordered]@{
                Taskbar    = @(Get-RegState_Taskbar)
                Explorer   = @(Get-RegState_Explorer)
                Annoyances = @(Get-RegState_Annoyances)
                Mouse      = @(Get-RegState_Mouse)
                Gaming     = @(Get-RegState_Gaming)
            }

            $validTypes   = @("DWord", "String", "ExpandString", "QWord", "Binary", "MultiString")
            $schemaIssues = [System.Collections.Generic.List[string]]::new()
            $seenNames    = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $optInKeys    = [System.Collections.Generic.List[string]]::new()
            $totalRules   = 0
            $totalComps   = 0

            foreach ($kvp in $cats.GetEnumerator()) {
                $catName = $kvp.Key
                foreach ($r in $kvp.Value) {
                    $totalRules++
                    $disp = [string]$r.UIDisplayName
                    if ([string]::IsNullOrWhiteSpace($disp)) {
                        [void]$schemaIssues.Add("${catName}: rule with empty UIDisplayName")
                    } elseif (-not $seenNames.Add($disp)) {
                        [void]$schemaIssues.Add("${catName}: duplicate UIDisplayName '$disp'")
                    }

                    $entries = [System.Collections.Generic.List[hashtable]]::new()
                    [void]$entries.Add($r)
                    if ($r.ContainsKey("CompanionRules") -and $null -ne $r.CompanionRules) {
                        foreach ($c in @($r.CompanionRules)) {
                            $totalComps++
                            [void]$entries.Add($c)
                        }
                    }

                    $idx = 0
                    foreach ($e in $entries) {
                        $tag = if ($idx -eq 0) { "${catName}::$disp" } else { "${catName}::$disp[Companion#$idx]" }
                        $idx++
                        if ([string]::IsNullOrWhiteSpace([string]$e.Path)) { [void]$schemaIssues.Add("$tag missing Path") }
                        if (-not $e.ContainsKey("Name"))                   { [void]$schemaIssues.Add("$tag missing Name key") }
                        if (-not $e.ContainsKey("Expected") -or $null -eq $e.Expected) { [void]$schemaIssues.Add("$tag missing/null Expected") }
                        if (-not $e.ContainsKey("Default") -or $null -eq $e.Default)   { [void]$schemaIssues.Add("$tag missing/null Default") }
                        if (-not ($validTypes -contains [string]$e.Type))  { [void]$schemaIssues.Add("$tag invalid Type '$($e.Type)'") }
                    }

                    if ($r.ContainsKey("OptIn") -and $r.OptIn -eq $true) {
                        [void]$optInKeys.Add("${catName}::$($r.Name)")
                    }
                }
            }

            # Domain-specific catalog checks
            $taskView = @($cats.Taskbar | Where-Object -FilterScript { $_.Name -eq "HideTaskViewButton" }) | Select-Object -First 1
            $tvComp   = @(if ($null -ne $taskView) { $taskView.CompanionRules })
            $taskViewOk = ($null -ne $taskView) -and ($taskView.Expected -eq 1) -and ($taskView.Default -eq 0) -and ($taskView.RestartShell -eq $true) -and
                          ($tvComp.Count -eq 1) -and ($tvComp[0].Name -eq "ShowTaskViewButton") -and ($tvComp[0].Expected -eq 0) -and ($tvComp[0].Default -eq 1)

            $widgets = @($cats.Taskbar | Where-Object -FilterScript { $_.Name -eq "AllowNewsAndInterests" }) | Select-Object -First 1
            $widgetsOk = ($null -ne $widgets) -and ($widgets.AltName -eq "DisableWidgetsBoard") -and ($widgets.AltExpected -eq 1) -and ($widgets.RestartShell -eq $true)

            $ctxRule = @($cats.Explorer | Where-Object -FilterScript { $_.UIDisplayName -match 'Classic Win10 Style' }) | Select-Object -First 1
            $ctxComp = @(if ($null -ne $ctxRule) { $ctxRule.CompanionRules })
            $ctxOk   = ($null -ne $ctxRule) -and
                       ($ctxRule.Path -like '*\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32') -and
                       ($ctxRule.Name -eq "") -and ($ctxRule.Expected -eq "") -and ($ctxRule.Default -eq "DELETE_KEY") -and
                       ($ctxRule.DeleteParentOnRevert -eq $true) -and ($ctxRule.RestartShell -eq $true) -and
                       ($ctxComp.Count -eq 1) -and
                       ($ctxComp[0].Path -like '*\{51668040-5e31-4023-bbe3-149163bd80f1}\InprocServer32') -and
                       ($ctxComp[0].Name -eq "") -and ($ctxComp[0].Expected -eq "") -and ($ctxComp[0].Default -eq "DELETE_KEY") -and
                       ($ctxComp[0].DeleteParentOnRevert -eq $true)

            $od64 = @($cats.Explorer | Where-Object -FilterScript { $_.UIDisplayName -match 'Unpin OneDrive \(64-bit' }) | Select-Object -First 1
            $od32 = @($cats.Explorer | Where-Object -FilterScript { $_.UIDisplayName -match 'Unpin OneDrive \(32-bit' }) | Select-Object -First 1
            $odOk = ($null -ne $od64) -and ($null -ne $od32) -and
                    ($od64.FallbackReadPath -eq 'HKLM:\SOFTWARE\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}') -and
                    ($od64.IgnoreIfAbsent -eq $true) -and ($od64.RestartShell -eq $true) -and
                    ($od32.FallbackReadPath -eq 'HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}') -and
                    ($od32.IgnoreIfAbsent -eq $true) -and ($od32.RestartShell -eq $true)

            $fseRule = @($cats.Gaming | Where-Object -FilterScript { $_.Name -eq "GameDVR_FSEBehavior" }) | Select-Object -First 1
            $fseComp = @(if ($null -ne $fseRule) { $fseRule.CompanionRules })
            $fseOk   = ($null -ne $fseRule) -and ($fseRule.Expected -eq 2) -and ($fseRule.Default -eq 0) -and
                       ($fseComp.Count -eq 2) -and
                       ($fseComp[0].Name -eq "GameDVR_FSEBehaviorMode") -and ($fseComp[0].Expected -eq 2) -and ($fseComp[0].Default -eq 0) -and
                       ($fseComp[1].Name -eq "GameDVR_HonorUserFSEBehaviorMode") -and ($fseComp[1].Expected -eq 1) -and ($fseComp[1].Default -eq 0)

            $mpoRule = @($cats.Gaming | Where-Object -FilterScript { $_.Name -eq "OverlayTestMode" }) | Select-Object -First 1
            $mpoComp = @(if ($null -ne $mpoRule) { $mpoRule.CompanionRules })
            $mpoOk   = ($null -ne $mpoRule) -and ($mpoRule.Expected -eq 5) -and ($mpoRule.Default -eq "DELETE_VALUE") -and ($mpoRule.OptIn -eq $true) -and
                       ($mpoComp.Count -eq 1) -and ($mpoComp[0].Name -eq "OverlayMinFPS") -and ($mpoComp[0].Expected -eq 0) -and ($mpoComp[0].Default -eq "DELETE_VALUE")

            $prioRule   = @($cats.Gaming | Where-Object -FilterScript { $_.Name -eq "Win32PrioritySeparation" }) | Select-Object -First 1
            $prioVals   = @(if ($null -ne $prioRule) { $prioRule.ValidValues })
            $expected10 = @(21, 22, 24, 25, 26, 37, 38, 40, 41, 42)
            $prioOk     = ($null -ne $prioRule) -and ($prioRule.Expected -eq 40) -and ($prioRule.Default -eq 2) -and
                          ($prioVals.Count -eq 10) -and (($prioVals -join ",") -eq ($expected10 -join ","))

            $netThrot   = @($cats.Gaming | Where-Object -FilterScript { $_.Name -eq "NetworkThrottlingIndex" }) | Select-Object -First 1
            $netThrotOk = ($null -ne $netThrot) -and ($netThrot.Expected -eq 4294967295) -and
                          (@($netThrot.ValidValues) -contains 4294967295) -and (@($netThrot.ValidValues) -contains -1)

            $expectedOptIns = @(
                "Taskbar::ToastEnabled",
                "Taskbar::NOC_GLOBAL_SETTING_TOASTS_ENABLED",
                "Taskbar::NoCloudApplicationNotification",
                "Taskbar::NoToastApplicationNotification",
                "Annoyances::PlatformAoAcOverride",
                "Gaming::OverlayTestMode",
                "Gaming::EnableVirtualizationBasedSecurity",
                "Gaming::Enabled"
            )
            $missingOpt = @($expectedOptIns | Where-Object -FilterScript { -not ($optInKeys -contains $_) })
            $extraOpt   = @($optInKeys      | Where-Object -FilterScript { -not ($expectedOptIns -contains $_) })
            $optInOk    = ($missingOpt.Count -eq 0) -and ($extraOpt.Count -eq 0)

            return [PSCustomObject]@{
                Counts       = "Taskbar=$($cats.Taskbar.Count), Explorer=$($cats.Explorer.Count), Annoyances=$($cats.Annoyances.Count), Mouse=$($cats.Mouse.Count), Gaming=$($cats.Gaming.Count)"
                CountsOk     = ($cats.Taskbar.Count -eq 26) -and ($cats.Explorer.Count -eq 11) -and ($cats.Annoyances.Count -eq 6) -and ($cats.Mouse.Count -eq 3) -and ($cats.Gaming.Count -eq 17)
                TotalRules   = $totalRules
                TotalComps   = $totalComps
                SchemaIssues = @($schemaIssues)
                TaskViewOk   = $taskViewOk
                WidgetsOk    = $widgetsOk
                CtxOk        = $ctxOk
                OdOk         = $odOk
                FseOk        = $fseOk
                MpoOk        = $mpoOk
                PrioOk       = $prioOk
                NetThrotOk   = $netThrotOk
                OptInOk      = $optInOk
                OptInDetail  = "Count=$($optInKeys.Count), Missing=[$($missingOpt -join ',')], Extra=[$($extraOpt -join ',')]"
            }
        }

    $catObj = if ($catalogIso.Output.Count -gt 0) { $catalogIso.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Catalog 3a] All 5 rule catalogs (63 rules + companions) have unique names, valid Types and symmetric Expected/Default" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.CountsOk -and ($catObj.SchemaIssues.Count -eq 0)) `
        -Detail $(if ($catalogIso.HadErrors) { $catalogIso.Errors -join "; " } elseif ($null -ne $catObj -and $catObj.SchemaIssues.Count -gt 0) { $catObj.SchemaIssues -join " | " } elseif ($null -ne $catObj) { "$($catObj.Counts), Companions=$($catObj.TotalComps)" } else { "No result" })

    Assert-UltixTest -Name "[Catalog 3b] Taskbar: HideTaskViewButton CompanionRules (ShowTaskViewButton) & Widgets UCPD AltName" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.TaskViewOk -and $catObj.WidgetsOk)

    Assert-UltixTest -Name "[Catalog 3c] Explorer: dual-CLSID Classic Context Menu (DeleteParentOnRevert) & OneDrive 64/32 FallbackReadPath+IgnoreIfAbsent" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.CtxOk -and $catObj.OdOk)

    Assert-UltixTest -Name "[Catalog 3d] Gaming: full FSE trio, MPO+OverlayMinFPS, 10 Win32PrioritySeparation ValidValues & NetworkThrottlingIndex" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.FseOk -and $catObj.MpoOk -and $catObj.PrioOk -and $catObj.NetThrotOk)

    Assert-UltixTest -Name "[Catalog 3e] OptIn safety matrix matches exact 8 rules (4x Toast/Push, S0 Standby, MPO, VBS, HVCI)" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.OptInOk) `
        -Detail $(if ($null -ne $catObj) { $catObj.OptInDetail } else { "" })

    # ------------------------------------------
    # 4. ISOLATED DRY-RUNS: Get-StartMenuState & Clear-StartMenu (Apply + Revert)
    # ------------------------------------------
    $isoStartState = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-StartMenuState") `
        -Variables @{ UltixSync = (Get-Z3MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $st = @{
                HasPkg    = $true
                BinLen    = 4096
                ClearedSz = 4200
                ViewMode  = 2
                HasBackup = $true
            }
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [string]$Filter = "", [switch]$Directory)
                $null = $Path, $LiteralPath, $Filter, $Directory
                if (-not $st.HasPkg) { return $null }
                return [PSCustomObject]@{ FullName = "$env:SystemDrive\__WinUltix_Mock__\StartMenuExperienceHost_cw5n1h2txyewy" }
            } -Force
            Set-Item -Path "Function:\global:Get-Item" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [switch]$Force)
                $null = $Path, $LiteralPath, $Force
                if ($st.BinLen -le 0) { return $null }
                return [PSCustomObject]@{ Name = "start2.bin"; Length = $st.BinLen }
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($p -like '*\Software\WinUltix*') { return [PSCustomObject]@{ StartMenuClearedSize = $st.ClearedSz } }
                if ($p -like '*\CurrentVersion\Start*') { return [PSCustomObject]@{ AllAppsViewMode = $st.ViewMode } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($p -like '*start2_backup.bin') { return $st.HasBackup }
                return $false
            } -Force

            # S1a: Clean active (within 512B tolerance + AllAppsViewMode=2 + Backup Ready)
            $rClean = @(Get-StartMenuState)
            $s1aOk  = ($rClean.Count -eq 1) -and (-not $rClean[0].IsDetected) -and
                      ($rClean[0].UIDisplayName -match '\[Current: 4 KB\]') -and
                      ($rClean[0].UIDisplayName -match '\| Backup: Ready') -and
                      ($UltixSync.Progress -eq 100)

            # S1b: Category tiles (AllAppsViewMode=0) & no backup -> IsDetected=$true
            $st.ViewMode  = 0
            $st.HasBackup = $false
            $rTiles = @(Get-StartMenuState)
            $s1bOk  = ($rTiles.Count -eq 1) -and $rTiles[0].IsDetected -and ($rTiles[0].UIDisplayName -notmatch 'Backup: Ready')

            # S1c: Size drift > 512 B with AllAppsViewMode=2 -> IsDetected=$true
            $st.ViewMode = 2
            $st.BinLen   = 6000
            $rDrift = @(Get-StartMenuState)
            $s1cOk  = ($rDrift.Count -eq 1) -and $rDrift[0].IsDetected

            # S1d: Missing package -> IsDetected=$true, no error
            $st.HasPkg = $false
            $rNoPkg = @(Get-StartMenuState)
            $s1dOk  = ($rNoPkg.Count -eq 1) -and $rNoPkg[0].IsDetected

            return [PSCustomObject]@{ S1aOk = $s1aOk; S1bOk = $s1bOk; S1cOk = $s1cOk; S1dOk = $s1dOk }
        }
    $smStObj = if ($isoStartState.Output.Count -gt 0) { $isoStartState.Output[-1] } else { $null }
    Assert-UltixTest -Name "[SM1] Get-StartMenuState detects clean active (<=512B + ViewMode=2 + Backup), drift, tiles & missing package" `
        -Condition ((-not $isoStartState.HadErrors) -and ($null -ne $smStObj) -and $smStObj.S1aOk -and $smStObj.S1bOk -and $smStObj.S1cOk -and $smStObj.S1dOk) `
        -Detail $(if ($isoStartState.HadErrors) { $isoStartState.Errors -join "; " } elseif ($null -ne $smStObj) { "Clean=$($smStObj.S1aOk), Tiles=$($smStObj.S1bOk), Drift=$($smStObj.S1cOk), NoPkg=$($smStObj.S1dOk)" } else { "No result" })

    # Isolated dry-run sandbox for Clear-StartMenu (Apply happy/error + Revert + missing package + UltixSync blank-line gate)
    $isoStartMenu = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Clear-StartMenu", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockPkgRoot    = "$env:SystemDrive\__WinUltix_Mock__\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy"
            $mockStateDir   = Join-Path -Path $mockPkgRoot -ChildPath 'LocalState'
            $mockOrigBin    = Join-Path -Path $mockStateDir -ChildPath 'start2.bin'
            $mockBakBin     = "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
            $mockDefJson    = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
            $provGuid       = "B5292708-1619-419B-9923-E5D9F3925E71"
            $enrollPath     = "HKLM:\SOFTWARE\Microsoft\Enrollments\$provGuid"
            $provRootPath   = "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid"
            $polDevPath     = "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"

            $rec = @{
                GuiLogs           = [System.Collections.Generic.List[string]]::new()
                SetRegCalls       = [System.Collections.Generic.List[PSCustomObject]]::new()
                RemRegCalls       = [System.Collections.Generic.List[PSCustomObject]]::new()
                StopProcs         = [System.Collections.Generic.List[string]]::new()
                ExplorerRestarts  = [System.Collections.Generic.List[string]]::new()
                StepCommands      = [System.Collections.Generic.List[string]]::new()
                CopiedFiles       = [System.Collections.Generic.List[PSCustomObject]]::new()
                MovedFiles        = [System.Collections.Generic.List[PSCustomObject]]::new()
                RemovedFiles      = [System.Collections.Generic.List[string]]::new()
                WrittenFiles      = [System.Collections.Generic.List[PSCustomObject]]::new()
                LastResult        = $null
                HasPkg            = $true
                OrigBinPresent    = $true
                OrigBinLockedOnce = $false
                CompiledBinSize   = 2048
                HasBackup         = $false
                EnrollmentExists  = $false
                ProvKeyExists     = $false
                PolDevExists      = $false
                HasDefJson        = $false
                TempFiles         = @()
                ExpKillReturn     = [PSCustomObject]@{ Found = 1; Killed = 0; Exited = 1; Failed = 0; AllTerminated = $true }
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value {
                [CmdletBinding()]
                param([int]$Milliseconds = 0, [int]$Seconds = 0)
                $null = $Milliseconds, $Seconds
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                [void]$rec.SetRegCalls.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type; Module = $Module })
                if ($Path -eq $polDevPath) { $rec.PolDevExists = $true }
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                [void]$rec.RemRegCalls.Add([PSCustomObject]@{ Path = $Path; Name = $Name; IgnoreMissing = $IgnoreMissing.IsPresent; Module = $Module })
                if ($Path -eq $enrollPath -and [string]::IsNullOrEmpty($Name)) { $rec.EnrollmentExists = $false }
                if ($Path -eq $provRootPath -and [string]::IsNullOrEmpty($Name)) { $rec.ProvKeyExists = $false }
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                foreach ($n in @($Name)) { [void]$rec.StopProcs.Add($n) }
                if ($PassThru.IsPresent) { return $rec.ExpKillReturn }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Restart-UltixExplorerSafe" -Value {
                param([string]$Module = "CORE")
                [void]$rec.ExplorerRestarts.Add($Module)
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($p -eq $mockOrigBin) { return $rec.OrigBinPresent }
                if ($p -eq $mockBakBin) { return $rec.HasBackup }
                if ($p -eq $mockDefJson) { return $rec.HasDefJson }
                if ($p -eq $enrollPath) { return $rec.EnrollmentExists }
                if ($p -eq $provRootPath) { return $rec.ProvKeyExists }
                if ($p -eq $polDevPath) { return $rec.PolDevExists }
                if ($p -like '*\CloudStore\*') { return $false }
                if ($p -like '*\ContentDeliveryManager*' -or $p -like '*\Explorer\Advanced*') { return $true }
                if ($p -like '*\Default\AppData\Local\Microsoft\Windows\Shell*') { return $true }
                return $false
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [string]$Filter = "", [switch]$Directory, [switch]$File, [switch]$Force)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Directory, $File, $Force
                if ($Filter -eq "Microsoft.Windows.StartMenuExperienceHost_*") {
                    if ($p -like '*\Users\Default\*') { return @() }
                    if (-not $rec.HasPkg) { return @() }
                    return @([PSCustomObject]@{ FullName = $mockPkgRoot })
                }
                if ($p -eq $mockStateDir -and $Filter -eq "start*.bin*") {
                    if ($rec.OrigBinPresent) {
                        return @([PSCustomObject]@{ FullName = $mockOrigBin; Name = "start2.bin"; Attributes = "ReadOnly" })
                    }
                    return @()
                }
                if ($Filter -eq "WinUltix_StartBin_*.tmp") {
                    return @($rec.TempFiles)
                }
                return @()
            } -Force
            Set-Item -Path "Function:\global:Get-Item" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [switch]$Force)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Force
                if ($p -eq $mockOrigBin -and $rec.OrigBinPresent) {
                    return [PSCustomObject]@{ Name = "start2.bin"; FullName = $mockOrigBin; Length = $rec.CompiledBinSize }
                }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$LiteralPath = "", [string[]]$Name = @())
                $null = $Path, $LiteralPath, $Name
                return $null
            } -Force
            Set-Item -Path "Function:\global:New-Item" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string]$ItemType = "", [switch]$Force)
                $null = $ItemType, $Force
                if ($Path -eq $enrollPath) { $rec.EnrollmentExists = $true }
                if ($Path -like "$provRootPath*") { $rec.ProvKeyExists = $true }
                return [PSCustomObject]@{ FullName = $Path }
            } -Force
            Set-Item -Path "Function:\global:Set-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string]$Name = "", [object]$Value = $null, [string]$Type = "", [switch]$Force)
                $null = $LiteralPath, $Path, $Name, $Value, $Type, $Force
            } -Force
            Set-Item -Path "Function:\global:Copy-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Destination = "", [switch]$Force)
                $null = $Force
                [void]$rec.CopiedFiles.Add([PSCustomObject]@{ Source = $LiteralPath; Dest = $Destination })
                if ($Destination -eq $mockBakBin) { $rec.HasBackup = $true }
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [switch]$Recurse, [switch]$Force)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Recurse, $Force
                if ($p -eq $mockOrigBin -and $rec.OrigBinLockedOnce) {
                    $rec.OrigBinLockedOnce = $false
                    throw [System.IO.IOException]::new("Mock handle lock on start2.bin")
                }
                if ($p -like '*LOCKED.tmp') {
                    throw [System.IO.IOException]::new("Mock temp file still locked")
                }
                [void]$rec.RemovedFiles.Add($p)
                if ($p -eq $mockOrigBin) { $rec.OrigBinPresent = $false }
                if ($p -eq $mockDefJson) { $rec.HasDefJson = $false }
            } -Force
            Set-Item -Path "Function:\global:Move-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Destination = "", [switch]$Force)
                $null = $Force
                [void]$rec.MovedFiles.Add([PSCustomObject]@{ Source = $LiteralPath; Dest = $Destination })
                if ($LiteralPath -eq $mockOrigBin) { $rec.OrigBinPresent = $false }
            } -Force
            Set-Item -Path "Function:\global:Set-Content" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Value = "", [string]$Encoding = "", [switch]$Force)
                $null = $Encoding, $Force
                [void]$rec.WrittenFiles.Add([PSCustomObject]@{ Path = $LiteralPath; Value = $Value })
                if ($LiteralPath -eq $mockDefJson) { $rec.HasDefJson = $true }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "CORE")
                $null = $SuccessOutput, $Module
                [void]$rec.StepCommands.Add($Command)
                if ($Command -match 'WinUltix\.AppActivator') {
                    # Simulate COM compilation result without invoking real StartMenuExperienceHost COM
                    $rec.OrigBinPresent = ($rec.CompiledBinSize -gt 0)
                    return "Mocked COM activation"
                }
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $rec.LastResult = Get-UltixTaskResult -Output $out -MarkerProperty "UltixStartMenuResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $resetRec = {
                $rec.GuiLogs.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
                $rec.StopProcs.Clear(); $rec.ExplorerRestarts.Clear(); $rec.StepCommands.Clear()
                $rec.CopiedFiles.Clear(); $rec.MovedFiles.Clear(); $rec.RemovedFiles.Clear(); $rec.WrittenFiles.Clear()
                $rec.LastResult = $null
            }

            # --- SM2: Apply happy path (hadEnrollmentBefore=$false, locked->evacuated start2.bin, %TEMP% cleanup, >1024B, Default User, standalone blank line) ---
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.HasPkg            = $true
            $rec.OrigBinPresent    = $true
            $rec.OrigBinLockedOnce = $true
            $rec.CompiledBinSize   = 2048
            $rec.HasBackup         = $false
            $rec.EnrollmentExists  = $false
            $rec.ProvKeyExists     = $false
            $rec.PolDevExists      = $false
            $rec.HasDefJson        = $false
            $rec.TempFiles         = @(
                [PSCustomObject]@{ FullName = (Join-Path -Path $env:TEMP -ChildPath "WinUltix_StartBin_OK.tmp");     Name = "WinUltix_StartBin_OK.tmp" }
                [PSCustomObject]@{ FullName = (Join-Path -Path $env:TEMP -ChildPath "WinUltix_StartBin_LOCKED.tmp"); Name = "WinUltix_StartBin_LOCKED.tmp" }
            )
            Clear-StartMenu -Operation "Apply"

            $sm2Res         = $rec.LastResult
            $sm2RemovedEnr  = (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Path -eq $enrollPath -and $_.Name -eq "" }).Count -eq 1)
            $sm2RemovedProv = (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Path -eq $provRootPath -and $_.Name -eq "" }).Count -eq 1)
            $sm2PolPropsDel = @($rec.RemRegCalls | Where-Object -FilterScript { $_.Path -eq $polDevPath -and $_.Name -in @("ConfigureStartPins", "ConfigureStartPins_ProviderSet", "ConfigureStartPins_WinningProvider") }).Count
            $sm2SavedSize   = (@($rec.SetRegCalls | Where-Object -FilterScript { $_.Path -eq "HKCU:\Software\WinUltix" -and $_.Name -eq "StartMenuClearedSize" -and $_.Value -eq 2048 }).Count -eq 1)
            $sm2DefWritten  = ($rec.WrittenFiles.Count -eq 1) -and ($rec.WrittenFiles[0].Path -eq $mockDefJson) -and ($rec.WrittenFiles[0].Value -match '"MSEdge"')
            $sm2EvacMoved   = ($rec.MovedFiles.Count -eq 1) -and ($rec.MovedFiles[0].Dest -like '*WinUltix_StartBin_*.tmp')
            $sm2TempWarn    = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match 'Temp start\*\.bin cleanup in %TEMP%: removed 1, 1 still locked' }).Count -eq 1)
            $sm2Standalone  = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -eq "")
            $sm2Ok = ($null -ne $sm2Res) -and ($sm2Res.ErrorCount -eq 0) -and ($sm2Res.Operation -eq "Apply") -and
                     ($sm2Res.ExplorerRestarted -eq $true) -and $sm2RemovedEnr -and $sm2RemovedProv -and ($sm2PolPropsDel -eq 3) -and
                     $sm2SavedSize -and $sm2DefWritten -and $sm2EvacMoved -and $sm2TempWarn -and $sm2Standalone -and
                     ($rec.ExplorerRestarts -contains "Z3_Registry")

            # --- SM3: Apply validation failure (start2.bin <= 1024 B) + hadEnrollmentBefore=$true guard + nested UltixSync no blank line ---
            & $resetRec
            $nestedSync = [hashtable]::Synchronized(@{
                Logs              = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress          = 0
                ExplorerRestarted = $false
            })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            $rec.HasPkg            = $true
            $rec.OrigBinPresent    = $true
            $rec.OrigBinLockedOnce = $false
            $rec.CompiledBinSize   = 512
            $rec.HasBackup         = $true
            $rec.EnrollmentExists  = $true
            $rec.ProvKeyExists     = $false
            $rec.PolDevExists      = $false
            $rec.TempFiles         = @()
            Clear-StartMenu -Operation "Apply"

            $sm3Res         = $rec.LastResult
            $sm3KeptEnroll  = (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Path -eq $enrollPath -and $_.Name -eq "" }).Count -eq 0)
            $sm3RemovedProv = (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Path -eq $provRootPath -and $_.Name -eq "" }).Count -eq 1)
            $sm3NoSizeSave  = (@($rec.SetRegCalls | Where-Object -FilterScript { $_.Name -eq "StartMenuClearedSize" }).Count -eq 0)
            $sm3SizeErrLog  = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Native start2\.bin compilation validation failed: 512 B \(expected > 1024 B\)' }).Count -eq 1)
            $sm3SumErrLog   = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[\!\] Start Menu reset finished with 1 error\(s\)\.' }).Count -eq 1)
            $sm3NestedNoBlk = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -ne "")
            $sm3Ok = ($null -ne $sm3Res) -and ($sm3Res.ErrorCount -eq 1) -and $sm3KeptEnroll -and $sm3RemovedProv -and
                     $sm3NoSizeSave -and $sm3SizeErrLog -and $sm3SumErrLog -and $sm3NestedNoBlk -and
                     ($nestedSync.ExplorerRestarted -eq $true)

            # --- SM4: Revert happy path (restores backup, removes Default User JSON, expKill.Exited->ExplorerRestarted, standalone vs nested blank line) ---
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.HasPkg     = $true
            $rec.HasBackup  = $true
            $rec.HasDefJson = $true
            Clear-StartMenu -Operation "Revert"

            $sm4Res        = $rec.LastResult
            $sm4Restored   = ($rec.CopiedFiles.Count -eq 1) -and ($rec.CopiedFiles[0].Source -eq $mockBakBin) -and ($rec.CopiedFiles[0].Dest -eq $mockOrigBin)
            $sm4RemDefJson = ($rec.RemovedFiles -contains $mockDefJson)
            $sm4ViewZero   = (@($rec.SetRegCalls | Where-Object -FilterScript { $_.Name -eq "AllAppsViewMode" -and $_.Value -eq 0 }).Count -eq 1)
            $sm4Standalone = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -eq "")

            & $resetRec
            $nestedRevSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0; ExplorerRestarted = $false })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedRevSync
            $rec.HasBackup  = $false
            $rec.HasDefJson = $false
            Clear-StartMenu -Operation "Revert"
            $sm4NestedNoBlk = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -ne "") -and ($nestedRevSync.ExplorerRestarted -eq $true)

            $sm4Ok = ($null -ne $sm4Res) -and ($sm4Res.ErrorCount -eq 0) -and ($sm4Res.Operation -eq "Revert") -and
                     ($sm4Res.ExplorerRestarted -eq $true) -and $sm4Restored -and $sm4RemDefJson -and $sm4ViewZero -and
                     $sm4Standalone -and $sm4NestedNoBlk

            # --- SM5: Missing StartMenuExperienceHost package guard (Apply + Revert) ---
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.HasPkg = $false
            Clear-StartMenu -Operation "Apply"
            $sm5ApplyOk = ($null -ne $rec.LastResult) -and ($rec.LastResult.ErrorCount -eq 1) -and
                          (-not $rec.LastResult.ExplorerRestarted) -and ($rec.StopProcs.Count -eq 0) -and ($rec.SetRegCalls.Count -eq 0)

            & $resetRec
            Clear-StartMenu -Operation "Revert"
            $sm5RevertOk = ($null -ne $rec.LastResult) -and ($rec.LastResult.ErrorCount -eq 1) -and
                           (-not $rec.LastResult.ExplorerRestarted) -and ($rec.StopProcs.Count -eq 0) -and ($rec.SetRegCalls.Count -eq 0)

            return [PSCustomObject]@{
                SM2Ok = $sm2Ok; SM2Detail = "EnrDel=$sm2RemovedEnr, PolProps=$sm2PolPropsDel/3, Size=$sm2SavedSize, Evac=$sm2EvacMoved, Temp=$sm2TempWarn, Def=$sm2DefWritten"
                SM3Ok = $sm3Ok; SM3Detail = "KeptEnr=$sm3KeptEnroll, SizeErr=$sm3SizeErrLog, NestedNoBlk=$sm3NestedNoBlk"
                SM4Ok = $sm4Ok; SM4Detail = "Restored=$sm4Restored, DefDel=$sm4RemDefJson, View0=$sm4ViewZero, BlkGate=$($sm4Standalone -and $sm4NestedNoBlk)"
                SM5Ok = ($sm5ApplyOk -and $sm5RevertOk)
            }
        }
    $smObj = if ($isoStartMenu.Output.Count -gt 0) { $isoStartMenu.Output[-1] } else { $null }
    Assert-UltixTest -Name "[SM2] Clear-StartMenu Apply: locked start2.bin evacuation, %TEMP% cleanup, >1024 B, MDM cleanup, Default User & standalone blank line" `
        -Condition ((-not $isoStartMenu.HadErrors) -and ($null -ne $smObj) -and $smObj.SM2Ok) `
        -Detail $(if ($isoStartMenu.HadErrors) { $isoStartMenu.Errors -join "; " } elseif ($null -ne $smObj) { $smObj.SM2Detail } else { "No result" })
    Assert-UltixTest -Name "[SM3] Clear-StartMenu Apply: flags <=1024 B failure, preserves pre-existing Enrollment (hadEnrollmentBefore) & gates nested blank line" `
        -Condition ((-not $isoStartMenu.HadErrors) -and ($null -ne $smObj) -and $smObj.SM3Ok) `
        -Detail $(if ($null -ne $smObj) { $smObj.SM3Detail } else { "" })
    Assert-UltixTest -Name "[SM4] Clear-StartMenu Revert: restores start2_backup.bin, removes Default User JSON, tracks expKill.Exited & gates UltixSync blank line" `
        -Condition ((-not $isoStartMenu.HadErrors) -and ($null -ne $smObj) -and $smObj.SM4Ok) `
        -Detail $(if ($null -ne $smObj) { $smObj.SM4Detail } else { "" })
    Assert-UltixTest -Name "[SM5] Clear-StartMenu Apply & Revert: aborts cleanly with ErrorCount=1 when StartMenuExperienceHost package is absent" `
        -Condition ((-not $isoStartMenu.HadErrors) -and ($null -ne $smObj) -and $smObj.SM5Ok)

    # ------------------------------------------
    # 5. ISOLATED DRY-RUNS: Get-PowerDisplayState & Invoke-ApplyPowerDisplay (Apply + Revert)
    # ------------------------------------------
    $isoPower = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-PowerDisplayState", "Invoke-ApplyPowerDisplay", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $guidStandby = "29f6c1db-86da-48c5-9fdb-f2b67b1f44da"
            $guidVideo   = "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e"
            $guidDisk    = "6738e2c4-e8a5-4a42-b16a-e040e769756e"
            $guidUsb     = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"
            $guidPcie    = "ee12f906-d277-404b-b6da-e5fa1a576df5"
            $guidCabc    = "aded5e82-b909-4619-9949-f5d71dac0bcb"

            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                ExeCalls      = [System.Collections.Generic.List[PSCustomObject]]::new()
                SetRegCalls   = [System.Collections.Generic.List[PSCustomObject]]::new()
                RemRegCalls   = [System.Collections.Generic.List[PSCustomObject]]::new()
                LastResult    = $null
                MockHiber     = 1
                MockCabcReg   = $null
                MockAcMap     = @{}
                ExeExitPicker = { param([string]$FilePath, [string[]]$Arguments) $null = $FilePath, $Arguments; return 0 }
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($p -like '*\Control\Power') { return [PSCustomObject]@{ HibernateEnabled = $rec.MockHiber } }
                if ($p -like '*\Control\GraphicsDrivers') { return [PSCustomObject]@{ DisableCABC = $rec.MockCabcReg } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-UltixPowerAcIndex" -Value {
                param([string]$SettingGuid, [string]$SubGroupGuid = "SUB_PROCESSOR", [switch]$IncludeHidden)
                $null = $SubGroupGuid, $IncludeHidden
                if ($rec.MockAcMap.ContainsKey($SettingGuid)) { return $rec.MockAcMap[$SettingGuid] }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "CORE", [switch]$CaptureOutput)
                $null = $CaptureOutput
                [void]$rec.ExeCalls.Add([PSCustomObject]@{ FilePath = $FilePath; Args = @($Arguments); ArgLine = ($Arguments -join " "); Module = $Module })
                return (& $rec.ExeExitPicker $FilePath $Arguments)
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                [void]$rec.SetRegCalls.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                [void]$rec.RemRegCalls.Add([PSCustomObject]@{ Path = $Path; Name = $Name; IgnoreMissing = $IgnoreMissing.IsPresent; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $UltixSync -and $null -ne $UltixSync.Logs) {
                    $ln = $null
                    while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                }
                $rec.LastResult = Get-UltixTaskResult -Output $out -MarkerProperty "UltixPowerResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # --- PD1: Get-PowerDisplayState (7 points: defaults -> 7/7 detected; optimized + Video=0/3600 + absent CABC GUID) ---
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.MockHiber   = 1
            $rec.MockCabcReg = $null
            $rec.MockAcMap   = @{
                $guidStandby = 1800; $guidVideo = 900; $guidDisk = 1200; $guidUsb = 1; $guidPcie = 2; $guidCabc = 1
            }
            $all7 = @(Get-PowerDisplayState)
            $hiberCnt = @($all7 | Where-Object -FilterScript { $_.ActionData.Type -eq "Hiber" }).Count
            $pcfgCnt  = @($all7 | Where-Object -FilterScript { $_.ActionData.Type -eq "PowerCfg" }).Count
            $cabcCnt  = @($all7 | Where-Object -FilterScript { $_.ActionData.Type -eq "CABC" }).Count
            $detDef   = @($all7 | Where-Object -FilterScript { $_.IsDetected }).Count

            $rec.MockHiber   = 0
            $rec.MockCabcReg = 1
            $rec.MockAcMap   = @{
                $guidStandby = 0; $guidVideo = 3600; $guidDisk = 0; $guidUsb = 0; $guidPcie = 0; $guidCabc = $null
            }
            $opt3600 = @(Get-PowerDisplayState)
            $detOpt1 = @($opt3600 | Where-Object -FilterScript { $_.IsDetected }).Count

            $rec.MockAcMap[$guidVideo] = 0
            $rec.MockCabcReg           = $null
            $optZeroVidNoCabcReg = @(Get-PowerDisplayState)
            $vidZeroOk = -not ($optZeroVidNoCabcReg[2].IsDetected)
            $cabcNeedsReg = ($optZeroVidNoCabcReg[6].IsDetected)
            $pd1Ok = ($all7.Count -eq 7) -and ($hiberCnt -eq 1) -and ($pcfgCnt -eq 5) -and ($cabcCnt -eq 1) -and
                     ($detDef -eq 7) -and ($detOpt1 -eq 0) -and $vidZeroOk -and $cabcNeedsReg

            # --- PD2: Apply all 7 points (CABC GUID present, all exit codes = 0, standalone blank line) ---
            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.MockAcMap[$guidCabc] = 1
            $rec.ExeExitPicker = { param([string]$FilePath, [string[]]$Arguments) $null = $FilePath, $Arguments; return 0 }
            Invoke-ApplyPowerDisplay -SelectedItems $all7 -Operation "Apply"

            $pd2Hiber   = (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/hibernate off" }).Count -eq 1)
            $pd2AcCalls = @($rec.ExeCalls | Where-Object -FilterScript { $_.Args[0] -eq "/setacvalueindex" }).Count
            $pd2DcCalls = @($rec.ExeCalls | Where-Object -FilterScript { $_.Args[0] -eq "/setdcvalueindex" }).Count
            $pd2Active  = (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/setactive SCHEME_CURRENT" }).Count -eq 1)
            $pd2CabcReg = (@($rec.SetRegCalls | Where-Object -FilterScript { $_.Name -eq "DisableCABC" -and $_.Value -eq 1 }).Count -eq 1)
            $pd2AllZ3   = (@($rec.ExeCalls | Where-Object -FilterScript { $_.Module -ne "Z3_Registry" }).Count -eq 0)
            $pd2Blank   = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -eq "")
            $pd2Sum     = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match 'Power & Display subsystem configuration completed \(Apply\)\.' }).Count -eq 1)
            $pd2Ok = ($null -ne $rec.LastResult) -and ($rec.LastResult.ErrorCount -eq 0) -and ($rec.LastResult.Operation -eq "Apply") -and
                     $pd2Hiber -and ($pd2AcCalls -eq 6) -and ($pd2DcCalls -eq 6) -and $pd2Active -and $pd2CabcReg -and $pd2AllZ3 -and $pd2Blank -and $pd2Sum

            # --- PD3: Revert all 7 points (CABC GUID present, exit codes = 0, nested UltixSync suppresses blank line) ---
            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            $nestedPwrSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedPwrSync
            $rec.MockAcMap[$guidCabc] = 0
            Invoke-ApplyPowerDisplay -SelectedItems $all7 -Operation "Revert"

            $pd3Hiber   = (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/hibernate on" }).Count -eq 1)
            $pd3AcCalls = @($rec.ExeCalls | Where-Object -FilterScript { $_.Args[0] -eq "/setacvalueindex" }).Count
            $pd3DcCalls = @($rec.ExeCalls | Where-Object -FilterScript { $_.Args[0] -eq "/setdcvalueindex" }).Count
            $pd3PcieDc  = (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/setdcvalueindex SCHEME_CURRENT 501a4d13-42af-4429-9fd1-a8218c268e20 $guidPcie 2" }).Count -eq 1)
            $pd3CabcRem = (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Name -eq "DisableCABC" -and $_.IgnoreMissing }).Count -eq 1)
            $pd3Active  = (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/setactive SCHEME_CURRENT" }).Count -eq 1)
            $pd3NoBlank = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -ne "")
            $pd3Ok = ($null -ne $rec.LastResult) -and ($rec.LastResult.ErrorCount -eq 0) -and ($rec.LastResult.Operation -eq "Revert") -and
                     $pd3Hiber -and ($pd3AcCalls -eq 6) -and ($pd3DcCalls -eq 6) -and $pd3PcieDc -and $pd3CabcRem -and $pd3Active -and $pd3NoBlank

            # --- PD4: CABC when GUID does NOT exist in power plan (Apply + Revert skip powercfg CABC, still toggle DisableCABC reg) ---
            $cabcOnly = @($all7 | Where-Object -FilterScript { $_.ActionData.Type -eq "CABC" })
            $rec.MockAcMap[$guidCabc] = $null
            Set-Variable -Name "UltixSync" -Scope Global -Value $null

            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            Invoke-ApplyPowerDisplay -SelectedItems $cabcOnly -Operation "Apply"
            $pd4ApplyOk = ($rec.LastResult.ErrorCount -eq 0) -and
                          (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -match [regex]::Escape($guidCabc) }).Count -eq 0) -and
                          (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/setactive SCHEME_CURRENT" }).Count -eq 1) -and
                          (@($rec.SetRegCalls | Where-Object -FilterScript { $_.Name -eq "DisableCABC" -and $_.Value -eq 1 }).Count -eq 1)

            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            Invoke-ApplyPowerDisplay -SelectedItems $cabcOnly -Operation "Revert"
            $pd4RevertOk = ($rec.LastResult.ErrorCount -eq 0) -and
                           (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -match [regex]::Escape($guidCabc) }).Count -eq 0) -and
                           (@($rec.ExeCalls | Where-Object -FilterScript { $_.ArgLine -eq "/setactive SCHEME_CURRENT" }).Count -eq 1) -and
                           (@($rec.RemRegCalls | Where-Object -FilterScript { $_.Name -eq "DisableCABC" -and $_.IgnoreMissing }).Count -eq 1)

            # --- PD5: Full powercfg.exe exit-code checking (ecHiber, ecAc, ecDc, CABC ecDc, ecActive -> ErrorCount=5) + CABC revert fail & catch path ---
            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            $rec.MockAcMap[$guidCabc] = 1
            $rec.ExeExitPicker = {
                param([string]$FilePath, [string[]]$Arguments)
                $null = $FilePath
                $line = $Arguments -join " "
                if ($line -eq "/hibernate off") { return 1 }
                if ($Arguments[0] -eq "/setacvalueindex" -and $line -match [regex]::Escape($guidStandby)) { return 1 }
                if ($Arguments[0] -eq "/setdcvalueindex" -and $line -match [regex]::Escape($guidDisk))    { return 87 }
                if ($Arguments[0] -eq "/setdcvalueindex" -and $line -match [regex]::Escape($guidCabc))    { return 1 }
                if ($line -eq "/setactive SCHEME_CURRENT") { return 1 }
                return 0
            }
            Invoke-ApplyPowerDisplay -SelectedItems $all7 -Operation "Apply"
            $applyErrRes = $rec.LastResult
            $errLogs5    = @($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\]' }).Count
            $sumErr5     = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[\!\] Power & Display subsystem configuration finished with 5 error\(s\) \(Apply\)\.' }).Count -eq 1)

            # CABC Revert non-zero exit code + thrown powercfg launch error in catch block
            $rec.GuiLogs.Clear(); $rec.ExeCalls.Clear(); $rec.SetRegCalls.Clear(); $rec.RemRegCalls.Clear()
            $rec.ExeExitPicker = {
                param([string]$FilePath, [string[]]$Arguments)
                $null = $FilePath
                $line = $Arguments -join " "
                if ($Arguments[0] -eq "/setacvalueindex" -and $line -match [regex]::Escape($guidCabc)) { return 5 }
                if ($line -eq "/setactive SCHEME_CURRENT") { throw [System.InvalidOperationException]::new("Mock powercfg launch fail") }
                return 0
            }
            Invoke-ApplyPowerDisplay -SelectedItems $cabcOnly -Operation "Revert"
            $revErrRes   = $rec.LastResult
            $revCabcLog  = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] powercfg CABC revert failed' }).Count -eq 1)
            $revCatchLog = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Failed to activate power scheme' }).Count -eq 1)
            $revErrOk    = ($null -ne $revErrRes) -and ($revErrRes.ErrorCount -eq 2) -and $revCabcLog -and $revCatchLog

            $pd5Ok = ($null -ne $applyErrRes) -and ($applyErrRes.ErrorCount -eq 5) -and ($errLogs5 -eq 5) -and $sumErr5 -and $revErrOk

            return [PSCustomObject]@{
                PD1Ok = $pd1Ok; PD1Detail = "Count=$($all7.Count) [1H/5P/1C], DefDet=$detDef, OptDet=$detOpt1"
                PD2Ok = $pd2Ok; PD2Detail = "AC=$pd2AcCalls, DC=$pd2DcCalls, Hiber=$pd2Hiber, Active=$pd2Active, Blank=$pd2Blank"
                PD3Ok = $pd3Ok; PD3Detail = "AC=$pd3AcCalls, DC=$pd3DcCalls, PcieDc=$pd3PcieDc, NoBlank=$pd3NoBlank"
                PD4Ok = ($pd4ApplyOk -and $pd4RevertOk)
                PD5Ok = $pd5Ok; PD5Detail = "ApplyErr=$(if($applyErrRes){$applyErrRes.ErrorCount}else{'null'})/5, ErrLogs=$errLogs5, RevertCatchOk=$revErrOk"
            }
        }
    $pwObj = if ($isoPower.Output.Count -gt 0) { $isoPower.Output[-1] } else { $null }
    Assert-UltixTest -Name "[PD1] Get-PowerDisplayState audits all 7 points (Hiber, 5x PowerCfg, CABC) across default, optimized & absent-CABC states" `
        -Condition ((-not $isoPower.HadErrors) -and ($null -ne $pwObj) -and $pwObj.PD1Ok) `
        -Detail $(if ($isoPower.HadErrors) { $isoPower.Errors -join "; " } elseif ($null -ne $pwObj) { $pwObj.PD1Detail } else { "No result" })
    Assert-UltixTest -Name "[PD2] Invoke-ApplyPowerDisplay Apply: enforces all 7 points, activates scheme & emits standalone blank line" `
        -Condition ((-not $isoPower.HadErrors) -and ($null -ne $pwObj) -and $pwObj.PD2Ok) `
        -Detail $(if ($null -ne $pwObj) { $pwObj.PD2Detail } else { "" })
    Assert-UltixTest -Name "[PD3] Invoke-ApplyPowerDisplay Revert: restores defaults (incl. PCIe DC=2 & DisableCABC removal) & gates nested blank line" `
        -Condition ((-not $isoPower.HadErrors) -and ($null -ne $pwObj) -and $pwObj.PD3Ok) `
        -Detail $(if ($null -ne $pwObj) { $pwObj.PD3Detail } else { "" })
    Assert-UltixTest -Name "[PD4] Invoke-ApplyPowerDisplay CABC: skips powercfg when GUID is absent in power plan while still toggling DisableCABC" `
        -Condition ((-not $isoPower.HadErrors) -and ($null -ne $pwObj) -and $pwObj.PD4Ok)
    Assert-UltixTest -Name "[PD5] Invoke-ApplyPowerDisplay validates ecHiber/ecAc/ecDc/CABC/ecActive exit codes (ErrorCount=5) & revert/catch error accounting" `
        -Condition ((-not $isoPower.HadErrors) -and ($null -ne $pwObj) -and $pwObj.PD5Ok) `
        -Detail $(if ($null -ne $pwObj) { $pwObj.PD5Detail } else { "" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 06_Z3_Registry" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
