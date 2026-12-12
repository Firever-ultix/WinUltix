# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 04: Z1_CLEANUP MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z1_Cleanup.ps1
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

Initialize-UltixTestSuite -Name "04_Z1_Cleanup" -Tier "Mock" -FailFast:$FailFast

function Get-Z1AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z1CmdParamValueAst {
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

function Test-Z1CmdHasSwitch {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.CommandAst]$CmdAst,
        [Parameter(Mandatory=$true)][string]$SwitchName
    )
    foreach ($el in $CmdAst.CommandElements) {
        if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -ieq $SwitchName) {
            return $true
        }
    }
    return $false
}

function Get-Z1AsyncTaskScriptByMarker {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.FunctionDefinitionAst]$FunctionAst,
        [Parameter(Mandatory=$true)][string]$MarkerText
    )
    $asyncCalls = @($FunctionAst.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Invoke-AsyncTask"
    }, $true))

    foreach ($ac in $asyncCalls) {
        $sbArg = Get-Z1CmdParamValueAst -CmdAst $ac -ParamName "ScriptBlock"
        if ($null -eq $sbArg) { continue }
        $sbExpr = $sbArg.Find({
            param($n)
            $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
        }, $true)
        if ($null -ne $sbExpr -and $sbExpr.Extent.Text -match [regex]::Escape($MarkerText)) {
            $ext = $sbExpr.ScriptBlock.Extent.Text
            return $ext.Substring(1, $ext.Length - 2)
        }
    }
    return $null
}

try {
    $root        = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $modulesDir  = Join-Path $root "src\Modules"
    $runtimePath = Join-Path $modulesDir "Core_Runtime.ps1"
    $z1Path      = Join-Path $modulesDir "Z1_Cleanup.ps1"

    $z1Raw = [System.IO.File]::ReadAllText($z1Path, [System.Text.UTF8Encoding]::new($false))
    $z1Ast = (Test-UltixAstString -Content $z1Raw).Ast

    $cleanupAst    = Get-Z1AstFunction -RootAst $z1Ast -Name "Invoke-InteractiveCleanup"
    $drvWorkerAst  = Get-Z1AstFunction -RootAst $z1Ast -Name "Get-DriverStoreOrphans_Worker"
    $instWorkerAst = Get-Z1AstFunction -RootAst $z1Ast -Name "Get-InstallerOrphans_Worker"
    $instSwpAst    = Get-Z1AstFunction -RootAst $z1Ast -Name "Show-InstallerSweeper"
    $regWorkerAst  = Get-Z1AstFunction -RootAst $z1Ast -Name "Get-RegistryOrphans_Worker"
    $regSweeperAst = Get-Z1AstFunction -RootAst $z1Ast -Name "Show-RegistryOrphanSweeper"
    $ghostRemAst   = Get-Z1AstFunction -RootAst $z1Ast -Name "Remove-GhostServices"

    # ------------------------------------------
    # 1. STATIC ARCHITECTURAL & AST INVARIANTS (Z1_CLEANUP.PS1)
    # ------------------------------------------

    # 1a. Rendered Expert Console command templates & any here-strings parse cleanly
    $tplBad   = [System.Collections.Generic.List[string]]::new()
    $tplStats = @{ Count = 0 }
    & {
        $tplMocks = @{
            totalCh    = 42
            tPath      = 'C:\Temp\MockFile.tmp'
            svcName    = 'wuauserv'
            pkg        = [PSCustomObject]@{ FullPath = 'C:\Windows\Installer\mock.msi' }
            entry      = [PSCustomObject]@{ RegPath = 'HKCU:\Software\WinUltix_Mock'; ValueName = 'MockVal'; RawValueData = "C:\O'Brien\App.exe" }
            sp         = [PSCustomObject]@{ Name = 'Path' }
            svKind     = 'ExpandString'
            dw         = 1
            item       = [PSCustomObject]@{ RegPath = 'HKCU:\Software\WinUltix_Mock'; ValueName = 'MockVal'; Name = 'MockGhostSvc' }
            svcRegPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\MockGhostSvc'
        }
        foreach ($kvp in $tplMocks.GetEnumerator()) {
            Set-Variable -Name $kvp.Key -Value $kvp.Value
        }

        $hereStrings = @($z1Ast.FindAll({
            param($n)
            ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.StringConstantType -eq [System.Management.Automation.Language.StringConstantType]::SingleQuotedHereString) -or
            ($n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] -and $n.StringConstantType -eq [System.Management.Automation.Language.StringConstantType]::DoubleQuotedHereString)
        }, $true))

        foreach ($hs in $hereStrings) {
            $tplStats.Count++
            $rendered = if ($hs -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                $body = $hs.Extent.Text -replace '(?s)^@"\r?\n|\r?\n"@$', ''
                $ExecutionContext.InvokeCommand.ExpandString($body)
            } else {
                $hs.Value
            }
            $parsed = Test-UltixAstString -Content $rendered
            if (-not $parsed.Success) {
                [void]$tplBad.Add("HereString L$($hs.Extent.StartLineNumber): $($parsed.ErrorSummary)")
            }
        }

        $cmdCalls = @($z1Ast.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -in @("Invoke-UltixStep", "Write-UltixExpertCommand")
        }, $true))

        foreach ($cc in $cmdCalls) {
            $pName = if ($cc.GetCommandName() -ieq "Invoke-UltixStep") { "Command" } else { "CommandText" }
            $vAst  = Get-Z1CmdParamValueAst -CmdAst $cc -ParamName $pName
            if ($null -eq $vAst) { continue }
            $tplStats.Count++
            $rendered = $null
            try {
                if ($vAst -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
                    $hasNestedCmd = @($vAst.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] }, $true)).Count -gt 0
                    if ($hasNestedCmd) {
                        [void]$tplBad.Add("CmdTemplate L$($vAst.Extent.StartLineNumber): unexpected nested command in template")
                        continue
                    }
                    $rendered = [string](& ([scriptblock]::Create($vAst.Extent.Text)))
                } elseif ($vAst -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $rendered = $vAst.Value
                }
            } catch {
                [void]$tplBad.Add("ExpandString L$($vAst.Extent.StartLineNumber): $($_.Exception.Message)")
                continue
            }
            if (-not [string]::IsNullOrWhiteSpace($rendered)) {
                $parsed = Test-UltixAstString -Content $rendered
                if (-not $parsed.Success) {
                    [void]$tplBad.Add("CmdTemplate L$($vAst.Extent.StartLineNumber) [$rendered]: $($parsed.ErrorSummary)")
                }
            }
        }
    }
    Assert-UltixTest -Name "Rendered Expert Console command templates & here-strings parse cleanly (incl. apostrophe escaping)" `
        -Condition ($tplBad.Count -eq 0 -and $tplStats.Count -gt 0) `
        -Detail $(if ($tplBad.Count -eq 0) { "Verified $($tplStats.Count) template(s)" } else { $tplBad -join " | " })

    # 1b. Core_Engine helper adoption: Remove-UltixDirectoryTree (-KeepRoot -Module Z1_Cleanup)
    $clDirCalls = @($cleanupAst.FindAll({
        param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Remove-UltixDirectoryTree"
    }, $true))
    $clDirOk = ($clDirCalls.Count -eq 2)
    foreach ($c in $clDirCalls) {
        $mAst = Get-Z1CmdParamValueAst -CmdAst $c -ParamName "Module"
        if (-not (Test-Z1CmdHasSwitch -CmdAst $c -SwitchName "KeepRoot") -or $null -eq $mAst -or $mAst.Value -ne "Z1_Cleanup") {
            $clDirOk = $false
        }
    }
    $inDirCalls = @($instSwpAst.FindAll({
        param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Remove-UltixDirectoryTree"
    }, $true))
    $inDirMod = if ($inDirCalls.Count -eq 1) { Get-Z1CmdParamValueAst -CmdAst $inDirCalls[0] -ParamName "Module" } else { $null }
    $inDirOk  = ($inDirCalls.Count -eq 1) -and
                (Test-Z1CmdHasSwitch -CmdAst $inDirCalls[0] -SwitchName "KeepRoot") -and
                ($null -ne $inDirMod -and $inDirMod.Value -eq "Z1_Cleanup")
    Assert-UltixTest -Name "Invoke-InteractiveCleanup & Show-InstallerSweeper delegate purging to Remove-UltixDirectoryTree -KeepRoot" `
        -Condition ($clDirOk -and $inDirOk) `
        -Detail "InteractiveCleanup=$($clDirCalls.Count), InstallerSweeper=$($inDirCalls.Count)"

    # 1c. Core_Engine helper adoption in Show-RegistryOrphanSweeper: New-UltixRegKey & Open-UltixWritableRegKey
    $newRegCalls = @($regSweeperAst.FindAll({
        param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "New-UltixRegKey"
    }, $true))
    $newRegOk = ($newRegCalls.Count -ge 2)
    foreach ($c in $newRegCalls) {
        $mAst = Get-Z1CmdParamValueAst -CmdAst $c -ParamName "Module"
        if (-not (Test-Z1CmdHasSwitch -CmdAst $c -SwitchName "EscalateAcl") -or $null -eq $mAst -or $mAst.Value -ne "Z1_Cleanup") {
            $newRegOk = $false
        }
    }
    $nonDirNewItems = @($regSweeperAst.FindAll({
        param($n)
        if ($n -isnot [System.Management.Automation.Language.CommandAst] -or $n.GetCommandName() -ine "New-Item") { return $false }
        $itAst = Get-Z1CmdParamValueAst -CmdAst $n -ParamName "ItemType"
        return ($null -eq $itAst -or $itAst.Value -ine "Directory")
    }, $true))

    $openWCalls = @($regSweeperAst.FindAll({
        param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Open-UltixWritableRegKey"
    }, $true))
    $openWOk = ($openWCalls.Count -ge 3)
    foreach ($c in $openWCalls) {
        $mAst = Get-Z1CmdParamValueAst -CmdAst $c -ParamName "Module"
        if (-not (Test-Z1CmdHasSwitch -CmdAst $c -SwitchName "EscalateAcl") -or $null -eq $mAst -or $mAst.Value -ne "Z1_Cleanup") {
            $openWOk = $false
        }
    }
    Assert-UltixTest -Name "Show-RegistryOrphanSweeper uses New-UltixRegKey & Open-UltixWritableRegKey (-EscalateAcl -Module Z1_Cleanup)" `
        -Condition ($newRegOk -and $openWOk -and $nonDirNewItems.Count -eq 0) `
        -Detail "NewKey=$($newRegCalls.Count), OpenWritable=$($openWCalls.Count), NonDirNewItem=$($nonDirNewItems.Count)"

    # 1d. Poisoned-pipeline filtering in -OnComplete across all 3 grid sweepers (OemInf / FullPath / RegPath)
    $filterTargets = @(
        @{ Func = "Show-DriverStoreSweeper";   Prop = "OemInf" }
        @{ Func = "Show-InstallerSweeper";     Prop = "FullPath" }
        @{ Func = "Show-RegistryOrphanSweeper"; Prop = "RegPath" }
    )
    $poisonedPayload = @(
        $null,
        0,
        "leaked-stdout-string",
        @{ NotCustom = "hash" },
        [PSCustomObject]@{ UnrelatedProp = 123 },
        [PSCustomObject]@{ OemInf   = "oem99.inf"; IsLocked = $false },
        [PSCustomObject]@{ FullPath = "C:\Windows\Installer\mock.msi"; IsLocked = $false },
        [PSCustomObject]@{ RegPath  = "HKCU:\Software\MockApp"; EntryType = "Value" }
    )
    $filterErrs = [System.Collections.Generic.List[string]]::new()
    foreach ($ft in $filterTargets) {
        $fAst = Get-Z1AstFunction -RootAst $z1Ast -Name $ft.Func
        $wherePipe = $fAst.Find({
            param($n)
            $n -is [System.Management.Automation.Language.PipelineAst] -and
            $n.PipelineElements.Count -ge 2 -and
            $n.PipelineElements[0].Extent.Text -eq '$output' -and
            $n.PipelineElements[1] -is [System.Management.Automation.Language.CommandAst] -and
            $n.PipelineElements[1].GetCommandName() -ieq "Where-Object"
        }, $true)

        if ($null -eq $wherePipe) {
            [void]$filterErrs.Add("$($ft.Func): missing '$output | Where-Object' filter")
            continue
        }

        $sbExpr = $wherePipe.PipelineElements[1].Find({
            param($n) $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
        }, $false)
        if ($null -eq $sbExpr -or $sbExpr.Extent.Text -notmatch [regex]::Escape($ft.Prop)) {
            [void]$filterErrs.Add("$($ft.Func): filter does not check '$($ft.Prop)'")
            continue
        }

        $predSb   = $sbExpr.ScriptBlock.GetScriptBlock()
        $filtered = @($poisonedPayload | Where-Object $predSb)
        if ($filtered.Count -ne 1 -or $null -eq $filtered[0].PSObject.Properties[$ft.Prop]) {
            [void]$filterErrs.Add("$($ft.Func): live filter returned $($filtered.Count) item(s) instead of 1")
        }
    }
    Assert-UltixTest -Name "Grid -OnComplete filters isolate exact target object from 8-item poisoned payload (OemInf / FullPath / RegPath)" `
        -Condition ($filterErrs.Count -eq 0) `
        -Detail $(if ($filterErrs.Count -eq 0) { "3/3 filters verified" } else { $filterErrs -join " | " })

    # 1e. Deny-read resilience: local try/catch on every OpenSubKey in DriverStore & Installer workers
    $openSubErrs  = [System.Collections.Generic.List[string]]::new()
    $totalOpenSub = 0
    foreach ($wAst in @($drvWorkerAst, $instWorkerAst)) {
        $openCalls = @($wAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $n.Member.Value -eq "OpenSubKey"
        }, $true))
        foreach ($oc in $openCalls) {
            $totalOpenSub++
            $p = $oc.Parent
            $nearestTry = $null
            while ($null -ne $p) {
                if ($p -is [System.Management.Automation.Language.TryStatementAst]) {
                    $nearestTry = $p
                    break
                }
                $p = $p.Parent
            }
            $hasLocalCatch = ($null -ne $nearestTry) -and
                ($nearestTry.CatchClauses.Count -gt 0) -and
                (@($nearestTry.Body.FindAll({ param($x) $x -is [System.Management.Automation.Language.ForEachStatementAst] }, $true)).Count -eq 0)
            if (-not $hasLocalCatch) {
                [void]$openSubErrs.Add("$($wAst.Name) L$($oc.Extent.StartLineNumber): unguarded OpenSubKey")
            }
        }
    }
    Assert-UltixTest -Name "Deny-read guard: every OpenSubKey in DriverStore & Installer workers wrapped in local try/catch" `
        -Condition ($openSubErrs.Count -eq 0 -and $totalOpenSub -ge 15) `
        -Detail $(if ($openSubErrs.Count -eq 0) { "$totalOpenSub/$totalOpenSub guarded" } else { $openSubErrs -join " | " })

    # 1f. Handle & COM lifecycle: $svcObj.Status try/finally Dispose + FinalReleaseComObject($sumInfo/$wiCom)
    $svcStatusExpr = $cleanupAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.MemberExpressionAst] -and
        $n.Expression.Extent.Text -eq '$svcObj' -and
        $n.Member.Value -eq 'Status'
    }, $true)
    $svcTryFinallyOk = $false
    if ($null -ne $svcStatusExpr) {
        $p = $svcStatusExpr.Parent
        while ($null -ne $p) {
            if ($p -is [System.Management.Automation.Language.TryStatementAst]) {
                if ($null -ne $p.Finally -and $p.Finally.Extent.Text -match '\$svcObj\.Dispose\(\)') {
                    $svcTryFinallyOk = $true
                }
                break
            }
            $p = $p.Parent
        }
    }
    $instTxt    = $instWorkerAst.Extent.Text
    $comFinalOk = ($instTxt -match 'FinalReleaseComObject\(\s*\$sumInfo\s*\)') -and
                  ($instTxt -match 'FinalReleaseComObject\(\s*\$wiCom\s*\)')
    Assert-UltixTest -Name "Handle & COM lifecycle: `$svcObj.Status in try/finally Dispose & FinalReleaseComObject(`$sumInfo/`$wiCom)" `
        -Condition ($svcTryFinallyOk -and $comFinalOk) `
        -Detail "SvcDispose=$svcTryFinallyOk, ComFinalRelease=$comFinalOk"

    # 1g. Remove-GhostServices Expert Console command/result pairing on persistent-key branch
    $stillPresentRes = $ghostRemAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and
        $n.GetCommandName() -ieq "Write-UltixExpertResult" -and
        $n.Extent.Text -match 'Registry key still present after delete'
    }, $true)
    $ghostPaired = $false
    if ($null -ne $stillPresentRes) {
        $parentBlock = $stillPresentRes.Parent
        while ($null -ne $parentBlock -and $parentBlock -isnot [System.Management.Automation.Language.StatementBlockAst]) {
            $parentBlock = $parentBlock.Parent
        }
        if ($null -ne $parentBlock) {
            $stmts  = @($parentBlock.Statements)
            $cmdIdx = -1
            $resIdx = -1
            for ($i = 0; $i -lt $stmts.Count; $i++) {
                if ($stmts[$i].Extent.Text -match 'Write-UltixExpertCommand') { $cmdIdx = $i }
                if ($stmts[$i].Extent.Text -match 'Registry key still present after delete') { $resIdx = $i }
            }
            $ghostPaired = ($cmdIdx -ge 0 -and $resIdx -gt $cmdIdx)
        }
    }
    Assert-UltixTest -Name "Remove-GhostServices pairs Write-UltixExpertCommand before Write-UltixExpertResult on persistent key" `
        -Condition $ghostPaired

    # 1h. App Paths RegistryValueKind + non-silent shadow backup handling
    $regWorkerTxt = $regWorkerAst.Extent.Text
    $regSwpTxt    = $regSweeperAst.Extent.Text
    $appPathsContractOk = ($regWorkerTxt -match 'DoNotExpandEnvironmentNames') -and
                          ($regWorkerTxt -match 'GetValueKind\(') -and
                          ($regSwpTxt -match 'ConvertTo-Json\s+-Depth\s+6\b') -and
                          ($regSwpTxt -notmatch 'RegOrphans_LastBackup\.json[^\r\n]*SilentlyContinue') -and
                          ($regSwpTxt -match 'Failed to write shadow backup')
    Assert-UltixTest -Name "App Paths scanner/sweeper preserves RegistryValueKind (-Depth 6) & logs explicit shadow backup warning" `
        -Condition $appPathsContractOk

    $restoreWorkerCode = Get-Z1AsyncTaskScriptByMarker -FunctionAst $regSweeperAst -MarkerText "UltixRegRestoreResult"
    $purgeWorkerCode   = Get-Z1AsyncTaskScriptByMarker -FunctionAst $regSweeperAst -MarkerText "UltixRegPurgeResult"
    Assert-UltixTest -Name "Extracted Show-RegistryOrphanSweeper Restore & Purge worker ScriptBlocks from AST" `
        -Condition ((-not [string]::IsNullOrWhiteSpace($restoreWorkerCode)) -and
                    (-not [string]::IsNullOrWhiteSpace($purgeWorkerCode)))

    # ------------------------------------------
    # 2. IN-MEMORY JSON SERIALIZATION CONTRACT (APP PATHS -DEPTH 6)
    # ------------------------------------------
    $highBitU32 = [uint32]::MaxValue - 10 # 4294967285 -> signed Int32 -11 (PS 5.1 safe)
    $mockApEntry = [PSCustomObject]@{
        EntryType    = "SubKey"
        RegPath      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\mock.exe"
        RawValueData = "%ProgramFiles%\Mock\mock.exe"
        ValueKind    = "ExpandString"
        SubValues    = @{
            Path       = [PSCustomObject]@{ Kind = "ExpandString"; Data = "%ProgramFiles%\Mock" }
            UseUrl     = [PSCustomObject]@{ Kind = "DWord";        Data = [string]$highBitU32 }
            LargeFlag  = [PSCustomObject]@{ Kind = "QWord";        Data = "9007199254740993" }
            RawBlob    = [PSCustomObject]@{ Kind = "Binary";       Data = [Convert]::ToBase64String([byte[]]@(0xDE, 0xAD, 0xBE, 0xEF)) }
            SearchDirs = [PSCustomObject]@{ Kind = "MultiString";  Data = @("C:\DirA", "C:\DirB") }
            LegacyFlat = "C:\LegacyBackupFormat"
        }
    }
    $rtObj = @($mockApEntry) | ConvertTo-Json -Depth 6 | ConvertFrom-Json
    $sv    = $rtObj.SubValues
    $dwRes = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]([int64]$sv.UseUrl.Data)), 0)
    $bDec  = [byte[]][Convert]::FromBase64String([string]$sv.RawBlob.Data)
    $roundTripOk = ($sv.Path.Kind -eq "ExpandString" -and $sv.Path.Data -eq "%ProgramFiles%\Mock") -and
                   ($sv.UseUrl.Kind -eq "DWord" -and $dwRes -eq -11) -and
                   ($sv.LargeFlag.Kind -eq "QWord" -and [int64]$sv.LargeFlag.Data -eq 9007199254740993) -and
                   ($sv.RawBlob.Kind -eq "Binary" -and $bDec.Length -eq 4 -and $bDec[0] -eq 0xDE -and $bDec[3] -eq 0xEF) -and
                   ($sv.SearchDirs.Kind -eq "MultiString" -and @($sv.SearchDirs.Data).Count -eq 2 -and $sv.SearchDirs.Data[1] -eq "C:\DirB") -and
                   ($sv.LegacyFlat -is [string] -and $sv.LegacyFlat -eq "C:\LegacyBackupFormat")
    Assert-UltixTest -Name "App Paths JSON -Depth 6 round-trip preserves all 5 RegistryValueKinds & legacy flat strings" `
        -Condition $roundTripOk

    # ------------------------------------------
    # 3. LOAD RUNTIME & Z1_CLEANUP + ISOLATED BEHAVIORAL DRY-RUNS (ZERO MUTATIONS)
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        . $runtimePath
        . $z1Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Dot-sourced Core_Runtime.ps1 and Z1_Cleanup.ps1 cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z1_Cleanup behavioral tests after load failure.")
    }

    # 3a. Get-CleanupState -Category WU (mocked Get-UltixFastSize, zero disk I/O)
    $wuSync = [hashtable]::Synchronized(@{ Progress = 0 })
    $isoWu  = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-CleanupState") `
        -Variables @{ UltixSync = $wuSync } `
        -ScriptBlock {
            Set-StrictMode -Off
            function global:Get-UltixFastSize {
                param([string[]]$TargetPaths)
                $joined = ($TargetPaths -join "|")
                if ($joined -match 'SoftwareDistribution\\Download') { return [int64](2 * 1MB) }
                if ($joined -match 'DeliveryOptimization')           { return [int64](512KB) }
                return [int64]0
            }
            return @(Get-CleanupState -Category "WU")
        }
    $wuItems = @($isoWu.Output)
    $wuMap   = @{}
    foreach ($it in $wuItems) {
        if ($null -ne $it -and $null -ne $it.ActionData) { $wuMap[$it.ActionData.UIDisplayName] = $it }
    }
    $wuStateOk = (-not $isoWu.HadErrors) -and ($wuItems.Count -eq 4) -and ($wuSync.Progress -eq 100) -and
                 $wuMap.ContainsKey("Windows Update Download Cache") -and
                 $wuMap["Windows Update Download Cache"].IsDetected -and
                 ($wuMap["Windows Update Download Cache"].UIDisplayName -match '\[\s*2 MB\s*\]') -and
                 (-not $wuMap["Delivery Optimization Cache"].IsDetected) -and
                 ($wuMap["Delivery Optimization Cache"].UIDisplayName -match '\[\s*Clean\s*\]') -and
                 ($wuMap["Windows Update ETW Logs"].ActionData.ServiceGroup -eq "WU") -and
                 ($wuMap["CBS Servicing Logs (Logs\CBS)"].ActionData.ServiceGroup -eq "CBS")
    Assert-UltixTest -Name "Get-CleanupState -Category WU maps 4 rules, enforces 1 MB threshold, tags WU/CBS ServiceGroups & reaches 100%" `
        -Condition $wuStateOk `
        -Detail $(if ($isoWu.HadErrors) { $isoWu.Errors -join "; " } else { "Rules=$($wuItems.Count), Progress=$($wuSync.Progress)" })

    # 3b. Invoke-InteractiveCleanup: WU+CBS service batching, TiWorker stop, TrustedInstaller exclusion, Dispose & RecycleBin ACL warning
    $isoCleanup = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-InteractiveCleanup") `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs      = [System.Collections.Generic.List[string]]::new()
                StoppedSvcs  = [System.Collections.Generic.List[string]]::new()
                StartedSvcs  = [System.Collections.Generic.List[string]]::new()
                SvcDisposed  = 0
                TiKills      = 0
                DirTreeCalls = [System.Collections.Generic.List[PSCustomObject]]::new()
                AclCalls     = [System.Collections.Generic.List[string]]::new()
            }

            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Write-GUI       { param([AllowEmptyString()][string]$Message = "") [void]$rec.GuiLogs.Add($Message) }
            function global:Update-Progress { param([int]$Percent) }
            function global:Invoke-AsyncTask {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $OnComplete) { & $OnComplete $out }
            }
            function global:Get-Service {
                [CmdletBinding()]
                param([string]$Name)
                $obj = [PSCustomObject]@{ ServiceName = $Name; Status = 'Running' }
                Add-Member -InputObject $obj -MemberType ScriptMethod -Name Dispose -Value ({ $rec.SvcDisposed++ }.GetNewClosure()) -Force
                return $obj
            }
            function global:Stop-UltixService {
                param([string]$ServiceName, [string]$Module = "", [switch]$PassThru)
                [void]$rec.StoppedSvcs.Add($ServiceName)
                if ($PassThru.IsPresent) { return $true }
            }
            function global:Stop-UltixProcess {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                if ($Name -contains "TiWorker") { $rec.TiKills++ }
                return [PSCustomObject]@{ Found = 1; Killed = 1; Exited = 0; Failed = 0; AllTerminated = $true }
            }
            function global:Start-Service {
                [CmdletBinding()]
                param([string]$Name)
                [void]$rec.StartedSvcs.Add($Name)
            }
            function global:Invoke-UltixStep {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                return (& $Action)
            }
            function global:Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath, [string]$Path, [string]$PathType = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($PathType -eq "Leaf") { return $false }
                return ($p -like 'Z:\__WinUltix_Mock_*')
            }
            function global:Grant-UltixDirectoryAdminAccess {
                param([string]$TargetPath, [string]$Module = "", [switch]$PassThru)
                [void]$rec.AclCalls.Add($TargetPath)
                if ($PassThru.IsPresent) { return $false }
            }
            function global:Remove-UltixDirectoryTree {
                param([string]$Path, [switch]$KeepRoot, [string]$Module = "")
                [void]$rec.DirTreeCalls.Add([PSCustomObject]@{ Path = $Path; KeepRoot = $KeepRoot.IsPresent; Module = $Module })
                if ($Path -match 'WU_ETW') {
                    return [PSCustomObject]@{ Deleted = 2; Skipped = 2; BytesFreed = [int64]4096; FirstError = "Sharing violation" }
                }
                if ($Path -match 'Mock_Bin') {
                    return [PSCustomObject]@{ Deleted = 4; Skipped = 1; BytesFreed = [int64]8192; FirstError = "Access denied" }
                }
                return [PSCustomObject]@{ Deleted = 5; Skipped = 0; BytesFreed = [int64]1048576; FirstError = "" }
            }

            # Case 1: 2x WU + 1x CBS -> single batched stop, TiWorker killed once, TrustedInstaller not restarted
            $items1 = @(
                [PSCustomObject]@{ ActionData = @{ UIDisplayName = "WU Download"; Path = 'Z:\__WinUltix_Mock_WU_DL';  Paths = @('Z:\__WinUltix_Mock_WU_DL');  Type = "Files"; ServiceGroup = "WU" } }
                [PSCustomObject]@{ ActionData = @{ UIDisplayName = "WU ETW";      Path = 'Z:\__WinUltix_Mock_WU_ETW'; Paths = @('Z:\__WinUltix_Mock_WU_ETW'); Type = "Files"; ServiceGroup = "WU" } }
                [PSCustomObject]@{ ActionData = @{ UIDisplayName = "CBS Logs";    Path = 'Z:\__WinUltix_Mock_CBS';    Paths = @('Z:\__WinUltix_Mock_CBS');    Type = "Files"; ServiceGroup = "CBS" } }
            )
            Invoke-InteractiveCleanup -SelectedItems $items1

            $batchOk = ($rec.StoppedSvcs.Count -eq 4) -and
                       ($rec.StoppedSvcs -contains "dosvc") -and ($rec.StoppedSvcs -contains "bits") -and
                       ($rec.StoppedSvcs -contains "wuauserv") -and ($rec.StoppedSvcs -contains "TrustedInstaller") -and
                       ($rec.SvcDisposed -eq 4) -and ($rec.TiKills -eq 1) -and
                       ($rec.StartedSvcs.Count -eq 3) -and ($rec.StartedSvcs -notcontains "TrustedInstaller") -and
                       ($rec.DirTreeCalls.Count -eq 3) -and
                       (@($rec.DirTreeCalls | Where-Object { -not $_.KeepRoot -or $_.Module -ne "Z1_Cleanup" }).Count -eq 0) -and
                       (@($rec.GuiLogs | Where-Object { $_ -match '\[!\]\s+Cleanup finished with warnings \(2 locked/skipped item\(s\), 1 warning\(s\)\)' }).Count -eq 1)

            # Case 2: RecycleBin non-zero ACL escalation + partial purge warning accounting
            $rec.GuiLogs.Clear()
            $rec.DirTreeCalls.Clear()
            $rec.AclCalls.Clear()
            $items2 = @(
                [PSCustomObject]@{ ActionData = @{ UIDisplayName = "Recycle Bin (Z:)"; Path = 'Z:\__WinUltix_Mock_Bin'; Paths = @('Z:\__WinUltix_Mock_Bin'); Type = "RecycleBin" } }
            )
            Invoke-InteractiveCleanup -SelectedItems $items2

            $syncLogs2 = @($global:UltixSync.Logs.ToArray())
            $binOk = ($rec.AclCalls.Count -eq 1) -and ($rec.AclCalls[0] -eq 'Z:\__WinUltix_Mock_Bin\*') -and
                     ($rec.DirTreeCalls.Count -eq 1) -and $rec.DirTreeCalls[0].KeepRoot -and
                     (@($syncLogs2 | Where-Object { $_ -match 'Partial ACL escalation' }).Count -ge 1) -and
                     (@($rec.GuiLogs | Where-Object { $_ -match '\[!\]\s+Cleanup finished with warnings \(1 locked/skipped item\(s\), 2 warning\(s\)\)' }).Count -eq 1)

            return [PSCustomObject]@{ BatchOk = $batchOk; BinOk = $binOk }
        }
    $clObj = if ($isoCleanup.Output.Count -gt 0) { $isoCleanup.Output[-1] } else { $null }
    Assert-UltixTest -Name "Invoke-InteractiveCleanup batches WU/CBS stops once, skips TrustedInstaller restore, disposes handles & accounts warnings" `
        -Condition ((-not $isoCleanup.HadErrors) -and ($null -ne $clObj) -and $clObj.BatchOk) `
        -Detail $(if ($isoCleanup.HadErrors) { $isoCleanup.Errors -join "; " } elseif ($null -ne $clObj) { "BatchOk=$($clObj.BatchOk)" } else { "No result" })
    Assert-UltixTest -Name "Invoke-InteractiveCleanup RecycleBin warns on non-zero ACL escalation & counts locked items accurately" `
        -Condition ((-not $isoCleanup.HadErrors) -and ($null -ne $clObj) -and $clObj.BinOk)

    # 3c. Show-DriverStoreSweeper dry-run: poisoned scan filter, IsLocked guard, pnputil exit 0/3010/5 & Reboot flag
    $isoDrv = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Show-DriverStoreSweeper") `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
                ModalCount = -1
                PnpCalls   = [System.Collections.Generic.List[string]]::new()
                Reboots    = [System.Collections.Generic.List[string]]::new()
            }
            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Write-GUI               { param([AllowEmptyString()][string]$Message = "") [void]$rec.GuiLogs.Add($Message) }
            function global:Update-Progress         { param([int]$Percent) }
            function global:Set-UltixRebootRequired { param([string]$Reason = "") [void]$rec.Reboots.Add($Reason) }
            function global:Invoke-AsyncTask {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $OnComplete) { & $OnComplete $out }
            }
            function global:Get-DriverStoreOrphans_Worker {
                return @(
                    $null,
                    "leaked-pnputil-noise",
                    [PSCustomObject]@{ Unrelated = 1 },
                    [PSCustomObject]@{ OemInf = "oem10.inf"; OriginalInf = "a.inf"; SizeMB = 12.5; SizeDisplay = "  12.50 MB"; IsLocked = $false },
                    [PSCustomObject]@{ OemInf = "oem11.inf"; OriginalInf = "b.inf"; SizeMB = 20.0; SizeDisplay = "  20.00 MB"; IsLocked = $false },
                    [PSCustomObject]@{ OemInf = "oem12.inf"; OriginalInf = "c.inf"; SizeMB = 50.0; SizeDisplay = "  50.00 MB"; IsLocked = $false },
                    [PSCustomObject]@{ OemInf = "oem99.inf"; OriginalInf = "x.inf"; SizeMB = 99.0; SizeDisplay = "  99.00 MB"; IsLocked = $true  }
                )
            }
            function global:Show-UltixGridModal {
                param([string]$Title, [string]$Description, [array]$Data, [array]$Columns, [string]$PrimaryButtonText)
                $rec.ModalCount = $Data.Count
                return [PSCustomObject]@{ Action = "Primary"; Items = $Data }
            }
            function global:Invoke-UltixExe {
                param([string]$FilePath, [string[]]$Arguments, [string]$Module = "")
                $inf = $Arguments[-1]
                [void]$rec.PnpCalls.Add("$FilePath|$inf|$Module")
                switch ($inf) {
                    "oem10.inf" { return 0 }
                    "oem11.inf" { return 3010 }
                    "oem12.inf" { return 5 }
                    default     { throw "Unexpected locked driver passed to pnputil: $inf" }
                }
            }

            Show-DriverStoreSweeper
            $summaryOk = (@($rec.GuiLogs | Where-Object {
                $_ -match '\[!\]\s+DriverStore sweep finished with warnings:\s*2 purged\s*\(32\.5 MB reclaimed \| Skipped:\s*1 \| Reboot required for 1 package\(s\)\)'
            }).Count -eq 1)

            return [PSCustomObject]@{
                ModalFiltered = ($rec.ModalCount -eq 4)
                LockedSkipped = ($rec.PnpCalls.Count -eq 3 -and (@($rec.PnpCalls | Where-Object { $_ -match 'oem99\.inf' }).Count -eq 0))
                RebootFlagged = ($rec.Reboots.Count -eq 1 -and $rec.Reboots[0] -eq "DriverStore Cleanup")
                SummaryOk     = $summaryOk
            }
        }
    $drvObj = if ($isoDrv.Output.Count -gt 0) { $isoDrv.Output[-1] } else { $null }
    Assert-UltixTest -Name "Show-DriverStoreSweeper filters poisoned payload, skips IsLocked, handles exit 0/3010/5 & flags reboot" `
        -Condition ((-not $isoDrv.HadErrors) -and ($null -ne $drvObj) -and
                    $drvObj.ModalFiltered -and $drvObj.LockedSkipped -and $drvObj.RebootFlagged -and $drvObj.SummaryOk) `
        -Detail $(if ($isoDrv.HadErrors) { $isoDrv.Errors -join "; " } elseif ($null -ne $drvObj) { "Filter=$($drvObj.ModalFiltered), LockedSkip=$($drvObj.LockedSkipped), Reboot=$($drvObj.RebootFlagged), Summary=$($drvObj.SummaryOk)" } else { "No result" })

    # 3d. Show-InstallerSweeper dry-run: IsLocked guard, $PatchCache$ BytesFreed accounting & paired Expert Console close on throw
    $isoInst = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Show-InstallerSweeper") `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                ModalCount    = -1
                DirTreeCalled = $false
                ExpertEvents  = [System.Collections.Generic.List[PSCustomObject]]::new()
            }
            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Write-GUI       { param([AllowEmptyString()][string]$Message = "") [void]$rec.GuiLogs.Add($Message) }
            function global:Update-Progress { param([int]$Percent) }
            function global:Write-UltixExpertCommand {
                param([string]$CommandText, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1 })
            }
            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode })
            }
            function global:Invoke-AsyncTask {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $OnComplete) { & $OnComplete $out }
            }
            function global:Get-InstallerOrphans_Worker {
                return @(
                    $null,
                    "leaked-com-noise",
                    [PSCustomObject]@{ FileName = '$PatchCache$'; FullPath = 'Z:\__WinUltix_Mock_Inst__\$PatchCache$\Managed'; IsDirectory = $true;  IsLocked = $false; SizeMB = 10.0; SizeDisplay = "  10.00 MB"; ProductName = "PatchCache" },
                    [PSCustomObject]@{ FileName = 'orphan.msi';   FullPath = 'Z:\__WinUltix_Mock_Inst__\orphan.msi';             IsDirectory = $false; IsLocked = $false; SizeMB = 5.0;  SizeDisplay = "   5.00 MB"; ProductName = "DeadApp" },
                    [PSCustomObject]@{ FileName = 'active.msi';   FullPath = 'Z:\__WinUltix_Mock_Inst__\active.msi';             IsDirectory = $false; IsLocked = $true;  SizeMB = 8.0;  SizeDisplay = "   8.00 MB"; ProductName = "LiveApp" }
                )
            }
            function global:Show-UltixGridModal {
                param([string]$Title, [string]$Description, [array]$Data, [array]$Columns, [string]$PrimaryButtonText)
                $rec.ModalCount = $Data.Count
                return [PSCustomObject]@{ Action = "Primary"; Items = $Data }
            }
            function global:Remove-UltixDirectoryTree {
                param([string]$Path, [switch]$KeepRoot, [string]$Module = "")
                $rec.DirTreeCalled = ($KeepRoot.IsPresent -and $Module -eq "Z1_Cleanup")
                return [PSCustomObject]@{ Deleted = 3; Skipped = 1; BytesFreed = [int64](2 * 1MB); FirstError = "In use" }
            }
            function global:Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath, [string]$Path, [string]$PathType = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -eq 'Z:\__WinUltix_Mock_Inst__\orphan.msi' -and $PathType -eq "Leaf")
            }
            function global:Remove-Item {
                [CmdletBinding()]
                param([string]$LiteralPath, [switch]$Force)
                throw [System.IO.IOException]::new("Simulated MSI file lock")
            }

            Show-InstallerSweeper
            $pairedClose = ($rec.ExpertEvents.Count -eq 2) -and
                           ($rec.ExpertEvents[0].Kind -eq "CMD") -and
                           ($rec.ExpertEvents[1].Kind -eq "RES") -and
                           ($rec.ExpertEvents[1].ExitCode -eq 1) -and
                           ($rec.ExpertEvents[1].Text -match 'Simulated MSI file lock')
            $summaryOk = (@($rec.GuiLogs | Where-Object {
                $_ -match '\[!\]\s+Windows Installer sweep finished with warnings\. Reclaimed:\s*2 MB \(2 item\(s\) locked/partial\)'
            }).Count -eq 1)

            return [PSCustomObject]@{
                ModalFiltered = ($rec.ModalCount -eq 3)
                DirTreeCalled = $rec.DirTreeCalled
                PairedClose   = $pairedClose
                SummaryOk     = $summaryOk
            }
        }
    $instObj = if ($isoInst.Output.Count -gt 0) { $isoInst.Output[-1] } else { $null }
    Assert-UltixTest -Name "Show-InstallerSweeper skips IsLocked, accounts `$PatchCache`$ BytesFreed & closes Expert Console on throw" `
        -Condition ((-not $isoInst.HadErrors) -and ($null -ne $instObj) -and
                    $instObj.ModalFiltered -and $instObj.DirTreeCalled -and $instObj.PairedClose -and $instObj.SummaryOk) `
        -Detail $(if ($isoInst.HadErrors) { $isoInst.Errors -join "; " } elseif ($null -ne $instObj) { "Filter=$($instObj.ModalFiltered), DirTree=$($instObj.DirTreeCalled), PairedClose=$($instObj.PairedClose), Summary=$($instObj.SummaryOk)" } else { "No result" })

    # 3e. Show-RegistryOrphanSweeper Restore worker dry-run: all 6 SubValues types, Value types, Dispose & fault isolation
    $restorePayloadJson = @(
        [PSCustomObject]@{
            EntryType    = "SubKey"
            TargetName   = "mock.exe"
            RegPath      = "HKCU:\Software\WinUltix_Mock_Restore\AppPaths\mock.exe"
            ValueName    = "(Default)"
            RawValueData = "%ProgramFiles%\O'Brien\mock.exe"
            ValueKind    = "ExpandString"
            SubValues    = [ordered]@{
                Path       = [PSCustomObject]@{ Kind = "ExpandString"; Data = "%ProgramFiles%\O'Brien" }
                UseUrl     = [PSCustomObject]@{ Kind = "DWord";        Data = [string]$highBitU32 }
                LargeFlag  = [PSCustomObject]@{ Kind = "QWord";        Data = "9007199254740993" }
                RawBlob    = [PSCustomObject]@{ Kind = "Binary";       Data = [Convert]::ToBase64String([byte[]]@(0xDE, 0xAD, 0xBE, 0xEF)) }
                SearchDirs = [PSCustomObject]@{ Kind = "MultiString";  Data = @("C:\DirA", "C:\DirB") }
                LegacyFlat = "C:\LegacyFlatDir"
            }
        },
        [PSCustomObject]@{
            EntryType    = "Value"
            TargetName   = "bin.exe"
            RegPath      = "HKCU:\Software\WinUltix_Mock_Restore\MissingParent"
            ValueName    = "C:\Dead\bin.exe"
            RawValueData = [Convert]::ToBase64String([byte[]]@(0x01, 0x02, 0x03))
            ValueKind    = "Binary"
        },
        [PSCustomObject]@{
            EntryType    = "Value"
            TargetName   = "highbit.dll"
            RegPath      = "HKCU:\Software\WinUltix_Mock_Restore\SharedDlls"
            ValueName    = "C:\Dead\highbit.dll"
            RawValueData = [string]$highBitU32
            ValueKind    = "DWord"
        },
        [PSCustomObject]@{
            EntryType    = "Value"
            TargetName   = "locked.exe"
            RegPath      = "HKCU:\Software\WinUltix_Mock_Restore\LockedKey"
            ValueName    = "C:\Dead\locked.exe"
            RawValueData = "Val"
            ValueKind    = "String"
        }
    ) | ConvertTo-Json -Depth 6

    $isoRestore = Invoke-UltixIsolatedRunspace `
        -Arguments @($restoreWorkerCode, $restorePayloadJson) `
        -ScriptBlock {
            param([string]$WorkerCode, [string]$JsonData)
            Set-StrictMode -Off

            $rec = @{
                NewKeys      = [System.Collections.Generic.List[string]]::new()
                OpenedCount  = 0
                DisposedCnt  = 0
                Writes       = [System.Collections.Generic.List[PSCustomObject]]::new()
                ExpertEvents = [System.Collections.Generic.List[PSCustomObject]]::new()
            }
            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Get-Content {
                [CmdletBinding()]
                param([string]$LiteralPath, [switch]$Raw, [string]$Encoding)
                return $JsonData
            }
            function global:Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath, [string]$Path)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -ne "HKCU:\Software\WinUltix_Mock_Restore\MissingParent")
            }
            function global:New-UltixRegKey {
                param([string]$Path, [switch]$EscalateAcl, [string]$Module = "")
                [void]$rec.NewKeys.Add("$Path|$($EscalateAcl.IsPresent)|$Module")
            }
            function global:Open-UltixWritableRegKey {
                param([string]$Path, [switch]$EscalateAcl, [string]$Module = "")
                if ($Path -match 'LockedKey$') { return $null }
                $rec.OpenedCount++
                $fakeKey = [PSCustomObject]@{ KeyPath = $Path }
                $pCopy   = $Path
                Add-Member -InputObject $fakeKey -MemberType ScriptMethod -Name SetValue -Value ({
                    param($vName, $vData, $vKind)
                    [void]$rec.Writes.Add([PSCustomObject]@{ Path = $pCopy; Name = [string]$vName; Data = $vData; Kind = [string]$vKind })
                }.GetNewClosure()) -Force
                Add-Member -InputObject $fakeKey -MemberType ScriptMethod -Name Dispose -Value ({
                    $rec.DisposedCnt++
                }.GetNewClosure()) -Force
                return $fakeKey
            }
            function global:Invoke-UltixStep {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                return (& $Action)
            }
            function global:Write-UltixExpertCommand {
                param([string]$CommandText, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1 })
            }
            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode })
            }

            $out = @(& ([scriptblock]::Create($WorkerCode)) "Z:\__WinUltix_Mock__\backup.json")
            $res = @($out | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixRegRestoreResult").Count -gt 0 }) | Select-Object -Last 1

            $byName = @{}
            foreach ($w in $rec.Writes) { $byName[$w.Name] = $w }

            $typesOk = ($byName[""].Kind -eq "ExpandString") -and
                       ($byName["Path"].Kind -eq "ExpandString" -and $byName["Path"].Data -eq "%ProgramFiles%\O'Brien") -and
                       ($byName["UseUrl"].Kind -eq "DWord" -and $byName["UseUrl"].Data -is [int] -and $byName["UseUrl"].Data -eq -11) -and
                       ($byName["LargeFlag"].Kind -eq "QWord" -and $byName["LargeFlag"].Data -is [int64] -and $byName["LargeFlag"].Data -eq 9007199254740993) -and
                       ($byName["RawBlob"].Kind -eq "Binary" -and $byName["RawBlob"].Data -is [byte[]] -and $byName["RawBlob"].Data.Length -eq 4 -and $byName["RawBlob"].Data[0] -eq 0xDE) -and
                       ($byName["SearchDirs"].Kind -eq "MultiString" -and $byName["SearchDirs"].Data -is [string[]] -and $byName["SearchDirs"].Data.Count -eq 2) -and
                       ($byName["LegacyFlat"].Kind -eq "String" -and $byName["LegacyFlat"].Data -eq "C:\LegacyFlatDir") -and
                       ($byName["C:\Dead\bin.exe"].Kind -eq "Binary" -and $byName["C:\Dead\bin.exe"].Data.Length -eq 3) -and
                       ($byName["C:\Dead\highbit.dll"].Kind -eq "DWord" -and $byName["C:\Dead\highbit.dll"].Data -eq -11)

            $lockedPaired = ($rec.ExpertEvents.Count -eq 2) -and
                            ($rec.ExpertEvents[0].Kind -eq "CMD") -and
                            ($rec.ExpertEvents[1].Kind -eq "RES" -and $rec.ExpertEvents[1].ExitCode -eq 1)

            return [PSCustomObject]@{
                CountsOk       = ($null -ne $res -and $res.RestoredCount -eq 3 -and $res.SkippedCount -eq 1)
                NewKeysOk      = ($rec.NewKeys.Count -eq 2 -and (@($rec.NewKeys | Where-Object { $_ -match '\|True\|Z1_Cleanup$' }).Count -eq 2))
                DisposedAll    = ($rec.OpenedCount -eq 3 -and $rec.DisposedCnt -eq 3)
                TypesOk        = $typesOk
                LockedReported = $lockedPaired
            }
        }
    $rstObj = if ($isoRestore.Output.Count -gt 0) { $isoRestore.Output[-1] } else { $null }
    Assert-UltixTest -Name "Show-RegistryOrphanSweeper Restore worker decodes all 6 SubValues/Value kinds, disposes handles & isolates locked entries" `
        -Condition ((-not $isoRestore.HadErrors) -and ($null -ne $rstObj) -and
                    $rstObj.CountsOk -and $rstObj.NewKeysOk -and $rstObj.DisposedAll -and $rstObj.TypesOk -and $rstObj.LockedReported) `
        -Detail $(if ($isoRestore.HadErrors) { $isoRestore.Errors -join "; " } elseif ($null -ne $rstObj) { "Counts=$($rstObj.CountsOk), NewKeys=$($rstObj.NewKeysOk), Disposed=$($rstObj.DisposedAll), Types=$($rstObj.TypesOk), Locked=$($rstObj.LockedReported)" } else { "No result" })

    # 3f. Show-RegistryOrphanSweeper Purge worker dry-run: -Depth 6 backup, shadow warning, SubKey ACL escalation & Value DeleteValue/Dispose
    $purgeInput = @(
        [PSCustomObject]@{ EntryType = "SubKey"; TargetName = "app.exe";   RegPath = "HKCU:\Software\WinUltix_Mock_Purge\AppPaths\app.exe"; ValueName = "(Default)"; SubValues = @{ P = [PSCustomObject]@{ Kind = "String"; Data = "X" } } },
        [PSCustomObject]@{ EntryType = "Value";  TargetName = "val.exe";   RegPath = "HKCU:\Software\WinUltix_Mock_Purge\Layers";           ValueName = "C:\Dead\val.exe" },
        [PSCustomObject]@{ EntryType = "Value";  TargetName = "fail.exe";  RegPath = "HKCU:\Software\WinUltix_Mock_Purge\LockedKey";        ValueName = "C:\Dead\fail.exe" }
    )
    $isoPurge = Invoke-UltixIsolatedRunspace `
        -Arguments @($purgeWorkerCode, $purgeInput) `
        -ScriptBlock {
            param([string]$WorkerCode, [array]$Selected)
            Set-StrictMode -Off

            $rec = @{
                SavedJson      = ""
                SubKeyAttempts = 0
                AclEscalated   = $false
                DeletedValues  = [System.Collections.Generic.List[string]]::new()
                DisposedCnt    = 0
                ExpertEvents   = [System.Collections.Generic.List[PSCustomObject]]::new()
            }
            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath, [string]$Path)
                return $true
            }
            function global:New-Item {
                [CmdletBinding()]
                param()
                throw "MUTATION_BLOCKED: New-Item should not run when directories mock-exist"
            }
            function global:Set-Content {
                [CmdletBinding()]
                param([Parameter(ValueFromPipeline=$true)]$Value, [string]$LiteralPath, [string]$Encoding, [switch]$Force)
                process {
                    if ($LiteralPath -like '*RegOrphans_LastBackup.json') {
                        throw [System.IO.IOException]::new("Simulated shadow backup write failure")
                    }
                    $rec.SavedJson = [string]$Value
                }
            }
            function global:Remove-UltixRegItem {
                param([string]$Path, [string]$Module = "")
                $rec.SubKeyAttempts++
                if ($rec.SubKeyAttempts -eq 1) {
                    throw [System.UnauthorizedAccessException]::new("Access denied on SubKey")
                }
            }
            function global:Grant-UltixRegistryKeyAccess {
                param([string]$RegistryPath)
                $rec.AclEscalated = ($RegistryPath -eq "HKCU:\Software\WinUltix_Mock_Purge\AppPaths\app.exe")
            }
            function global:Open-UltixWritableRegKey {
                param([string]$Path, [switch]$EscalateAcl, [string]$Module = "")
                if ($Path -match 'LockedKey$') { return $null }
                $fakeKey = [PSCustomObject]@{ KeyPath = $Path }
                Add-Member -InputObject $fakeKey -MemberType ScriptMethod -Name DeleteValue -Value ({
                    param($name, $throwOnMissing)
                    [void]$rec.DeletedValues.Add("$name|$throwOnMissing")
                }.GetNewClosure()) -Force
                Add-Member -InputObject $fakeKey -MemberType ScriptMethod -Name Dispose -Value ({
                    $rec.DisposedCnt++
                }.GetNewClosure()) -Force
                return $fakeKey
            }
            function global:Invoke-UltixStep {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                return (& $Action)
            }
            function global:Write-UltixExpertCommand {
                param([string]$CommandText, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1 })
            }
            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode })
            }

            $out  = @(& ([scriptblock]::Create($WorkerCode)) $Selected "Z:\__WinUltix_Mock__\purge_backup.json")
            $res  = @($out | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixRegPurgeResult").Count -gt 0 }) | Select-Object -Last 1
            $logs = @($global:UltixSync.Logs.ToArray())

            $rawSaved   = if (-not [string]::IsNullOrWhiteSpace($rec.SavedJson)) { $rec.SavedJson | ConvertFrom-Json } else { $null }
            $parsedJson = @(if ($null -ne $rawSaved) { $rawSaved })
            $jsonOk     = ($parsedJson.Count -eq 3) -and ($parsedJson[0].SubValues.P.Kind -eq "String")
            $shadowWarn = (@($logs | Where-Object { $_ -match 'Failed to write shadow backup' -and $_ -match 'Simulated shadow backup write failure' }).Count -eq 1)
            $errPaired  = ($rec.ExpertEvents.Count -eq 2) -and ($rec.ExpertEvents[0].Kind -eq "CMD") -and ($rec.ExpertEvents[1].Kind -eq "RES" -and $rec.ExpertEvents[1].ExitCode -eq 1)

            return [PSCustomObject]@{
                CountsOk   = ($null -ne $res -and $res.RemovedCount -eq 2 -and $res.SkippedCount -eq 1)
                JsonOk     = $jsonOk
                ShadowWarn = $shadowWarn
                SubKeyAcl  = ($rec.SubKeyAttempts -eq 2 -and $rec.AclEscalated)
                ValueDelOk = ($rec.DeletedValues.Count -eq 1 -and $rec.DeletedValues[0] -eq 'C:\Dead\val.exe|True' -and $rec.DisposedCnt -eq 1)
                ErrPaired  = $errPaired
            }
        }
    $prgObj = if ($isoPurge.Output.Count -gt 0) { $isoPurge.Output[-1] } else { $null }
    Assert-UltixTest -Name "Show-RegistryOrphanSweeper Purge worker writes -Depth 6 JSON, warns on shadow failure, escalates ACL & disposes handle" `
        -Condition ((-not $isoPurge.HadErrors) -and ($null -ne $prgObj) -and
                    $prgObj.CountsOk -and $prgObj.JsonOk -and $prgObj.ShadowWarn -and $prgObj.SubKeyAcl -and $prgObj.ValueDelOk -and $prgObj.ErrPaired) `
        -Detail $(if ($isoPurge.HadErrors) { $isoPurge.Errors -join "; " } elseif ($null -ne $prgObj) { "Counts=$($prgObj.CountsOk), Json=$($prgObj.JsonOk), ShadowWarn=$($prgObj.ShadowWarn), SubKeyAcl=$($prgObj.SubKeyAcl), ValDel=$($prgObj.ValueDelOk), ErrPaired=$($prgObj.ErrPaired)" } else { "No result" })

    # 3g. Remove-GhostServices dry-run: absent skip, Stage 2 recursive ACL retry, persistent-key paired ExpertCommand/Result & reboot flag
    $isoGhost = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Remove-GhostServices") `
        -ScriptBlock {
            Set-StrictMode -Off

            $existingKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            [void]$existingKeys.Add("HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_Escalate__")
            [void]$existingKeys.Add("HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_Persist__")
            [void]$existingKeys.Add("HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_AclFail__")

            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                Reboots       = [System.Collections.Generic.List[string]]::new()
                RemoveCalls   = @{}
                AclCalls      = [System.Collections.Generic.List[string]]::new()
                ExpertEvents  = [System.Collections.Generic.List[PSCustomObject]]::new()
            }
            $global:UltixSync = [hashtable]::Synchronized(@{
                Logs     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
                Progress = 0
            })

            function global:Write-GUI               { param([AllowEmptyString()][string]$Message = "") [void]$rec.GuiLogs.Add($Message) }
            function global:Update-Progress         { param([int]$Percent) }
            function global:Set-UltixRebootRequired { param([string]$Reason = "") [void]$rec.Reboots.Add($Reason) }
            function global:Write-UltixExpertCommand {
                param([string]$CommandText, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1 })
            }
            function global:Write-UltixExpertResult {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode })
            }
            function global:Invoke-AsyncTask {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $OnComplete) { & $OnComplete $out }
            }
            function global:Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath, [string]$Path)
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $existingKeys.Contains($p)
            }
            function global:Remove-UltixRegItem {
                param([string]$Path, [switch]$IgnoreMissing, [string]$Module = "")
                if (-not $rec.RemoveCalls.ContainsKey($Path)) { $rec.RemoveCalls[$Path] = 0 }
                $rec.RemoveCalls[$Path]++
                if ($Path -match '__WinUltix_MockGhost_Escalate__$') {
                    if ($rec.RemoveCalls[$Path] -eq 1) {
                        throw [System.ArgumentException]::new("Simulated protected \Security subkey")
                    }
                    [void]$existingKeys.Remove($Path)
                    return
                }
                if ($Path -match '__WinUltix_MockGhost_AclFail__$') {
                    throw [System.UnauthorizedAccessException]::new("Locked by kernel ACL")
                }
                # __WinUltix_MockGhost_Persist__: deliberately remains in $existingKeys
            }
            function global:Grant-UltixRegistryKeyAccess {
                param([string]$RegistryPath, [switch]$Recursive, [switch]$PassThru)
                [void]$rec.AclCalls.Add("$RegistryPath|$($Recursive.IsPresent)|$($PassThru.IsPresent)")
                if ($RegistryPath -match '__WinUltix_MockGhost_AclFail__$') { return $false }
                return $true
            }

            $ghostItems = @(
                [PSCustomObject]@{ Name = "__WinUltix_MockGhost_Absent__" }
                [PSCustomObject]@{ Name = "__WinUltix_MockGhost_Escalate__" }
                [PSCustomObject]@{ Name = "__WinUltix_MockGhost_Persist__" }
                [PSCustomObject]@{ Name = "__WinUltix_MockGhost_AclFail__" }
            )
            Remove-GhostServices -SelectedItems $ghostItems

            $persistIdx = -1
            for ($i = 0; $i -lt $rec.ExpertEvents.Count; $i++) {
                if ($rec.ExpertEvents[$i].Kind -eq "RES" -and $rec.ExpertEvents[$i].Text -match 'Registry key still present after delete') {
                    $persistIdx = $i
                    break
                }
            }
            $persistPaired = ($persistIdx -gt 0) -and
                             ($rec.ExpertEvents[$persistIdx - 1].Kind -eq "CMD") -and
                             ($rec.ExpertEvents[$persistIdx - 1].Text -match 'Test-Path -LiteralPath') -and
                             ($rec.ExpertEvents[$persistIdx].ExitCode -eq 1)

            $aclFailKey   = "HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_AclFail__"
            $escalateKey  = "HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_Escalate__"
            $absentKey    = "HKLM:\SYSTEM\CurrentControlSet\Services\__WinUltix_MockGhost_Absent__"
            $summaryOk    = (@($rec.GuiLogs | Where-Object { $_ -match 'Partial purge:\s*removed 1 ghost service key\(s\), 2 failed/locked' }).Count -eq 1)

            return [PSCustomObject]@{
                AbsentSkipped = (-not $rec.RemoveCalls.ContainsKey($absentKey))
                EscalateOk    = (($rec.RemoveCalls[$escalateKey] -eq 2) -and ($rec.AclCalls -contains "$escalateKey|True|True"))
                AclFailStops  = (($rec.RemoveCalls[$aclFailKey] -eq 1) -and ($rec.AclCalls -contains "$aclFailKey|True|True"))
                PersistPaired = $persistPaired
                RebootFlagged = ($rec.Reboots.Count -eq 1 -and $rec.Reboots[0] -eq "Ghost Services")
                SummaryOk     = $summaryOk
            }
        }
    $ghObj = if ($isoGhost.Output.Count -gt 0) { $isoGhost.Output[-1] } else { $null }
    Assert-UltixTest -Name "Remove-GhostServices skips absent keys, retries with -Recursive ACL, pairs persistent-key log & flags reboot" `
        -Condition ((-not $isoGhost.HadErrors) -and ($null -ne $ghObj) -and
                    $ghObj.AbsentSkipped -and $ghObj.EscalateOk -and $ghObj.AclFailStops -and
                    $ghObj.PersistPaired -and $ghObj.RebootFlagged -and $ghObj.SummaryOk) `
        -Detail $(if ($isoGhost.HadErrors) { $isoGhost.Errors -join "; " } elseif ($null -ne $ghObj) { "Absent=$($ghObj.AbsentSkipped), Escalate=$($ghObj.EscalateOk), AclFail=$($ghObj.AclFailStops), PersistPair=$($ghObj.PersistPaired), Reboot=$($ghObj.RebootFlagged), Summary=$($ghObj.SummaryOk)" } else { "No result" })
} catch [System.OperationCanceledException] {
    # FailFast already recorded the failure
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 04_Z1_Cleanup" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
} finally {
    if (([System.Management.Automation.PSTypeName]'WinUltix.ExpertConsole').Type) {
        try { [WinUltix.ExpertConsole]::Shutdown() } catch { }
    }
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
