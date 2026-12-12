# ULTIX_SUITE_TIER: Static
# ==========================================
# SUITE 00: GLOBAL STATIC REPOSITORY GATE (TIER 1)
# AST PS 5.1, 7-bit ASCII, No-BOM, Here-Strings, Empty Catch Gate,
# AV/AMSI Hygiene, Manifest Order, Duplicate Functions & Runspace Contracts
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

Initialize-UltixTestSuite -Name "00_StaticRepo" -Tier "Static" -FailFast:$FailFast

try {
    $root        = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $sourceFiles = @(Get-UltixRepoSourceFiles -RepoRoot $root)
    $psFiles     = @($sourceFiles | Where-Object { $_.Kind -ne "Batch" })
    $moduleFiles = @($sourceFiles | Where-Object { $_.Kind -eq "Module" })
    $mainFile    = Join-Path $root "src\WinUltix.ps1"
    $startCmd    = Join-Path $root "start.cmd"

    # ------------------------------------------
    # 1. REPOSITORY INVENTORY & SELF-HYGIENE
    # ------------------------------------------
    Assert-UltixTest -Name "Repo contains Compile-WinUltix.ps1, src\WinUltix.ps1 and 15 modules" `
        -Condition (($psFiles.Count -eq 17) -and ($moduleFiles.Count -eq 15)) `
        -Detail "PSFiles=$($psFiles.Count), Modules=$($moduleFiles.Count)"

    $astByRelPath = @{}
    $asciiBad     = [System.Collections.Generic.List[string]]::new()
    $bomBad       = [System.Collections.Generic.List[string]]::new()
    $astBad       = [System.Collections.Generic.List[string]]::new()
    $hereBad      = [System.Collections.Generic.List[string]]::new()

    foreach ($sf in $sourceFiles) {
        $encCheck = Test-UltixAsciiAndNoBom -FilePath $sf.FullPath
        if ($encCheck.HasBom) { [void]$bomBad.Add($sf.RelPath) }
        if ($encCheck.NonAsciiCount -gt 0) {
            [void]$asciiBad.Add("$($sf.RelPath) [$($encCheck.NonAsciiCount): $($encCheck.Samples -join ', ')]")
        }

        if ($sf.Kind -ne "Batch") {
            $parsed = Test-UltixAstParse -FilePath $sf.FullPath
            $astByRelPath[$sf.RelPath] = $parsed
            if (-not $parsed.Success) {
                [void]$astBad.Add("$($sf.RelPath) => $($parsed.ErrorSummary)")
            } else {
                # Verify all here-string closing delimiters sit at column 0 (required by Compile-WinUltix -Compact)
                foreach ($tok in $parsed.Tokens) {
                    if ($tok.Kind -eq [System.Management.Automation.Language.TokenKind]::HereStringExpandable -or
                        $tok.Kind -eq [System.Management.Automation.Language.TokenKind]::HereStringLiteral) {
                        $txt = $tok.Extent.Text
                        $lines = $txt -split "\r?\n"
                        $lastLine = $lines[$lines.Count - 1]
                        if ($lastLine -notmatch '^("@|''@)$') {
                            [void]$hereBad.Add("$($sf.RelPath):L$($tok.Extent.EndLineNumber) closing='$lastLine'")
                        }
                    }
                }
            }
        }
    }

    Assert-UltixTest -Name "All repo source files parse cleanly with PS 5.1 AST ($($psFiles.Count) files)" `
        -Condition ($astBad.Count -eq 0) `
        -Detail ($astBad -join " ; ")

    Assert-UltixTest -Name "All repo source files are 100% 7-bit ASCII pure ($($sourceFiles.Count) files)" `
        -Condition ($asciiBad.Count -eq 0) `
        -Detail ($asciiBad -join " ; ")

    Assert-UltixTest -Name "All repo source files have zero UTF-8 BOM ($($sourceFiles.Count) files)" `
        -Condition ($bomBad.Count -eq 0) `
        -Detail ($bomBad -join " ; ")

    Assert-UltixTest -Name "All here-string closing delimiters sit strictly at column 0" `
        -Condition ($hereBad.Count -eq 0) `
        -Detail ($hereBad -join " ; ")

    # Self-hygiene check for .\tests\ scripts
    $testDir   = Join-Path $root "tests"
    $testFiles = @(Get-ChildItem -LiteralPath $testDir -Filter "*.ps1" -Recurse -File | Sort-Object FullName)
    $testBad   = [System.Collections.Generic.List[string]]::new()
    foreach ($tf in $testFiles) {
        $rel = $tf.FullName.Substring($root.Length).TrimStart('\')
        $ec  = Test-UltixAsciiAndNoBom -FilePath $tf.FullName
        if (-not $ec.IsClean) { [void]$testBad.Add("$rel (BOM=$($ec.HasBom), NonAscii=$($ec.NonAsciiCount))") }
        $tp = Test-UltixAstParse -FilePath $tf.FullName
        if (-not $tp.Success) { [void]$testBad.Add("$rel (AST: $($tp.ErrorSummary))") }
    }
    Assert-UltixTest -Name "Test suite scripts under .\tests\ pass AST + 7-bit ASCII + No-BOM ($($testFiles.Count) files)" `
        -Condition ($testBad.Count -eq 0) `
        -Detail ($testBad -join " ; ")

    # ------------------------------------------
    # 2. EMPTY CATCH {} GATE (ZERO SILENT FAILS)
    # ------------------------------------------
    # Narrow allowlist of verified read-only metadata probes, UI best-effort,
    # offline irm|iex icon cache, and bounded retry loops with post-loop throw.
    $allowedBestEffortMutating = @(
        "src\Modules\Core_Runtime.ps1|Initialize-WinUltixIcon"
    )
    $allowedBestEffortCatches = @(
        "Compile-WinUltix.ps1|<script>",
        "src\WinUltix.ps1|<script>",
        "src\Modules\Core_Runtime.ps1|Initialize-WinUltixIcon",
        "src\Modules\Core_Runtime.ps1|Enable-WinUltixDarkTitleBar",
        "src\Modules\Core_Runtime.ps1|Enable-UltixDoubleBuffer",
        "src\Modules\Core_Engine.ps1|Get-UltixFastSize",
        "src\Modules\Core_Engine.ps1|Get-UltixActiveNetworkAdapters",
        "src\Modules\Core_UI.ps1|<script>",
        "src\Modules\Core_UI.ps1|Show-ActionModal",
        "src\Modules\Core_UI.ps1|Show-UltixGridModal",
        "src\Modules\Z1_Cleanup.ps1|Get-DriverStoreOrphans_Worker",
        "src\Modules\Z1_Cleanup.ps1|Get-InstallerOrphans_Worker",
        "src\Modules\Z2_Bloatware.ps1|Get-OneDriveState",
        "src\Modules\Z2_Bloatware.ps1|Invoke-RemoveOneDrive",
        "src\Modules\Z3_Registry.ps1|Clear-StartMenu"
    )

    $mutatingEmpty    = [System.Collections.Generic.List[string]]::new()
    $unallowedEmpty   = [System.Collections.Generic.List[string]]::new()

    foreach ($sf in $psFiles) {
        $parsed = $astByRelPath[$sf.RelPath]
        if (-not $parsed.Success) { continue }
        $findings = @(Find-UltixEmptyCatchClauses -Ast $parsed.Ast -FileName $sf.RelPath)
        foreach ($f in $findings) {
            $allowKey = "$($f.File)|$($f.FunctionName)"
            if ($f.Category -eq "Mutating") {
                if ($allowedBestEffortMutating -notcontains $allowKey) {
                    [void]$mutatingEmpty.Add("$($f.File):L$($f.Line) [$($f.FunctionName)] -> $($f.TrySnippet)")
                }
            } elseif ($f.Category -eq "Other") {
                if ($allowedBestEffortCatches -notcontains $allowKey) {
                    [void]$unallowedEmpty.Add("$($f.File):L$($f.Line) [$($f.FunctionName)] -> $($f.TrySnippet)")
                }
            }
        }
    }

    Assert-UltixTest -Name "Zero empty catch {} blocks around mutating/system operations across all 17 PS files" `
        -Condition ($mutatingEmpty.Count -eq 0) `
        -Detail ($mutatingEmpty -join " ; ")

    Assert-UltixTest -Name "Zero unallowlisted non-teardown empty catch {} blocks across all 17 PS files" `
        -Condition ($unallowedEmpty.Count -eq 0) `
        -Detail ($unallowedEmpty -join " ; ")

    # ------------------------------------------
    # 3. AV/AMSI HYGIENE GATE (-WindowStyle Hidden / AllocConsole)
    # ------------------------------------------
    $wsHiddenHits = [System.Collections.Generic.List[string]]::new()
    $allocConHits = [System.Collections.Generic.List[string]]::new()

    foreach ($sf in $psFiles) {
        $parsed = $astByRelPath[$sf.RelPath]
        if (-not $parsed.Success) { continue }

        # Inspect non-comment tokens for '-WindowStyle Hidden' (split tokens or inside strings/here-strings)
        $toks = $parsed.Tokens
        for ($i = 0; $i -lt $toks.Count; $i++) {
            $t = $toks[$i]
            if ($t.Kind -eq [System.Management.Automation.Language.TokenKind]::Comment) { continue }
            $txt = $t.Extent.Text

            if ($txt -match '(?i)-WindowStyle\s+Hidden') {
                [void]$wsHiddenHits.Add("$($sf.RelPath):L$($t.Extent.StartLineNumber)")
            } elseif ($txt -match '^(?i)-WindowStyle$' -and ($i + 1) -lt $toks.Count) {
                $nextTxt = $toks[$i + 1].Extent.Text.Trim('"', "'")
                if ($nextTxt -match '^(?i)Hidden$') {
                    [void]$wsHiddenHits.Add("$($sf.RelPath):L$($t.Extent.StartLineNumber)")
                }
            }

            # Strip single-line C# comments inside here-strings before checking AllocConsole / SetConsoleCtrlHandler calls
            $codeNoCSharpComments = [regex]::Replace($txt, '(?m)//.*$', '')
            if ($codeNoCSharpComments -match '\b(AllocConsole|SetConsoleCtrlHandler)\s*\(') {
                [void]$allocConHits.Add("$($sf.RelPath):L$($t.Extent.StartLineNumber) ($($matches[1]))")
            }
        }
    }

    if (Test-Path -LiteralPath $startCmd) {
        $cmdRaw = [System.IO.File]::ReadAllText($startCmd, [System.Text.UTF8Encoding]::new($false))
        if ($cmdRaw -match '(?i)-WindowStyle\s+Hidden') {
            [void]$wsHiddenHits.Add("start.cmd")
        }
    }

    Assert-UltixTest -Name "Zero unauthorized '-WindowStyle Hidden' across all PS files and start.cmd" `
        -Condition ($wsHiddenHits.Count -eq 0) `
        -Detail ($wsHiddenHits -join " ; ")

    Assert-UltixTest -Name "Zero AllocConsole / SetConsoleCtrlHandler P/Invoke declarations or calls" `
        -Condition ($allocConHits.Count -eq 0) `
        -Detail ($allocConHits -join " ; ")

    # ------------------------------------------
    # 4. MANIFEST ORDER & 1:1 MODULE COVERAGE
    # ------------------------------------------
    $manifestMods = @(Get-UltixManifestModules -MainScriptPath $mainFile)
    $diskMods     = @($moduleFiles | ForEach-Object { [System.IO.Path]::GetFileName($_.FullPath) })

    $missingOnDisk = @($manifestMods | Where-Object { $diskMods -notcontains $_ })
    $unlistedDisk  = @($diskMods | Where-Object { $manifestMods -notcontains $_ })

    Assert-UltixTest -Name "WinUltix.ps1 manifest matches src\Modules\*.ps1 1:1 (15 modules)" `
        -Condition (($manifestMods.Count -eq 15) -and ($missingOnDisk.Count -eq 0) -and ($unlistedDisk.Count -eq 0)) `
        -Detail "Manifest=$($manifestMods.Count), MissingOnDisk=[$($missingOnDisk -join ',')], Unlisted=[$($unlistedDisk -join ',')]"

    $idxRuntime  = [array]::IndexOf($manifestMods, "Core_Runtime.ps1")
    $idxEngine   = [array]::IndexOf($manifestMods, "Core_Engine.ps1")
    $idxUI       = [array]::IndexOf($manifestMods, "Core_UI.ps1")
    $idxProfiles = [array]::IndexOf($manifestMods, "Core_Profiles.ps1")
    $idxZ7A      = [array]::IndexOf($manifestMods, "Z7A_PreFlight.ps1")
    $idxZ7D      = [array]::IndexOf($manifestMods, "Z7D_UsbClassifier.ps1")
    $idxZ7B      = [array]::IndexOf($manifestMods, "Z7B_Diagnostics.ps1")
    $idxZ7C      = [array]::IndexOf($manifestMods, "Z7C_BusNetwork.ps1")
    $idxZ7Hw     = [array]::IndexOf($manifestMods, "Z7_Hardware.ps1")

    Assert-UltixTest -Name "Core boot order is strictly Core_Runtime (0) -> Core_Engine (1) -> Core_UI (2)" `
        -Condition (($idxRuntime -eq 0) -and ($idxEngine -eq 1) -and ($idxUI -eq 2)) `
        -Detail "Runtime=$idxRuntime, Engine=$idxEngine, UI=$idxUI"

    Assert-UltixTest -Name "Z7 dependency order: Z7D_UsbClassifier precedes Z7B/Z7C, and all Z7A..Z7D precede Z7_Hardware" `
        -Condition (($idxZ7D -lt $idxZ7B) -and ($idxZ7D -lt $idxZ7C) -and ($idxZ7A -lt $idxZ7Hw) -and ($idxZ7B -lt $idxZ7Hw) -and ($idxZ7C -lt $idxZ7Hw) -and ($idxZ7D -lt $idxZ7Hw)) `
        -Detail "Z7A=$idxZ7A, Z7D=$idxZ7D, Z7B=$idxZ7B, Z7C=$idxZ7C, Z7_Hardware=$idxZ7Hw"

    Assert-UltixTest -Name "Core_Profiles.ps1 loads strictly last in manifest (after Z1..Z7)" `
        -Condition ($idxProfiles -eq ($manifestMods.Count - 1)) `
        -Detail "Index=$idxProfiles / $($manifestMods.Count - 1)"

    # ------------------------------------------
    # 5. DUPLICATE TOP-LEVEL FUNCTION DETECTION
    # ------------------------------------------
    $fnOwnerMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $dupFns     = [System.Collections.Generic.List[string]]::new()
    $allModFns  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($sf in ($psFiles | Where-Object { $_.Kind -in @("Launcher", "Module") })) {
        $parsed = $astByRelPath[$sf.RelPath]
        if (-not $parsed.Success) { continue }
        foreach ($fn in (Get-UltixTopLevelFunctions -Ast $parsed.Ast)) {
            [void]$allModFns.Add($fn.Name)
            if ($fnOwnerMap.ContainsKey($fn.Name)) {
                [void]$dupFns.Add("$($fn.Name) ($($fnOwnerMap[$fn.Name]) vs $($sf.RelPath):L$($fn.Line))")
            } else {
                $fnOwnerMap[$fn.Name] = "$($sf.RelPath):L$($fn.Line)"
            }
        }
    }

    Assert-UltixTest -Name "Zero duplicate top-level function definitions across Launcher and all 15 Modules" `
        -Condition ($dupFns.Count -eq 0) `
        -Detail ($dupFns -join " ; ")

    # ------------------------------------------
    # 6. CORE_ENGINE RUNSPACE HYDRATION CONTRACTS ($fnRoster, $uiExcludeRegex, 3 Shims)
    # ------------------------------------------
    $ceParsed = $astByRelPath["src\Modules\Core_Engine.ps1"]
    $ceTopFns = @(Get-UltixTopLevelFunctions -Ast $ceParsed.Ast)
    $ceFnNames = @($ceTopFns | ForEach-Object { $_.Name })
    $asyncAst  = ($ceTopFns | Where-Object { $_.Name -eq "Invoke-AsyncTask" } | Select-Object -First 1).Ast

    Assert-UltixTest -Name "Core_Engine.ps1 exports Invoke-AsyncTask" -Condition ($null -ne $asyncAst)

    if ($null -ne $asyncAst) {
        # Extract $fnRoster fallback string literals via AST
        $rosterAssign = $asyncAst.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$fnRoster'
        }, $true)

        $rosterNames = @()
        if ($null -ne $rosterAssign) {
            $rosterIf = $rosterAssign.Find({
                param($n)
                $n -is [System.Management.Automation.Language.IfStatementAst]
            }, $true)
            if ($null -ne $rosterIf -and $null -ne $rosterIf.ElseClause) {
                $rosterNames = @($rosterIf.ElseClause.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.StringConstantExpressionAst]
                }, $true) | ForEach-Object { $_.Value })
            }
        }

        $missingInRoster = @($ceFnNames | Where-Object { $rosterNames -notcontains $_ })
        $extraInRoster   = @($rosterNames | Where-Object { $ceFnNames -notcontains $_ })

        Assert-UltixTest -Name "Core_Engine fallback `$fnRoster matches all $($ceFnNames.Count) Core_Engine functions 1:1" `
            -Condition (($rosterNames.Count -eq $ceFnNames.Count) -and ($missingInRoster.Count -eq 0) -and ($extraInRoster.Count -eq 0)) `
            -Detail "Roster=$($rosterNames.Count), Missing=[$($missingInRoster -join ',')], Extra=[$($extraInRoster -join ',')]"

        # Extract & evaluate $uiExcludeRegex expression via AST
        $uiRegexAssign = $asyncAst.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$uiExcludeRegex'
        }, $true)

        $uiRegexStr = $null
        $uiRegexObj = $null
        if ($null -ne $uiRegexAssign) {
            try {
                $uiRegexStr = & ([scriptblock]::Create($uiRegexAssign.Right.Extent.Text))
                $uiRegexObj = [regex]::new($uiRegexStr)
            } catch {
                $uiRegexObj = $null
            }
        }

        Assert-UltixTest -Name "Core_Engine `$uiExcludeRegex compiles cleanly as a valid .NET Regex" `
            -Condition ($null -ne $uiRegexObj -and -not [string]::IsNullOrWhiteSpace($uiRegexStr))

        if ($null -ne $uiRegexObj) {
            $rosterFalsePos = @($rosterNames | Where-Object { $uiRegexObj.IsMatch($_) })
            Assert-UltixTest -Name "`$uiExcludeRegex has zero false positives against all $($rosterNames.Count) Core_Engine helpers" `
                -Condition ($rosterFalsePos.Count -eq 0) `
                -Detail ($rosterFalsePos -join ", ")

            $mustKeepWorkers = @(
                "Resolve-UltixUsbEndpointInfo",
                "Get-UltixUsbPhysicalDevices",
                "Get-UltixStorageControllerDrives",
                "Set-UltixServiceStartConfig",
                "Set-UltixMemoryCompression",
                "Get-UltixBcdTimerFlags",
                "Unlock-UltixProtectedDoSvc",
                "Export-UltixHardwareSnapshot",
                "Import-UltixHardwareSnapshot",
                "Set-UltixCPPCState",
                "Clear-StartMenu",
                "Set-CustomDNS",
                "Invoke-ApplyPowerDisplay",
                "Invoke-ApplyUsbSecurity",
                "Invoke-ApplySRP",
                "Invoke-ApplyServices",
                "Invoke-ApplyTasks"
            )
            $workerFalsePos = @($mustKeepWorkers | Where-Object { $uiRegexObj.IsMatch($_) })
            Assert-UltixTest -Name "`$uiExcludeRegex preserves all cross-module domain workers ($($mustKeepWorkers.Count) checked)" `
                -Condition ($workerFalsePos.Count -eq 0) `
                -Detail ($workerFalsePos -join ", ")

            $mustExcludeUi = @(
                "Write-GUI",
                "Update-Progress",
                "Set-UltixRebootRequired",
                "Update-DNSLabel",
                "Format-UltixDnsDescription",
                "Show-ActionModal",
                "Show-UltixGridModal",
                "New-UltixButton",
                "New-UltixActionRow",
                "Initialize-Z1UI",
                "Initialize-Z7UI",
                "Export-WinUltixProfile",
                "Import-WinUltixProfile",
                "New-PreFlightShortcut",
                "Get-StartupState_Worker"
            )
            $missedUi = @($mustExcludeUi | Where-Object { -not $uiRegexObj.IsMatch($_) })
            Assert-UltixTest -Name "`$uiExcludeRegex excludes pure UI builders, shims and *_Worker routines ($($mustExcludeUi.Count) checked)" `
                -Condition ($missedUi.Count -eq 0) `
                -Detail ($missedUi -join ", ")
        }

        # Validate exactly 3 static SessionStateFunctionEntry shims and parse each shim body via AST
        $shimCmds = @($asyncAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -eq "New-Object" -and
            $n.Extent.Text -match 'SessionStateFunctionEntry'
        }, $true))

        $staticShims = [ordered]@{}
        foreach ($sc in $shimCmds) {
            $argArray = $sc.Find({
                param($n)
                $n -is [System.Management.Automation.Language.ArrayLiteralAst]
            }, $true)
            if ($null -ne $argArray -and $argArray.Elements.Count -ge 2 -and
                $argArray.Elements[0] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $argArray.Elements[1] -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                $staticShims[$argArray.Elements[0].Value] = $argArray.Elements[1].Value
            }
        }

        $expectedShims = @("Write-GUI", "Update-Progress", "Set-UltixRebootRequired")
        $actualShims   = @($staticShims.Keys)
        $shimExact     = ($actualShims.Count -eq 3) -and
                         (@($expectedShims | Where-Object { $actualShims -notcontains $_ }).Count -eq 0)

        Assert-UltixTest -Name "Invoke-AsyncTask injects exactly 3 SessionStateFunctionEntry UI shims" `
            -Condition $shimExact `
            -Detail "Actual=[$($actualShims -join ', ')]"

        $shimAstErrs = [System.Collections.Generic.List[string]]::new()
        foreach ($kvp in $staticShims.GetEnumerator()) {
            $sp = Test-UltixAstString -Content $kvp.Value
            if (-not $sp.Success) {
                [void]$shimAstErrs.Add("$($kvp.Key) => $($sp.ErrorSummary)")
            }
        }
        Assert-UltixTest -Name "All 3 SessionStateFunctionEntry shim bodies parse cleanly with PS 5.1 AST" `
            -Condition ($shimAstErrs.Count -eq 0) `
            -Detail ($shimAstErrs -join " ; ")

        $wgBody = if ($staticShims.Contains("Write-GUI")) { [string]$staticShims["Write-GUI"] } else { "" }
        Assert-UltixTest -Name "Runspace Write-GUI shim declares [AllowEmptyString()] to preserve blank separator lines" `
            -Condition ($wgBody -match '\[AllowEmptyString\(\)\]')
    }
} catch [System.OperationCanceledException] {
    # FailFast already recorded the failure
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 00_StaticRepo" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
