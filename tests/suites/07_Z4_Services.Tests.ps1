# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 07: Z4_SERVICES MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z4_Services.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero Registry/SCM/TaskScheduler/Startup Mutations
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

Initialize-UltixTestSuite -Name "07_Z4_Services" -Tier "Mock" -FailFast:$FailFast

function Get-Z4AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

try {
    $root   = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $z4Path = Join-Path -Path (Join-Path -Path $root -ChildPath "src\Modules") -ChildPath "Z4_Services.ps1"
    $z4Raw  = [System.IO.File]::ReadAllText($z4Path, [System.Text.UTF8Encoding]::new($false))
    $z4Ast  = (Test-UltixAstString -Content $z4Raw).Ast

    $fnSvcAudit     = Get-Z4AstFunction -RootAst $z4Ast -Name "Invoke-ServicesAudit"
    $fnTaskWritable = Get-Z4AstFunction -RootAst $z4Ast -Name "Test-UltixTaskAdminWritable"
    $fnApplyTasks   = Get-Z4AstFunction -RootAst $z4Ast -Name "Invoke-ApplyTasks"
    $fnSvcConfig    = Get-Z4AstFunction -RootAst $z4Ast -Name "Set-UltixServiceStartConfig"
    $fnApplySvcs    = Get-Z4AstFunction -RootAst $z4Ast -Name "Invoke-ApplyServices"
    $fnSvcWorker    = Get-Z4AstFunction -RootAst $z4Ast -Name "Get-SystemServicesTable_Worker"
    $fnSvcGrid      = Get-Z4AstFunction -RootAst $z4Ast -Name "Show-ServicesGrid"
    $fnStartupWork  = Get-Z4AstFunction -RootAst $z4Ast -Name "Get-StartupState_Worker"
    $fnStartupGrid  = Get-Z4AstFunction -RootAst $z4Ast -Name "Show-StartupGrid"
    $fnTasksGrid    = Get-Z4AstFunction -RootAst $z4Ast -Name "Show-TasksGrid"

    # ------------------------------------------
    # 1. STATIC DOMAIN CONTRACTS (Z4_SERVICES.PS1)
    # ------------------------------------------

    # 1a. Font cache hygiene (zero local System.Drawing.Font allocations) & modal/GDI disposal across grids
    $directFontAllocs = @([regex]::Matches($z4Raw, 'New-Object\s+System\.Drawing\.Font\b'))
    $svcGridText      = if ($null -ne $fnSvcGrid) { $fnSvcGrid.Extent.Text } else { "" }
    $tasksGridText    = if ($null -ne $fnTasksGrid) { $fnTasksGrid.Extent.Text } else { "" }
    $startupGridText  = if ($null -ne $fnStartupGrid) { $fnStartupGrid.Extent.Text } else { "" }

    $svcModalLifecycle = ($svcGridText -match '\bNew-UltixModalDialog\b') -and
                         ($svcGridText -match '\bShow-UltixModalDialog\b') -and
                         ($svcGridText -notmatch '\$modal\.ShowDialog\s*\(') -and
                         ($svcGridText -match '\$svcCtxMenu\.Dispose\(\)') -and
                         ($svcGridText -match '\$modal\.Dispose\(\)')
    $scmButtons        = @("Start", "Stop", "Set Automatic", "Set Manual", "Set Disabled")
    $missingScmBtns    = @($scmButtons | Where-Object -FilterScript { $svcGridText -notmatch ('\.Text\s*=\s*"' + [regex]::Escape($_) + '"') })
    $gridsDelegateOk   = ($tasksGridText -match '\bShow-UltixGridModal\b') -and ($startupGridText -match '\bShow-UltixGridModal\b')
    Assert-UltixTest -Name "[Static 1a] Grids use central font cache (zero local Font allocs), modal/ContextMenu .Dispose() & 5 SCM buttons" `
        -Condition (($directFontAllocs.Count -eq 0) -and $svcModalLifecycle -and ($missingScmBtns.Count -eq 0) -and $gridsDelegateOk) `
        -Detail "DirectFontAllocs=$($directFontAllocs.Count), SvcModalDispose=$svcModalLifecycle, MissingScm=[$($missingScmBtns -join ',')], GridDelegates=$gridsDelegateOk"

    # 1b. Deterministic .Dispose() of ServiceController & RegistryKey handles across Z4
    $auditDisposeOk = ($null -ne $fnSvcAudit) -and
                      ($fnSvcAudit.Extent.Text -match '\$svcKey\.Dispose\(\)') -and
                      ($fnSvcAudit.Extent.Text -match '\$svcRoot\.Dispose\(\)') -and
                      ($fnSvcAudit.Extent.Text -match 'UserServiceFlags')

    $aclTryDisposeOk = $false
    $aclFailClosedOk = $false
    if ($null -ne $fnTaskWritable) {
        $aclCatches      = @($fnTaskWritable.FindAll({ param($n) $n -is [System.Management.Automation.Language.CatchClauseAst] }, $true))
        $aclFailClosedOk = ($aclCatches.Count -eq 1) -and ($aclCatches[0].Body.Statements.Count -gt 0) -and ($aclCatches[0].Body.Extent.Text -match 'return\s+\$false')
        $aclTryDisposeOk = ($fnTaskWritable.Extent.Text -match '\$treeKey\.Dispose\(\)')
    }

    $cfgSubDisposeOk = ($null -ne $fnSvcConfig) -and
                       (@($fnSvcConfig.FindAll({
                           param($n)
                           $n -is [System.Management.Automation.Language.TryStatementAst] -and
                           $null -ne $n.Finally -and
                           $n.Finally.Extent.Text -match '\$sub\.Dispose\(\)'
                       }, $true)).Count -ge 1)

    $workerDisposeOk = $false
    if ($null -ne $fnSvcWorker) {
        $outerTry = $fnSvcWorker.Body.EndBlock.Statements |
            Where-Object -FilterScript { $_ -is [System.Management.Automation.Language.TryStatementAst] } |
            Select-Object -First 1
        if ($null -ne $outerTry -and $null -ne $outerTry.Finally) {
            $tryStart = $outerTry.Body.Extent.StartOffset
            $tryEnd   = $outerTry.Body.Extent.EndOffset
            $openCalls = @($fnSvcWorker.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Member.Extent.Text -eq "OpenSubKey"
            }, $true))
            $getSvcCalls = @($fnSvcWorker.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Get-Service"
            }, $true))
            $insideTry = ($openCalls.Count -gt 0) -and ($getSvcCalls.Count -gt 0) -and
                         (@($openCalls | Where-Object -FilterScript { $_.Extent.StartOffset -lt $tryStart -or $_.Extent.EndOffset -gt $tryEnd }).Count -eq 0) -and
                         (@($getSvcCalls | Where-Object -FilterScript { $_.Extent.StartOffset -lt $tryStart -or $_.Extent.EndOffset -gt $tryEnd }).Count -eq 0)
            $finTxt = $outerTry.Finally.Extent.Text
            $workerDisposeOk = $insideTry -and ($finTxt -match '\$s\.Dispose\(\)') -and ($finTxt -match '\$svcRoot\.Dispose\(\)') -and ($fnSvcWorker.Extent.Text -match '\$sKey\.Dispose\(\)')
        }
    }

    $localStatusDisposeOk = $false
    if ($null -ne $fnSvcGrid) {
        $fnLocalStatus = Get-Z4AstFunction -RootAst $fnSvcGrid -Name "Get-LocalServiceStatus"
        if ($null -ne $fnLocalStatus) {
            $localStatusDisposeOk = (@($fnLocalStatus.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.TryStatementAst] -and
                $null -ne $n.Finally -and
                $n.Finally.Extent.Text -match '\$sc\.Dispose\(\)'
            }, $true)).Count -ge 1)
        }
    }

    Assert-UltixTest -Name "[Static 1b] Deterministic .Dispose() of ServiceController/RegistryKey handles & fail-closed TaskCache ACL check" `
        -Condition ($auditDisposeOk -and $aclTryDisposeOk -and $aclFailClosedOk -and $cfgSubDisposeOk -and $workerDisposeOk -and $localStatusDisposeOk) `
        -Detail "Audit=$auditDisposeOk, TaskAcl=$aclTryDisposeOk/$aclFailClosedOk, ConfigSub=$cfgSubDisposeOk, Worker=$workerDisposeOk, LocalStatus=$localStatusDisposeOk"

    # 1c. Centralized Set-UltixServiceStartConfig delegation, OrderedDictionary.Contains() & error-handling discipline
    $applyDelegates  = ($null -ne $fnApplySvcs) -and ($fnApplySvcs.Extent.Text -match '\bSet-UltixServiceStartConfig\b') -and
                       ($fnApplySvcs.Extent.Text -notmatch 'UserServiceFlags') -and ($fnApplySvcs.Extent.Text -notmatch 'WaaSMedicSvc\|DoSvc')
    $gridHelperCalls = if ($null -ne $fnSvcGrid) { ([regex]::Matches($svcGridText, '\bSet-UltixServiceStartConfig\b')).Count } else { 0 }
    $gridDelegates   = ($gridHelperCalls -ge 2) -and ($svcGridText -notmatch 'UserServiceFlags') -and ($svcGridText -notmatch 'Remove-UltixRegItem[^\r\n]*DelayedAutostart')

    $errorTagIssues = [System.Collections.Generic.List[string]]::new()
    foreach ($pair in @(
        @{ Name = "Invoke-ApplyTasks";    Ast = $fnApplyTasks }
        @{ Name = "Invoke-ApplyServices"; Ast = $fnApplySvcs }
    )) {
        if ($null -eq $pair.Ast) {
            [void]$errorTagIssues.Add("$($pair.Name): missing")
            continue
        }
        $catches = @($pair.Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CatchClauseAst] }, $true))
        if ($catches.Count -eq 0) {
            [void]$errorTagIssues.Add("$($pair.Name): 0 catches")
        } else {
            $bad = @($catches | Where-Object -FilterScript { ($_.Extent.Text -notmatch '\[ERROR\]') -or ($_.Extent.Text -match '\[\!\]') })
            if ($bad.Count -gt 0) { [void]$errorTagIssues.Add("$($pair.Name): catch without [ERROR]") }
        }
    }

    $svcActionAssign = if ($null -ne $fnSvcGrid) {
        $fnSvcGrid.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$state.InvokeServiceAction'
        }, $true)
    } else { $null }
    $svcActionCatches = @(if ($null -ne $svcActionAssign) {
        $svcActionAssign.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.CatchClauseAst] }, $true)
    })
    $badSvcActionCatch = @($svcActionCatches | Where-Object -FilterScript { ($_.Extent.Text -notmatch '\[ERROR\]') -or ($_.Extent.Text -match '\[\!\]') })
    if ($svcActionCatches.Count -eq 0 -or $badSvcActionCatch.Count -gt 0) {
        [void]$errorTagIssues.Add("Show-ServicesGrid.InvokeServiceAction: catches=$($svcActionCatches.Count), bad=$($badSvcActionCatch.Count)")
    }

    $clipInvokes = @(if ($null -ne $fnSvcGrid) {
        $fnSvcGrid.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $n.Member.Extent.Text -eq "SetText" -and
            $n.Expression.Extent.Text -match 'Clipboard'
        }, $true)
    })
    $clipOk = ($clipInvokes.Count -ge 2)
    foreach ($ci in $clipInvokes) {
        $p = $ci.Parent
        while ($null -ne $p -and $p -isnot [System.Management.Automation.Language.TryStatementAst]) { $p = $p.Parent }
        if ($null -eq $p -or $p.CatchClauses.Count -eq 0 -or $p.CatchClauses[0].Body.Statements.Count -eq 0 -or $p.CatchClauses[0].Body.Extent.Text -notmatch 'Write-GUI') {
            $clipOk = $false
            break
        }
    }

    $startupWorkTxt  = if ($null -ne $fnStartupWork) { $fnStartupWork.Extent.Text } else { "" }
    $startupRegMapOk = (([regex]::Matches($startupWorkTxt, '\bGet-UltixRegValueMap\b')).Count -ge 2) -and
                       ($startupWorkTxt -match '\$cachedMap\.Contains\(') -and
                       ($startupWorkTxt -notmatch '\$cachedMap\.ContainsKey\(')

    $gridEmptyCatches = [System.Collections.Generic.List[string]]::new()
    foreach ($gEntry in @(
        @{ Name = "Show-ServicesGrid"; Ast = $fnSvcGrid }
        @{ Name = "Show-TasksGrid";    Ast = $fnTasksGrid }
        @{ Name = "Show-StartupGrid";  Ast = $fnStartupGrid }
    )) {
        if ($null -eq $gEntry.Ast) {
            [void]$gridEmptyCatches.Add("$($gEntry.Name): missing")
            continue
        }
        $ecList = @($gEntry.Ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CatchClauseAst] -and $n.Body.Statements.Count -eq 0
        }, $true))
        if ($ecList.Count -gt 0) {
            [void]$gridEmptyCatches.Add("$($gEntry.Name): $($ecList.Count) empty catch")
        }
    }

    Assert-UltixTest -Name "[Static 1c] Centralized Set-UltixServiceStartConfig delegation, OrderedDictionary.Contains() & zero silent catches" `
        -Condition ($applyDelegates -and $gridDelegates -and ($errorTagIssues.Count -eq 0) -and $clipOk -and $startupRegMapOk -and ($gridEmptyCatches.Count -eq 0)) `
        -Detail "ApplyDel=$applyDelegates, GridDel=$gridDelegates ($gridHelperCalls), ClipCatch=$clipOk, StartupOrd=$startupRegMapOk, ErrIssues=[$($errorTagIssues -join '; ')], EmptyGridCatch=[$($gridEmptyCatches -join '; ')]"

    # 1d. Consistent $okCount/$skipCount/$failCount accounting & Get-UltixTaskResult across all 5 Z4 handlers
    $handlerSpecs = @(
        @{ Name = "Invoke-ApplyTasks";    Ast = $fnApplyTasks;  Marker = "UltixApplyTasksSummary";    Props = @("Ok", "Failed", "TiSkip");                  NeedsTrailGuard = $true }
        @{ Name = "Invoke-ApplyServices"; Ast = $fnApplySvcs;   Marker = "UltixApplyServicesSummary"; Props = @("Ok", "Skipped", "Failed", "LivePending");  NeedsTrailGuard = $true }
        @{ Name = "Show-ServicesGrid";    Ast = $fnSvcGrid;     Marker = "UltixSvcGridSummary";       Props = @("Mode", "Ok", "Failed", "LivePending");     NeedsTrailGuard = $false }
        @{ Name = "Show-StartupGrid";     Ast = $fnStartupGrid; Marker = "UltixStartupSummary";       Props = @("Ok", "Skipped", "Failed");                 NeedsTrailGuard = $false }
        @{ Name = "Show-TasksGrid";       Ast = $fnTasksGrid;   Marker = "UltixTasksSummary";         Props = @("Ok", "Failed");                            NeedsTrailGuard = $false }
    )
    $summaryIssues = [System.Collections.Generic.List[string]]::new()
    foreach ($spec in $handlerSpecs) {
        if ($null -eq $spec.Ast) {
            [void]$summaryIssues.Add("$($spec.Name): missing")
            continue
        }
        $txt = $spec.Ast.Extent.Text
        $pat = 'Get-UltixTaskResult\s+-Output\s+\$taskOut\s+-MarkerProperty\s+"' + [regex]::Escape($spec.Marker) + '"'
        if ($txt -notmatch $pat) {
            [void]$summaryIssues.Add("$($spec.Name): missing Get-UltixTaskResult($($spec.Marker))")
        }
        if ($txt -notmatch ([regex]::Escape($spec.Marker) + '\s*=\s*\$true')) {
            [void]$summaryIssues.Add("$($spec.Name): missing marker emitter $($spec.Marker)")
        }
        foreach ($prop in $spec.Props) {
            if ($txt -notmatch ("(?m)^\s*" + [regex]::Escape($prop) + "\s*=\s*\$")) {
                [void]$summaryIssues.Add("$($spec.Name): missing counter property $prop")
            }
        }
        if ($spec.NeedsTrailGuard) {
            if ($txt -notmatch '\$trail\s*=\s*if\s*\(\$null\s+-eq\s+\$UltixSync\)') {
                [void]$summaryIssues.Add("$($spec.Name): missing UltixSync trailing newline guard")
            }
        }
    }
    Assert-UltixTest -Name "[Static 1d] All 5 Z4 async handlers enforce Get-UltixTaskResult & consistent Ok/Skip/Fail summary counters" `
        -Condition ($summaryIssues.Count -eq 0) `
        -Detail $(if ($summaryIssues.Count -eq 0) { "5/5 handlers verified" } else { $summaryIssues -join " | " })

    # ------------------------------------------
    # 2. LOAD Z4_SERVICES & VERIFY PROFILE CATALOG CONTRACTS (HERMETIC)
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        [void](Import-UltixModuleFunctions -RepoRoot $root -FunctionNames @("Get-UltixTaskResult"))
        . $z4Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Loaded Z4_Services.ps1 and auto-discovered Get-UltixTaskResult cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z4_Services behavioral tests after load failure.")
    }

    # Extract $criticalServices regex from Get-SystemServicesTable_Worker AST for cross-contract safety verification
    $critSvcRegex = ""
    if ($null -ne $fnSvcWorker) {
        $critAssign = $fnSvcWorker.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.Left.VariablePath.UserPath -eq "criticalServices"
        }, $true)
        if ($null -ne $critAssign -and $critAssign.Right.Expression -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
            $critSvcRegex = [string]$critAssign.Right.Expression.Value
        }
    }

    $catalogIso = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-ServicesState_Light", "Get-ServicesState_Heavy", "Get-TelemetryTasksState") `
        -Variables @{ CritRegex = $critSvcRegex } `
        -ScriptBlock {
            Set-StrictMode -Off

            # Pass-through mock so catalog inspection never touches HKLM:\SYSTEM\CurrentControlSet\Services
            Set-Item -Path "Function:\global:Invoke-ServicesAudit" -Value {
                param([array]$Rules)
                return @($Rules)
            } -Force

            $light = @(Get-ServicesState_Light)
            $heavy = @(Get-ServicesState_Heavy)

            $validateProfile = {
                param([string]$Label, [array]$Rules)
                $issues   = [System.Collections.Generic.List[string]]::new()
                $seenName = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $seenDisp = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $optIns   = [System.Collections.Generic.List[string]]::new()
                $critHits = [System.Collections.Generic.List[string]]::new()
                $byName   = @{}

                foreach ($r in $Rules) {
                    $svcName = [string]$r.Name
                    $disp    = [string]$r.UIDisplayName
                    if ([string]::IsNullOrWhiteSpace($svcName)) { [void]$issues.Add("${Label}: empty Name") }
                    if ([string]::IsNullOrWhiteSpace($disp))    { [void]$issues.Add("${Label}: empty UIDisplayName for '$svcName'") }
                    if (-not $seenName.Add($svcName))           { [void]$issues.Add("${Label}: duplicate Name '$svcName'") }
                    if (-not $seenDisp.Add($disp))              { [void]$issues.Add("${Label}: duplicate UIDisplayName '$disp'") }

                    $exp = $r.ExpectedStart
                    $def = $r.DefaultStart
                    if ($null -eq $exp -or ($exp -notin @(2, 3, 4))) { [void]$issues.Add("${Label}::${svcName} invalid ExpectedStart '$exp'") }
                    if ($null -eq $def -or ($def -notin @(2, 3)))    { [void]$issues.Add("${Label}::${svcName} invalid DefaultStart '$def'") }
                    if ($null -ne $exp -and $null -ne $def -and ([int]$exp -eq [int]$def)) {
                        [void]$issues.Add("${Label}::${svcName} ExpectedStart equals DefaultStart ($exp)")
                    }
                    if (-not [string]::IsNullOrWhiteSpace($CritRegex) -and ($svcName -match $CritRegex)) {
                        [void]$critHits.Add("${Label}::${svcName}")
                    }
                    if ($r.ContainsKey("OptIn") -and $r.OptIn -eq $true) {
                        [void]$optIns.Add($svcName)
                    }
                    $byName[$svcName.ToLowerInvariant()] = $r
                }

                return [PSCustomObject]@{
                    Count    = $Rules.Count
                    Issues   = @($issues)
                    OptIns   = @($optIns)
                    CritHits = @($critHits)
                    ByName   = $byName
                }
            }

            $lRes = & $validateProfile "Light" $light
            $hRes = & $validateProfile "Heavy" $heavy

            $subsetIssues = [System.Collections.Generic.List[string]]::new()
            foreach ($lr in $light) {
                $lk = ([string]$lr.Name).ToLowerInvariant()
                if (-not $hRes.ByName.ContainsKey($lk)) {
                    [void]$subsetIssues.Add("Light service '$($lr.Name)' missing from Heavy")
                } else {
                    $hr = $hRes.ByName[$lk]
                    if ([int]$lr.ExpectedStart -ne [int]$hr.ExpectedStart -or [int]$lr.DefaultStart -ne [int]$hr.DefaultStart) {
                        [void]$subsetIssues.Add("Start mismatch for '$($lr.Name)' (Light=$($lr.ExpectedStart)/$($lr.DefaultStart) vs Heavy=$($hr.ExpectedStart)/$($hr.DefaultStart))")
                    }
                }
            }

            $doSvcRule = $hRes.ByName["dosvc"]
            $doSvcOk   = ($null -ne $doSvcRule) -and ($doSvcRule.ExpectedStart -eq 3) -and ($doSvcRule.DefaultStart -eq 2) -and ($doSvcRule.OptIn -eq $true)

            $waasRule  = $hRes.ByName["waasmedicsvc"]
            $waasOk    = ($null -ne $waasRule) -and ($waasRule.ExpectedStart -eq 4) -and ($waasRule.DefaultStart -eq 3)

            $perUserTemplates = @("cdpusersvc", "onesyncsvc", "pimindexmaintenancesvc", "unistoresvc", "userdatasvc")
            $missingPerUser   = @($perUserTemplates | Where-Object -FilterScript { -not $hRes.ByName.ContainsKey($_) })

            $expectedHeavyOptIn = @(
                "DoSvc", "edgeupdate", "edgeupdatem", "WSLService", "GameInputSvc",
                "Spooler", "PrintNotify", "TermService", "WbioSrvc", "FrameServer",
                "FrameServerMonitor", "icssvc", "WwanSvc",
                "XblAuthManager", "XblGameSave", "XboxNetApiSvc", "XboxGipSvc"
            )
            $missingOpt = @($expectedHeavyOptIn | Where-Object -FilterScript { -not ($hRes.OptIns -contains $_) })
            $extraOpt   = @($hRes.OptIns | Where-Object -FilterScript { -not ($expectedHeavyOptIn -contains $_) })
            $optInOk    = ($lRes.OptIns.Count -eq 0) -and ($missingOpt.Count -eq 0) -and ($extraOpt.Count -eq 0)

            # Hermetic test of Get-TelemetryTasksState (8 branches, SDB exclusion, TI filter, XblGameSave OptIn)
            Set-Item -Path "Function:\global:Get-ScheduledTask" -Value {
                [CmdletBinding()]
                param()
                return @(
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Customer Experience Improvement Program\"; TaskName = "Consolidator";       State = "Ready" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\";                  TaskName = "PcaPatchDbTask";     State = "Ready" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\";                  TaskName = "SdbinstMergeDbTask"; State = "Running" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Autochk\";                                 TaskName = "Proxy";              State = "Ready" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\DiskDiagnostic\";                          TaskName = "TiLockedDiag";       State = "Ready" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Feedback\Siuf\";                           TaskName = "DmClient";           State = "Disabled" }
                    [PSCustomObject]@{ TaskPath = "\Microsoft\XblGameSave\";                                     TaskName = "XblGameSaveTask";    State = "Running" }
                )
            } -Force
            Set-Item -Path "Function:\global:Test-UltixTaskAdminWritable" -Value {
                param([string]$TaskPath, [string]$TaskName)
                $null = $TaskPath
                return ($TaskName -ne "TiLockedDiag")
            } -Force

            $telState  = @(Get-TelemetryTasksState)
            $telByPath = @{}
            foreach ($ts in $telState) { $telByPath[$ts.ActionData.TaskPath] = $ts }
            $telOptIn  = @($telState | Where-Object -FilterScript { $_.OptIn })
            $telOk     = ($telState.Count -eq 8) -and
                         ($telByPath["\Microsoft\Windows\Customer Experience Improvement Program\*"].IsDetected -eq $true) -and
                         ($telByPath["\Microsoft\Windows\Application Experience\*"].IsDetected -eq $false) -and
                         ($telByPath["\Microsoft\Windows\Autochk\*"].IsDetected -eq $true) -and
                         ($telByPath["\Microsoft\Windows\DiskDiagnostic\*"].IsDetected -eq $false) -and
                         ($telByPath["\Microsoft\Windows\Feedback\*"].IsDetected -eq $false) -and
                         ($telByPath["\Microsoft\XblGameSave\*"].IsDetected -eq $true) -and
                         ($telOptIn.Count -eq 1) -and ($telOptIn[0].ActionData.TaskPath -eq "\Microsoft\XblGameSave\*")

            return [PSCustomObject]@{
                LightCount   = $lRes.Count
                HeavyCount   = $hRes.Count
                Issues       = @($lRes.Issues) + @($hRes.Issues) + @($subsetIssues)
                CritHits     = @($lRes.CritHits) + @($hRes.CritHits)
                CritRegexOk  = (-not [string]::IsNullOrWhiteSpace($CritRegex))
                DoSvcOk      = $doSvcOk
                WaasOk       = $waasOk
                MissingPU    = @($missingPerUser)
                OptInOk      = $optInOk
                OptInDetail  = "LightOptIn=$($lRes.OptIns.Count), HeavyOptIn=$($hRes.OptIns.Count), Missing=[$($missingOpt -join ',')], Extra=[$($extraOpt -join ',')]"
                TelemetryOk  = $telOk
                TelemetryCnt = $telState.Count
            }
        }

    $catObj = if ($catalogIso.Output.Count -gt 0) { $catalogIso.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Catalog 2a] Office (Light=12) & Gaming (Heavy=60) profiles: unique names, symmetric ExpectedStart/DefaultStart & Light subset of Heavy" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and ($catObj.LightCount -eq 12) -and ($catObj.HeavyCount -eq 60) -and ($catObj.Issues.Count -eq 0)) `
        -Detail $(if ($catalogIso.HadErrors) { $catalogIso.Errors -join "; " } elseif ($null -ne $catObj -and $catObj.Issues.Count -gt 0) { $catObj.Issues -join " | " } elseif ($null -ne $catObj) { "Light=$($catObj.LightCount), Heavy=$($catObj.HeavyCount)" } else { "No result" })

    Assert-UltixTest -Name "[Catalog 2b] Service safety matrix: zero critical-service overlap, DoSvc(3/2 OptIn), 5 Per-User 0x40 templates & 17 Heavy OptIn rules" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.CritRegexOk -and ($catObj.CritHits.Count -eq 0) -and $catObj.DoSvcOk -and $catObj.WaasOk -and ($catObj.MissingPU.Count -eq 0) -and $catObj.OptInOk) `
        -Detail $(if ($null -ne $catObj) { "CritHits=$($catObj.CritHits.Count), DoSvc=$($catObj.DoSvcOk), MissingPU=[$($catObj.MissingPU -join ',')], $($catObj.OptInDetail)" } else { "No result" })

    Assert-UltixTest -Name "[Catalog 2c] Get-TelemetryTasksState: 8 branches, excludes AppCompat SDB & TI-locked tasks, flags XblGameSave as OptIn" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and $catObj.TelemetryOk) `
        -Detail $(if ($null -ne $catObj) { "Branches=$($catObj.TelemetryCnt)" } else { "No result" })

    # ------------------------------------------
    # 3. SET-ULTIXSERVICESTARTCONFIG: SCENARIOS S1-S6 (ISOLATED RUNSPACE)
    # ------------------------------------------
    $isoSvcConfig = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-UltixServiceStartConfig") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockState = @{
                Calls          = [System.Collections.Generic.List[string]]::new()
                DisposedCount  = 0
                RegKeys        = @{}
                SubServices    = @()
                StopReturns    = $true
                ThrowOnRegSet  = $false
                ThrowOnRegDel  = $false
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$mockState.Calls.Add("GUI:$Message")
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$mockState.Calls.Add("REBOOT:$Reason")
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $mockState.RegKeys.ContainsKey($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($mockState.RegKeys.ContainsKey($p)) { return $mockState.RegKeys[$p] }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                $null = $Path, $Type, $Module
                [void]$mockState.Calls.Add("REGSET:${Name}=${Value}")
                if ($mockState.ThrowOnRegSet) { throw [System.UnauthorizedAccessException]::new("Simulated RegSet Access Denied") }
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                $null = $Path, $IgnoreMissing, $Module
                [void]$mockState.Calls.Add("REGDEL:$Name")
                if ($mockState.ThrowOnRegDel) { throw [System.UnauthorizedAccessException]::new("Simulated RegDel Access Denied") }
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [switch]$StartService, [string]$Module = "CORE")
                $null = $Module
                [void]$mockState.Calls.Add("SCM:${ServiceName}:${StartValue}:Start=$($StartService.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixService" -Value {
                param([string]$ServiceName, [switch]$IncludePerUserInstances, [string]$Module = "CORE", [switch]$PassThru)
                $null = $Module
                [void]$mockState.Calls.Add("STOP:${ServiceName}:PerUser=$($IncludePerUserInstances.IsPresent)")
                if ($PassThru.IsPresent) { return [bool]$mockState.StopReturns }
            } -Force
            Set-Item -Path "Function:\global:Get-Service" -Value {
                [CmdletBinding()]
                param([string[]]$Name = @())
                $null = $Name
                $list = [System.Collections.Generic.List[object]]::new()
                foreach ($sn in $mockState.SubServices) {
                    $obj = [PSCustomObject]@{ Name = $sn; Tracker = $mockState }
                    $obj | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
                        $this.Tracker.DisposedCount++
                    }
                    [void]$list.Add($obj)
                }
                return @($list)
            } -Force

            $runScenario = {
                param([hashtable]$Setup, [scriptblock]$InvokeBlock)
                $mockState.Calls.Clear()
                $mockState.DisposedCount = 0
                $mockState.RegKeys       = $Setup.RegKeys
                $mockState.SubServices   = @(if ($Setup.ContainsKey("SubServices")) { $Setup.SubServices })
                $mockState.StopReturns   = if ($Setup.ContainsKey("StopReturns")) { [bool]$Setup.StopReturns } else { $true }
                $mockState.ThrowOnRegSet = if ($Setup.ContainsKey("ThrowOnRegSet")) { [bool]$Setup.ThrowOnRegSet } else { $false }
                $mockState.ThrowOnRegDel = if ($Setup.ContainsKey("ThrowOnRegDel")) { [bool]$Setup.ThrowOnRegDel } else { $false }

                $res = & $InvokeBlock
                return [PSCustomObject]@{
                    Result        = $res
                    Calls         = @($mockState.Calls)
                    DisposedCount = $mockState.DisposedCount
                }
            }

            # S1: Per-User 0x40 Disable -> Start=4 BEFORE UserServiceFlags=0, DelayedAutostart cleared, propagates to _*, stops, disposes
            $s1 = & $runScenario @{
                RegKeys     = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc" = [PSCustomObject]@{ Type = 0x60 } }
                SubServices = @("CDPUserSvc_12ab3")
                StopReturns = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "CDPUserSvc" -TargetStart 4 -StopService -ClearDelayedAutostart -Module "Z4_Services"
            }
            $s1IdxScm = [Array]::IndexOf($s1.Calls, "SCM:CDPUserSvc:4:Start=False")
            $s1IdxUsf = [Array]::IndexOf($s1.Calls, "REGSET:UserServiceFlags=0")
            $s1Ok = $s1.Result.IsPerUserTemplate -and $s1.Result.IsTemplateTarget -and $s1.Result.Stopped -and
                    (-not $s1.Result.RebootFlagged) -and (-not $s1.Result.HadSubError) -and
                    ($s1IdxScm -ge 0) -and ($s1IdxUsf -gt $s1IdxScm) -and
                    ($s1.Calls -contains "REGDEL:DelayedAutostart") -and
                    ($s1.Calls -contains "SCM:CDPUserSvc_12ab3:4:Start=False") -and
                    ($s1.Calls -contains "STOP:CDPUserSvc:PerUser=True") -and
                    ($s1.DisposedCount -eq 1)

            # S2: Per-User 0x40 Revert -> UserServiceFlags=3 BEFORE SCM sync, suppresses -StartService on template, propagates & disposes
            $s2 = & $runScenario @{
                RegKeys     = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc" = [PSCustomObject]@{ Type = 0x60 } }
                SubServices = @("CDPUserSvc_12ab3")
                StopReturns = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "CDPUserSvc" -TargetStart 2 -StartService -Module "Z4_Services"
            }
            $s2IdxUsf = [Array]::IndexOf($s2.Calls, "REGSET:UserServiceFlags=3")
            $s2IdxScm = [Array]::IndexOf($s2.Calls, "SCM:CDPUserSvc:2:Start=False")
            $s2Ok = $s2.Result.IsPerUserTemplate -and $s2.Result.IsTemplateTarget -and (-not $s2.Result.HadSubError) -and
                    ($s2IdxUsf -ge 0) -and ($s2IdxScm -gt $s2IdxUsf) -and
                    (-not ($s2.Calls -contains "SCM:CDPUserSvc:2:Start=True")) -and
                    ($s2.Calls -contains "SCM:CDPUserSvc_12ab3:2:Start=False") -and
                    ($s2.DisposedCount -eq 1)

            # S3: Per-User instance target -> restores UserServiceFlags=3 & unlocks base (Start=False), starts target instance once (Start=True), propagates sibling & disposes 2/2
            $s3 = & $runScenario @{
                RegKeys     = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc" = [PSCustomObject]@{ Type = 0x60 } }
                SubServices = @("CDPUserSvc_12ab3", "CDPUserSvc_99ff0")
                StopReturns = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "CDPUserSvc_12ab3" -TargetStart 3 -StartService -Module "Z4_Services"
            }
            $s3IdxUsf  = [Array]::IndexOf($s3.Calls, "REGSET:UserServiceFlags=3")
            $s3IdxBase = [Array]::IndexOf($s3.Calls, "SCM:CDPUserSvc:3:Start=False")
            $s3InstCnt = @($s3.Calls | Where-Object -FilterScript { $_ -like "SCM:CDPUserSvc_12ab3:*" }).Count
            $s3Ok = ($s3.Result.BaseServiceName -eq "CDPUserSvc") -and $s3.Result.IsPerUserTemplate -and
                    (-not $s3.Result.IsTemplateTarget) -and
                    ($s3IdxUsf -ge 0) -and ($s3IdxBase -gt $s3IdxUsf) -and
                    ($s3.Calls -contains "SCM:CDPUserSvc_12ab3:3:Start=True") -and
                    ($s3.Calls -contains "SCM:CDPUserSvc_99ff0:3:Start=False") -and
                    ($s3InstCnt -eq 1) -and ($s3.DisposedCount -eq 2)

            # S4: PPL DoSvc failed live stop flags Services (TI) reboot
            $s4 = & $runScenario @{
                RegKeys     = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\DoSvc" = [PSCustomObject]@{ Type = 0x20 } }
                SubServices = @()
                StopReturns = $false
            } {
                Set-UltixServiceStartConfig -ServiceName "DoSvc" -TargetStart 4 -StopService -Module "Z4_Services"
            }
            $s4Ok = $s4.Result.IsPplService -and (-not $s4.Result.Stopped) -and $s4.Result.RebootFlagged -and
                    ($s4.Calls -contains "REBOOT:Services (TI)")

            # S5: PPL WaaSMedicSvc Revert symmetrically flags Services (TI) reboot
            $s5 = & $runScenario @{
                RegKeys     = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc" = [PSCustomObject]@{ Type = 0x20 } }
                SubServices = @()
                StopReturns = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "WaaSMedicSvc" -TargetStart 3 -Module "Z4_Services"
            }
            $s5Ok = $s5.Result.IsPplService -and $s5.Result.RebootFlagged -and
                    ($s5.Calls -contains "REBOOT:Services (TI)")

            # S6: Error propagation on UserServiceFlags & DelayedAutostart failures -> HadSubError=$true + [ERROR]
            $s6a = & $runScenario @{
                RegKeys       = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\CDPUserSvc" = [PSCustomObject]@{ Type = 0x60 } }
                SubServices   = @()
                StopReturns   = $true
                ThrowOnRegSet = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "CDPUserSvc" -TargetStart 4 -StopService -Module "Z4_Services"
            }
            $s6b = & $runScenario @{
                RegKeys       = @{ "HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack" = [PSCustomObject]@{ Type = 0x20 } }
                SubServices   = @()
                StopReturns   = $true
                ThrowOnRegDel = $true
            } {
                Set-UltixServiceStartConfig -ServiceName "DiagTrack" -TargetStart 4 -StopService -ClearDelayedAutostart -Module "Z4_Services"
            }
            $s6Ok = $s6a.Result.HadSubError -and (@($s6a.Calls | Where-Object -FilterScript { $_ -like "GUI:*[ERROR]*" }).Count -ge 1) -and
                    $s6b.Result.HadSubError -and (@($s6b.Calls | Where-Object -FilterScript { $_ -like "GUI:*[ERROR]*" }).Count -ge 1)

            return [PSCustomObject]@{
                S1Ok = $s1Ok; S1Detail = ($s1.Calls -join " | ") + " [Disp=$($s1.DisposedCount)]"
                S2Ok = $s2Ok; S2Detail = ($s2.Calls -join " | ") + " [Disp=$($s2.DisposedCount)]"
                S3Ok = $s3Ok; S3Detail = ($s3.Calls -join " | ") + " [Disp=$($s3.DisposedCount)]"
                S4Ok = $s4Ok; S4Detail = ($s4.Calls -join " | ")
                S5Ok = $s5Ok; S5Detail = ($s5.Calls -join " | ")
                S6Ok = $s6Ok; S6Detail = "RegSetErr=$($s6a.Result.HadSubError), RegDelErr=$($s6b.Result.HadSubError)"
            }
        }

    $cfgObj = if ($isoSvcConfig.Output.Count -gt 0) { $isoSvcConfig.Output[-1] } else { $null }
    Assert-UltixTest -Name "[S1] Set-UltixServiceStartConfig: 0x40 Disable sets Start=4 before UserServiceFlags=0, clears DelayedAutostart, propagates _* & disposes" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S1Ok) `
        -Detail $(if ($isoSvcConfig.HadErrors) { $isoSvcConfig.Errors -join "; " } elseif ($null -ne $cfgObj) { $cfgObj.S1Detail } else { "No result" })
    Assert-UltixTest -Name "[S2] Set-UltixServiceStartConfig: 0x40 Revert restores UserServiceFlags=3 before SCM, blocks -StartService on template & disposes" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S2Ok) `
        -Detail $(if ($null -ne $cfgObj) { $cfgObj.S2Detail } else { "" })
    Assert-UltixTest -Name "[S3] Set-UltixServiceStartConfig: 0x40 instance unlocks base (Start=False), starts target once (Start=True), propagates sibling & disposes 2/2" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S3Ok) `
        -Detail $(if ($null -ne $cfgObj) { $cfgObj.S3Detail } else { "" })
    Assert-UltixTest -Name "[S4] Set-UltixServiceStartConfig: PPL DoSvc failed live stop flags Services (TI) reboot" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S4Ok) `
        -Detail $(if ($null -ne $cfgObj) { $cfgObj.S4Detail } else { "" })
    Assert-UltixTest -Name "[S5] Set-UltixServiceStartConfig: PPL WaaSMedicSvc Revert symmetrically flags Services (TI) reboot" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S5Ok) `
        -Detail $(if ($null -ne $cfgObj) { $cfgObj.S5Detail } else { "" })
    Assert-UltixTest -Name "[S6] Set-UltixServiceStartConfig: RegSet & RegDel failures set HadSubError=True and log [ERROR]" `
        -Condition ((-not $isoSvcConfig.HadErrors) -and ($null -ne $cfgObj) -and $cfgObj.S6Ok) `
        -Detail $(if ($null -ne $cfgObj) { $cfgObj.S6Detail } else { "" })

    # ------------------------------------------
    # 4. ISOLATED DRY-RUNS: INVOKE-APPLYTASKS, TASK ACL FAIL-CLOSED & INVOKE-APPLYSERVICES
    # ------------------------------------------
    $isoApplyTasks = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-ApplyTasks", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $rec = @{
                GuiLogs      = [System.Collections.Generic.List[string]]::new()
                WorkerLogs   = [System.Collections.Generic.List[string]]::new()
                StepCommands = [System.Collections.Generic.List[string]]::new()
                AclChecks    = [System.Collections.Generic.List[string]]::new()
                DisabledList = [System.Collections.Generic.List[string]]::new()
                EnabledList  = [System.Collections.Generic.List[string]]::new()
                LastSummary  = $null
                MockTasks    = @()
                TiTaskNames  = @()
                FailTaskName = ""
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Get-ScheduledTask" -Value {
                [CmdletBinding()]
                param()
                return @($rec.MockTasks)
            } -Force
            Set-Item -Path "Function:\global:Test-UltixTaskAdminWritable" -Value {
                param([string]$TaskPath, [string]$TaskName)
                $null = $TaskPath
                [void]$rec.AclChecks.Add($TaskName)
                return (-not ($rec.TiTaskNames -contains $TaskName))
            } -Force
            Set-Item -Path "Function:\global:Stop-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName, [string]$TaskPath)
                $null = $TaskName, $TaskPath
            } -Force
            Set-Item -Path "Function:\global:Disable-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName, [string]$TaskPath)
                $null = $TaskPath
                if ($TaskName -eq $rec.FailTaskName) {
                    throw [System.InvalidOperationException]::new("Simulated scheduler failure on $TaskName")
                }
                [void]$rec.DisabledList.Add($TaskName)
            } -Force
            Set-Item -Path "Function:\global:Enable-ScheduledTask" -Value {
                [CmdletBinding()]
                param([string]$TaskName, [string]$TaskPath)
                $null = $TaskPath
                [void]$rec.EnabledList.Add($TaskName)
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "CORE")
                $null = $SuccessOutput, $Module
                [void]$rec.StepCommands.Add($Command)
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $outerSync = Get-Variable -Name "UltixSync" -Scope Global -ValueOnly -ErrorAction SilentlyContinue
                $workerSync = if ($null -ne $outerSync) {
                    $outerSync
                } else {
                    [hashtable]::Synchronized(@{
                        Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                        Progress = 0
                    })
                }
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.WorkerLogs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $outerSync
                $rec.LastSummary = Get-UltixTaskResult -Output $out -MarkerProperty "UltixApplyTasksSummary"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $resetRec = {
                $rec.GuiLogs.Clear(); $rec.WorkerLogs.Clear(); $rec.StepCommands.Clear()
                $rec.AclChecks.Clear(); $rec.DisabledList.Clear(); $rec.EnabledList.Clear()
                $rec.LastSummary = $null
            }

            $aeBranch = [PSCustomObject]@{
                UIDisplayName = "Task: Application Experience"
                ActionData    = @{ TaskPath = "\Microsoft\Windows\Application Experience\*" }
            }

            # T1: Apply mixed (1 writable OK, 1 TI-protected skipped pre-Invoke-UltixStep, 1 SDB excluded, 1 real failure)
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.MockTasks = @(
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "CompatTelRunner" }
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "TiLockedTask" }
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "PcaPatchDbTask" }
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "BrokenTask" }
            )
            $rec.TiTaskNames  = @("TiLockedTask")
            $rec.FailTaskName = "BrokenTask"
            Invoke-ApplyTasks -SelectedItems @($aeBranch) -Operation "Apply"

            $t1Sum         = $rec.LastSummary
            $t1Steps       = $rec.StepCommands.Count
            $t1NoTiStep    = (@($rec.StepCommands | Where-Object -FilterScript { $_ -match 'TiLockedTask' }).Count -eq 0)
            $t1NoSdbStep   = (@($rec.StepCommands | Where-Object -FilterScript { $_ -match 'PcaPatchDbTask' }).Count -eq 0) -and (-not ($rec.AclChecks -contains "PcaPatchDbTask"))
            $t1ErrLogged   = (@($rec.WorkerLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Failed on .*BrokenTask' }).Count -eq 1)
            $t1SummaryText = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $t1Ok = ($null -ne $t1Sum) -and ($t1Sum.Ok -eq 1) -and ($t1Sum.Failed -eq 1) -and ($t1Sum.TiSkip -eq 1) -and
                    ($t1Steps -eq 2) -and $t1NoTiStep -and $t1NoSdbStep -and $t1ErrLogged -and
                    ($rec.DisabledList -contains "CompatTelRunner") -and
                    ($t1SummaryText -match '1 updated, 1 failed, 1 TI-skipped') -and $t1SummaryText.EndsWith("`n")

            # T2: TI-only branch -> zero Invoke-UltixStep calls & [SKIPPED] summary
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.MockTasks = @(
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "TiOnlyA" }
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "TiOnlyB" }
            )
            $rec.TiTaskNames  = @("TiOnlyA", "TiOnlyB")
            $rec.FailTaskName = ""
            Invoke-ApplyTasks -SelectedItems @($aeBranch) -Operation "Apply"

            $t2Sum    = $rec.LastSummary
            $t2Steps  = $rec.StepCommands.Count
            $t2GuiEnd = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $t2Ok = ($null -ne $t2Sum) -and ($t2Sum.Ok -eq 0) -and ($t2Sum.Failed -eq 0) -and ($t2Sum.TiSkip -eq 2) -and
                    ($t2Steps -eq 0) -and ($t2GuiEnd -match '\[SKIPPED\].*0 updated, 2 TI-skipped')

            # T3: Revert happy path + nested $UltixSync suppresses trailing newline
            & $resetRec
            $nestedSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            $rec.MockTasks = @(
                [PSCustomObject]@{ TaskPath = "\Microsoft\Windows\Application Experience\"; TaskName = "CompatTelRunner" }
            )
            $rec.TiTaskNames  = @()
            $rec.FailTaskName = ""
            Invoke-ApplyTasks -SelectedItems @($aeBranch) -Operation "Revert"

            $t3Sum    = $rec.LastSummary
            $t3GuiEnd = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $t3Ok = ($null -ne $t3Sum) -and ($t3Sum.Ok -eq 1) -and ($t3Sum.Failed -eq 0) -and ($t3Sum.TiSkip -eq 0) -and
                    ($rec.EnabledList -contains "CompatTelRunner") -and ($rec.DisabledList.Count -eq 0) -and
                    ($t3GuiEnd -match '\[OK\].*Revert.*1 updated') -and (-not $t3GuiEnd.EndsWith("`n"))

            return [PSCustomObject]@{
                T1Ok = $t1Ok; T1Detail = "Ok=$($t1Sum.Ok), Fail=$($t1Sum.Failed), TiSkip=$($t1Sum.TiSkip), Steps=$t1Steps, NoTiStep=$t1NoTiStep"
                T2Ok = $t2Ok; T2Detail = "Ok=$($t2Sum.Ok), TiSkip=$($t2Sum.TiSkip), Steps=$t2Steps"
                T3Ok = $t3Ok; T3Detail = "Ok=$($t3Sum.Ok), Enabled=$($rec.EnabledList.Count), NestedNoNl=$(-not $t3GuiEnd.EndsWith("`n"))"
            }
        }
    $tkObj = if ($isoApplyTasks.Output.Count -gt 0) { $isoApplyTasks.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Tasks 4a] Invoke-ApplyTasks pre-filters TI tasks before Invoke-UltixStep (zero false [EXIT: 1]), excludes SDB & separates real errors" `
        -Condition ((-not $isoApplyTasks.HadErrors) -and ($null -ne $tkObj) -and $tkObj.T1Ok) `
        -Detail $(if ($isoApplyTasks.HadErrors) { $isoApplyTasks.Errors -join "; " } elseif ($null -ne $tkObj) { $tkObj.T1Detail } else { "No result" })
    Assert-UltixTest -Name "[Tasks 4b] Invoke-ApplyTasks TI-only branch emits [SKIPPED] with zero Invoke-UltixStep calls & Revert gates nested newline" `
        -Condition ((-not $isoApplyTasks.HadErrors) -and ($null -ne $tkObj) -and $tkObj.T2Ok -and $tkObj.T3Ok) `
        -Detail $(if ($null -ne $tkObj) { "TIOnly=$($tkObj.T2Detail); Revert=$($tkObj.T3Detail)" } else { "" })

    # Read-only fail-closed runtime guard on Test-UltixTaskAdminWritable
    $isoAcl = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Test-UltixTaskAdminWritable") `
        -ScriptBlock {
            Set-StrictMode -Off
            $failClosed = Test-UltixTaskAdminWritable -TaskPath "\" -TaskName ("X" * 300)
            $absentKey  = Test-UltixTaskAdminWritable -TaskPath "\WinUltix_Test_Absent_99999\" -TaskName "NoSuchTask"
            return [PSCustomObject]@{ FailClosed = $failClosed; AbsentKey = $absentKey }
        }
    $aclObj = if ($isoAcl.Output.Count -gt 0) { $isoAcl.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Tasks 4c] Test-UltixTaskAdminWritable fails closed (`$false) on registry exception and returns `$true when TaskCache entry is absent" `
        -Condition ((-not $isoAcl.HadErrors) -and ($null -ne $aclObj) -and ($aclObj.FailClosed -eq $false) -and ($aclObj.AbsentKey -eq $true)) `
        -Detail $(if ($null -ne $aclObj) { "FailClosed=$($aclObj.FailClosed), AbsentKey=$($aclObj.AbsentKey)" } else { "No result" })

    # Isolated dry-run of Invoke-ApplyServices (counter accounting: Ok, Skipped, Failed, LivePending + UltixSync newline gate)
    $isoApplySvcs = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-ApplyServices", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $rec = @{
                GuiLogs     = [System.Collections.Generic.List[string]]::new()
                WorkerLogs  = [System.Collections.Generic.List[string]]::new()
                LastSummary = $null
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -notlike '*\AbsentSvc')
            } -Force
            Set-Item -Path "Function:\global:Set-UltixServiceStartConfig" -Value {
                param([string]$ServiceName, [int]$TargetStart, [switch]$StartService, [switch]$StopService, [string]$Module = "Z4_Services")
                $null = $TargetStart, $StartService, $StopService, $Module
                if ($ServiceName -eq "ThrowSvc") { throw [System.InvalidOperationException]::new("Simulated SCM throw") }
                if ($ServiceName -eq "SubErrSvc") {
                    return [PSCustomObject]@{ IsPplService = $false; Stopped = $true; HadSubError = $true }
                }
                if ($ServiceName -eq "DoSvc") {
                    return [PSCustomObject]@{ IsPplService = $true; Stopped = $false; HadSubError = $false }
                }
                return [PSCustomObject]@{ IsPplService = $false; Stopped = $true; HadSubError = $false }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $outerSync = Get-Variable -Name "UltixSync" -Scope Global -ValueOnly -ErrorAction SilentlyContinue
                $workerSync = if ($null -ne $outerSync) {
                    $outerSync
                } else {
                    [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                }
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.WorkerLogs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $outerSync
                $rec.LastSummary = Get-UltixTaskResult -Output $out -MarkerProperty "UltixApplyServicesSummary"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $items = @(
                [PSCustomObject]@{ UIDisplayName = "Absent";    ActionData = @{ Name = "AbsentSvc"; ExpectedStart = 4; DefaultStart = 3 } }
                [PSCustomObject]@{ UIDisplayName = "Clean";     ActionData = @{ Name = "DiagTrack"; ExpectedStart = 4; DefaultStart = 2 } }
                [PSCustomObject]@{ UIDisplayName = "PPL";       ActionData = @{ Name = "DoSvc";     ExpectedStart = 3; DefaultStart = 2 } }
                [PSCustomObject]@{ UIDisplayName = "SubError";  ActionData = @{ Name = "SubErrSvc"; ExpectedStart = 4; DefaultStart = 3 } }
                [PSCustomObject]@{ UIDisplayName = "HardThrow"; ActionData = @{ Name = "ThrowSvc";  ExpectedStart = 4; DefaultStart = 3 } }
            )

            # Standalone Apply
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            Invoke-ApplyServices -SelectedItems $items -ProfileName "MockProfile" -Operation "Apply"
            $sumA   = $rec.LastSummary
            $endA   = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $hasErr = (@($rec.WorkerLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Failed to modify service ThrowSvc' }).Count -eq 1)
            $hasPpl = (@($rec.WorkerLogs | Where-Object -FilterScript { $_ -match 'DoSvc is PPL-protected' }).Count -eq 1)

            # Nested Revert (no trailing newline)
            $rec.GuiLogs.Clear(); $rec.WorkerLogs.Clear()
            $nestedSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            Invoke-ApplyServices -SelectedItems @($items[1]) -ProfileName "MockProfile" -Operation "Revert"
            $endB = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }

            $ok = ($null -ne $sumA) -and ($sumA.Ok -eq 2) -and ($sumA.Skipped -eq 1) -and ($sumA.Failed -eq 2) -and ($sumA.LivePending -eq 1) -and
                  $hasErr -and $hasPpl -and $endA.EndsWith("`n") -and (-not $endB.EndsWith("`n"))
            return [PSCustomObject]@{
                Ok     = $ok
                Detail = "Ok=$($sumA.Ok), Skip=$($sumA.Skipped), Fail=$($sumA.Failed), LivePend=$($sumA.LivePending), TopNl=$($endA.EndsWith("`n")), NestedNoNl=$(-not $endB.EndsWith("`n"))"
            }
        }
    $asObj = if ($isoApplySvcs.Output.Count -gt 0) { $isoApplySvcs.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Services 4d] Invoke-ApplyServices accounts Ok/Skipped/Failed/LivePending, logs [ERROR] & gates UltixSync newline" `
        -Condition ((-not $isoApplySvcs.HadErrors) -and ($null -ne $asObj) -and $asObj.Ok) `
        -Detail $(if ($isoApplySvcs.HadErrors) { $isoApplySvcs.Errors -join "; " } elseif ($null -ne $asObj) { $asObj.Detail } else { "No result" })

    # ------------------------------------------
    # 5. ISOLATED MOCKS: GET-STARTUPSTATE_WORKER
    # ------------------------------------------
    $isoStartup = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-StartupState_Worker") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockApprovedCalls = [System.Collections.Generic.List[string]]::new()
            $mockProfiles      = @()
            $mockUserRoot      = "$env:SystemDrive\__WinUltix_Mock__\Users\MockUser"
            $mockUserStartup   = Join-Path -Path $mockUserRoot -ChildPath "AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"
            $mockSidRoot       = "Registry::HKEY_USERS\S-1-5-21-100-200-300-1001"
            $fixedDateUtc      = [DateTime]::new(2026, 6, 15, 12, 0, 0, [System.DateTimeKind]::Utc)
            $datedDisableBytes = [byte[]]@(0x03, 0x00, 0x00, 0x00) + [BitConverter]::GetBytes($fixedDateUtc.ToFileTimeUtc())
            $badFtDisableBytes = [byte[]]@(0x03, 0x00, 0x00, 0x00) + [BitConverter]::GetBytes([int64]::MaxValue)

            $regFixtures = @{
                "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" = [ordered]@{
                    "AppEnabled02"     = [byte[]]@(0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
                    "AppEnabled06"     = [byte[]]@(0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
                    "AppDisabledDated" = $datedDisableBytes
                    "AppDisabledShort" = [byte[]]@(0x03, 0, 0, 0)
                    "AppDisabledBadFt" = $badFtDisableBytes
                }
                "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" = [ordered]@{
                    ""                 = "$env:SystemDrive\__WinUltix_Mock__\default.exe"
                    "AppEnabled02"     = "$env:SystemDrive\__WinUltix_Mock__\en02.exe"
                    "AppEnabled06"     = "$env:SystemDrive\__WinUltix_Mock__\en06.exe"
                    "AppDisabledDated" = "$env:SystemDrive\__WinUltix_Mock__\dis_dated.exe"
                    "AppDisabledShort" = "$env:SystemDrive\__WinUltix_Mock__\dis_short.exe"
                    "AppDisabledBadFt" = "$env:SystemDrive\__WinUltix_Mock__\dis_badft.exe"
                }
                "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce" = [ordered]@{
                    "OnceJob" = "$env:SystemDrive\__WinUltix_Mock__\once.exe"
                }
                "$mockSidRoot\Software\Microsoft\Windows\CurrentVersion\Run" = [ordered]@{
                    "ProfileApp" = "$env:SystemDrive\__WinUltix_Mock__\prof.exe"
                }
                "$mockSidRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder" = [ordered]@{
                    "MockLink.lnk" = [byte[]]@(0x03, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
                }
            }

            Set-Item -Path "Function:\global:Get-UltixUserProfiles" -Value {
                return @($mockProfiles)
            } -Force
            Set-Item -Path "Function:\global:Get-UltixRegValueMap" -Value {
                param([string]$Path)
                if ($Path -like '*StartupApproved*') { [void]$mockApprovedCalls.Add($Path) }
                if ($regFixtures.ContainsKey($Path)) { return $regFixtures[$Path] }
                return [ordered]@{}
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -eq $mockUserStartup)
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [switch]$File, [switch]$Force)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $File, $Force
                if ($p -eq $mockUserStartup) {
                    return @(
                        [PSCustomObject]@{ Name = "desktop.ini";  FullName = (Join-Path -Path $mockUserStartup -ChildPath "desktop.ini") }
                        [PSCustomObject]@{ Name = "MockLink.lnk"; FullName = (Join-Path -Path $mockUserStartup -ChildPath "MockLink.lnk") }
                    )
                }
                return @()
            } -Force

            # ST1: Fallback HKCU -> "" normalized to "(Default)", OrderedDictionary.Contains() decoding & Approved cache deduplication
            $mockProfiles = @()
            $mockApprovedCalls.Clear()
            $st1Rows = @(Get-StartupState_Worker)
            $st1Map  = @{}
            foreach ($r in $st1Rows) { $st1Map[$r.Name] = $r }

            $hkcuAppCalls = @($mockApprovedCalls | Where-Object -FilterScript { $_ -eq "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run" }).Count
            $st1DefaultOk = $st1Map.ContainsKey("(Default)") -and ($st1Map["(Default)"].State -eq "Enabled")
            $st1En02Ok    = $st1Map.ContainsKey("AppEnabled02") -and ($st1Map["AppEnabled02"].State -eq "Enabled")
            $st1En06Ok    = $st1Map.ContainsKey("AppEnabled06") -and ($st1Map["AppEnabled06"].State -eq "Enabled")
            $st1DisDtOk   = $st1Map.ContainsKey("AppDisabledDated") -and ($st1Map["AppDisabledDated"].State -eq "Disabled (2026-06-15)")
            $st1DisShOk   = $st1Map.ContainsKey("AppDisabledShort") -and ($st1Map["AppDisabledShort"].State -eq "Disabled (TaskMgr)")
            $st1DisBfOk   = $st1Map.ContainsKey("AppDisabledBadFt") -and ($st1Map["AppDisabledBadFt"].State -eq "Disabled (TaskMgr)")
            $st1OnceOk    = $st1Map.ContainsKey("OnceJob") -and ($st1Map["OnceJob"].State -eq "Enabled (Always)")
            $st1CacheOk   = ($hkcuAppCalls -eq 1)
            $st1Ok = $st1DefaultOk -and $st1En02Ok -and $st1En06Ok -and $st1DisDtOk -and $st1DisShOk -and $st1DisBfOk -and $st1OnceOk -and $st1CacheOk

            # ST2: Loaded user profile (HKU Run + Startup folder filtering desktop.ini + StartupApproved\StartupFolder decode)
            $mockProfiles = @(
                [PSCustomObject]@{
                    SID          = "S-1-5-21-100-200-300-1001"
                    UserName     = "MockUser"
                    LocalPath    = $mockUserRoot
                    HiveRoot     = $mockSidRoot
                    IsHiveLoaded = $true
                }
            )
            $mockApprovedCalls.Clear()
            $st2Rows   = @(Get-StartupState_Worker)
            $profRow   = @($st2Rows | Where-Object -FilterScript { $_.Name -eq "ProfileApp" }) | Select-Object -First 1
            $lnkRow    = @($st2Rows | Where-Object -FilterScript { $_.Name -eq "MockLink.lnk" }) | Select-Object -First 1
            $iniRow    = @($st2Rows | Where-Object -FilterScript { $_.Name -eq "desktop.ini" }) | Select-Object -First 1
            $hkcuLeaks = @($st2Rows | Where-Object -FilterScript { $_.Location -eq "HKCU Run" })
            $st2Ok = ($null -ne $profRow) -and ($profRow.Location -eq "HKU Run (MockUser)") -and ($profRow.State -eq "Enabled") -and
                     ($null -ne $lnkRow) -and ($lnkRow.Type -eq "File") -and ($lnkRow.Location -eq "Folder (MockUser)") -and ($lnkRow.State -eq "Disabled (TaskMgr)") -and
                     ($null -eq $iniRow) -and ($hkcuLeaks.Count -eq 0)

            return [PSCustomObject]@{
                ST1Ok     = $st1Ok
                ST1Detail = "Def=$st1DefaultOk, En02=$st1En02Ok, En06=$st1En06Ok, Dated=$st1DisDtOk, Short=$st1DisShOk, BadFt=$st1DisBfOk, Once=$st1OnceOk, CacheCalls=$hkcuAppCalls"
                ST2Ok     = $st2Ok
                ST2Detail = "HkuProf=$($null -ne $profRow), LnkDis=$($null -ne $lnkRow -and $lnkRow.State -eq 'Disabled (TaskMgr)'), DesktopIniFiltered=$($null -eq $iniRow), HkcuLeaks=$($hkcuLeaks.Count)"
            }
        }
    $stObj = if ($isoStartup.Output.Count -gt 0) { $isoStartup.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Startup 5a] Get-StartupState_Worker normalizes '' -> '(Default)', decodes StartupApproved via OrderedDictionary.Contains() & caches lookups" `
        -Condition ((-not $isoStartup.HadErrors) -and ($null -ne $stObj) -and $stObj.ST1Ok) `
        -Detail $(if ($isoStartup.HadErrors) { $isoStartup.Errors -join "; " } elseif ($null -ne $stObj) { $stObj.ST1Detail } else { "No result" })
    Assert-UltixTest -Name "[Startup 5b] Get-StartupState_Worker maps loaded HKU profiles, filters desktop.ini & decodes StartupFolder Approved states" `
        -Condition ((-not $isoStartup.HadErrors) -and ($null -ne $stObj) -and $stObj.ST2Ok) `
        -Detail $(if ($null -ne $stObj) { $stObj.ST2Detail } else { "" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 07_Z4_Services" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
