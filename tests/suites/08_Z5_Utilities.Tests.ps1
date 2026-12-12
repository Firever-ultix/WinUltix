# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 08: Z5_UTILITIES MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z5_Utilities.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero Registry/DNS/DoH/USB/SRP/Process Mutations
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

Initialize-UltixTestSuite -Name "08_Z5_Utilities" -Tier "Mock" -FailFast:$FailFast

function Get-Z5AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z5CmdParamValueAst {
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

try {
    $root        = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $modulesDir  = Join-Path -Path $root -ChildPath "src\Modules"
    $z5Path      = Join-Path -Path $modulesDir -ChildPath "Z5_Utilities.ps1"
    $z3Path      = Join-Path -Path $modulesDir -ChildPath "Z3_Registry.ps1"
    $runtimePath = Join-Path -Path $modulesDir -ChildPath "Core_Runtime.ps1"

    $z5Raw = [System.IO.File]::ReadAllText($z5Path, [System.Text.UTF8Encoding]::new($false))
    $z5Ast = (Test-UltixAstString -Content $z5Raw).Ast

    $z3Parsed = Test-UltixAstParse -FilePath $z3Path
    $z3TopFns = @(if ($z3Parsed.Success) { Get-UltixTopLevelFunctions -Ast $z3Parsed.Ast })

    $fnSrpGuid = Get-Z5AstFunction -RootAst $z5Ast -Name "Get-DeterministicSrpGuid"
    $fnGetSrp  = Get-Z5AstFunction -RootAst $z5Ast -Name "Get-RegState_SRP"
    $fnAppSrp  = Get-Z5AstFunction -RootAst $z5Ast -Name "Invoke-ApplySRP"
    $fnAppUsb  = Get-Z5AstFunction -RootAst $z5Ast -Name "Invoke-ApplyUsbSecurity"
    $fnSetDns  = Get-Z5AstFunction -RootAst $z5Ast -Name "Set-CustomDNS"
    $fnInitZ5  = Get-Z5AstFunction -RootAst $z5Ast -Name "Initialize-Z5UI"

    $classicLaunchers = @(
        "Start-ClassicNet",
        "Start-ClassicApps",
        "Start-ClassicSound",
        "Start-ClassicPrinters",
        "Start-ClassicSysProp",
        "Start-ClassicPower",
        "Start-ClassicGpoOrReg",
        "Start-ClassicCompMgmt"
    )

    # ------------------------------------------
    # 1. STATIC DOMAIN CONTRACTS (Z5_UTILITIES.PS1)
    # ------------------------------------------

    # 1a. Zero Z5 -> Z3 coupling, zero -Module "Z3_Registry" tags, universal -Module "Z5_Utilities" & $invokeSecReg without RefreshShell
    $z3CouplingHits = [System.Collections.Generic.List[string]]::new()
    foreach ($z3Fn in $z3TopFns) {
        if ($z5Raw -match ('\b' + [regex]::Escape($z3Fn.Name) + '\b')) {
            [void]$z3CouplingHits.Add($z3Fn.Name)
        }
    }
    $z3ModTagCount = ([regex]::Matches($z5Raw, '-Module\s+["'']Z3_Registry["'']')).Count

    $mutatorNames = @(
        "Set-UltixRegValue",
        "Remove-UltixRegItem",
        "Invoke-UltixExe",
        "Invoke-UltixStep",
        "Set-ProtectedServiceStart",
        "Stop-UltixProcess"
    )
    $mutatorCmds = @($z5Ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and ($mutatorNames -contains $n.GetCommandName())
    }, $true))
    $badModTags = [System.Collections.Generic.List[string]]::new()
    foreach ($mc in $mutatorCmds) {
        $mValAst = Get-Z5CmdParamValueAst -CmdAst $mc -ParamName "Module"
        $mValTxt = if ($null -ne $mValAst) { $mValAst.Extent.Text.Trim("'", '"') } else { "<missing>" }
        if ($mValTxt -ne "Z5_Utilities") {
            [void]$badModTags.Add("L$($mc.Extent.StartLineNumber):$($mc.GetCommandName())(-Module $mValTxt)")
        }
    }

    $secRegAssign = if ($null -ne $fnInitZ5) {
        $fnInitZ5.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$invokeSecReg'
        }, $true)
    } else { $null }
    $secRegTxt = if ($null -ne $secRegAssign) { $secRegAssign.Extent.Text } else { "" }
    $secRegOk  = ($secRegTxt -match '-ExecutorFunction\s+"Invoke-ApplyRegistry"') -and
                 ($secRegTxt -match 'Module\s*=\s*"Z5_Utilities"') -and
                 ($secRegTxt -notmatch 'RefreshShell')

    Assert-UltixTest -Name "[Static 1a] Zero Z5->Z3 coupling, zero Z3_Registry tags, all mutators tagged Z5_Utilities & `$invokeSecReg omits RefreshShell" `
        -Condition (($z3TopFns.Count -gt 0) -and ($z3CouplingHits.Count -eq 0) -and ($z3ModTagCount -eq 0) -and ($mutatorCmds.Count -ge 40) -and ($badModTags.Count -eq 0) -and $secRegOk) `
        -Detail "Z3Checked=$($z3TopFns.Count), Coupled=$($z3CouplingHits.Count), Z3Tags=$z3ModTagCount, Mutators=$($mutatorCmds.Count), BadTags=$($badModTags.Count), SecReg=$secRegOk"

    # 1b. Deterministic .Dispose() of fonts, brush, OpenFileDialog, MD5 & RegistryKey (plus zero Get-ChildItem in Invoke-ApplySRP)
    $initTxt       = if ($null -ne $fnInitZ5) { $fnInitZ5.Extent.Text } else { "" }
    $fontAllocs    = @([regex]::Matches($z5Raw, 'New-Object\s+System\.Drawing\.Font\b'))
    $fontsTracked  = ($initTxt -match '\$z5LocalFonts\s*=') -and
                     ($initTxt -match '\$z5LocalFonts\.AddRange\(') -and
                     ($initTxt -match '(?s)\$tabSec\.Add_Disposed\(\{[^}]*\$z5LocalFonts[^}]*\.Dispose\(\)')
    $brushDispose  = ($initTxt -match '(?s)\$bgBrush\s*=\s*New-Object\s+System\.Drawing\.SolidBrush\b.*?finally\s*\{\s*\$bgBrush\.Dispose\(\)\s*\}')
    $dlgDispose    = ($initTxt -match '(?s)\$dlg\s*=\s*New-Object\s+System\.Windows\.Forms\.OpenFileDialog\b.*?finally\s*\{\s*\$dlg\.Dispose\(\)\s*\}')
    $md5Dispose    = ($null -ne $fnSrpGuid) -and
                     ($fnSrpGuid.Extent.Text -match '(?s)\$md5\s*=\s*\[System\.Security\.Cryptography\.MD5\]::Create\(\).*?finally\s*\{[^}]*\$md5\.Dispose\(\)')
    $srpTxt        = if ($null -ne $fnAppSrp) { $fnAppSrp.Extent.Text } else { "" }
    $srpParentDisp = ($srpTxt -match '(?s)\$getHklmSubKeyNames\s*=\s*\{.*?OpenSubKey\(\$relPath,\s*\$false\).*?GetSubKeyNames\(\).*?finally\s*\{[^}]*\$parentKey\.Dispose\(\)')
    $srpGciCalls   = @(if ($null -ne $fnAppSrp) {
        $fnAppSrp.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Get-ChildItem"
        }, $true)
    })

    Assert-UltixTest -Name "[Static 1b] Deterministic .Dispose() for `$z5LocalFonts, `$bgBrush, `$dlg, `$md5 & `$parentKey (zero Get-ChildItem in Invoke-ApplySRP)" `
        -Condition (($fontAllocs.Count -eq 4) -and $fontsTracked -and $brushDispose -and $dlgDispose -and $md5Dispose -and $srpParentDisp -and ($srpGciCalls.Count -eq 0)) `
        -Detail "Fonts=$($fontAllocs.Count)/Tracked=$fontsTracked, Brush=$brushDispose, Dlg=$dlgDispose, MD5=$md5Dispose, ParentKey=$srpParentDisp, SrpGCI=$($srpGciCalls.Count)"

    # 1c. $btnAddSRP (Get-UltixRegValueMap + case-insensitive @($existingMap.Keys) + $protectedCoreBins) & $btnClrSRP (-ClearCustomRosterOnSuccess) + DNS label decoupling
    $btnAddAssign = if ($null -ne $fnInitZ5) {
        $fnInitZ5.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$btnAddSRP'
        }, $true)
    } else { $null }
    $btnClrAssign = if ($null -ne $fnInitZ5) {
        $fnInitZ5.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$btnClrSRP'
        }, $true)
    } else { $null }

    $btnAddTxt = if ($null -ne $btnAddAssign) { $btnAddAssign.Extent.Text } else { "" }
    $btnClrTxt = if ($null -ne $btnClrAssign) { $btnClrAssign.Extent.Text } else { "" }

    $addMapOk = ($btnAddTxt -match 'Get-UltixRegValueMap\s+-Path\s+\$regKey') -and
                ($btnAddTxt -match '@\(\$existingMap\.Keys\)') -and
                ($btnAddTxt -match '\$existingNames\s+-contains\s+\$valLabel') -and
                ($btnAddTxt -notmatch '\$existingMap\.Contains\(')

    $protRegexMatch = [regex]::Match($btnAddTxt, '\$protectedCoreBins\s*=\s*''([^'']+)''')
    $protGuardOk    = $false
    if ($protRegexMatch.Success) {
        $protPat     = $protRegexMatch.Groups[1].Value
        $mustBlock   = @("ntoskrnl.exe", "lsass.exe", "explorer.exe", "svchost.exe", "cmd.exe", "powershell.exe", "systray.exe", "gpupdate.exe", "msmpeng.exe", "WinUltix.exe")
        $missedBlock = @($mustBlock | Where-Object -FilterScript { $_ -notmatch $protPat })
        $allowsUser  = ("MyCustomTool.exe" -notmatch $protPat)
        $protGuardOk = ($missedBlock.Count -eq 0) -and $allowsUser
    }

    $clrDelegOk = ($btnClrTxt -match 'Invoke-ApplySRP\b[^\r\n]*-Operation\s+"Revert"[^\r\n]*-ClearCustomRosterOnSuccess') -and
                  ($btnClrTxt -match 'Get-RegState_SRP')
    $dnsRegOk   = ($initTxt -match '\bRegister-UltixDnsLabel\b') -and ($initTxt -notmatch '\$global:lblCurrentDNS')
    $srpMapOk   = ($null -ne $fnGetSrp) -and ($fnGetSrp.Extent.Text -match 'Get-UltixRegValueMap\s+-Path\s+\$customKey') -and
                  ($srpTxt -match 'Get-UltixRegValueMap\s+-Path\s+\$ifeoKey')

    Assert-UltixTest -Name "[Static 1c] `$btnAddSRP (Get-UltixRegValueMap + case-insensitive Keys + `$protectedCoreBins), `$btnClrSRP (-ClearCustomRosterOnSuccess) & DNS label decoupling" `
        -Condition ($addMapOk -and $protGuardOk -and $clrDelegOk -and $dnsRegOk -and $srpMapOk) `
        -Detail "AddMap=$addMapOk, ProtectedBins=$protGuardOk, ClrDeleg=$clrDelegOk, DnsLabelReg=$dnsRegOk, SrpMaps=$srpMapOk"

    # 1d. Set-CustomDNS -OnComplete guards Update-DNSLabel with ($null -eq $UltixSync) & Get-UltixTaskResult across Z5 async handlers
    $dnsUpdCalls = @(if ($null -ne $fnSetDns) {
        $fnSetDns.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Update-DNSLabel"
        }, $true)
    })
    $dnsGuardOk = $false
    if ($dnsUpdCalls.Count -eq 1) {
        $cur = $dnsUpdCalls[0].Parent
        while ($null -ne $cur -and $cur -ne $fnSetDns) {
            if ($cur -is [System.Management.Automation.Language.IfStatementAst]) {
                $condTxt = $cur.Clauses[0].Item1.Extent.Text
                if ($condTxt -match '\$null\s+-eq\s+\$UltixSync|\$UltixSync\s+-eq\s+\$null') {
                    $dnsGuardOk = $true
                    break
                }
            }
            $cur = $cur.Parent
        }
    }

    $z5MarkersOk  = $true
    $markerIssues = [System.Collections.Generic.List[string]]::new()
    foreach ($spec in @(
        @{ Name = "Set-CustomDNS";           Ast = $fnSetDns; Marker = "UltixDnsResult" }
        @{ Name = "Invoke-ApplySRP";         Ast = $fnAppSrp; Marker = "UltixSrpResult" }
        @{ Name = "Invoke-ApplyUsbSecurity"; Ast = $fnAppUsb; Marker = "UltixUsbResult" }
    )) {
        if ($null -eq $spec.Ast) {
            $z5MarkersOk = $false
            [void]$markerIssues.Add("$($spec.Name): missing")
            continue
        }
        $pat = 'Get-UltixTaskResult\s+-Output\s+\$taskOut\s+-MarkerProperty\s+"' + [regex]::Escape($spec.Marker) + '"'
        if ($spec.Ast.Extent.Text -notmatch $pat) {
            $z5MarkersOk = $false
            [void]$markerIssues.Add("$($spec.Name): missing Get-UltixTaskResult($($spec.Marker))")
        }
    }

    Assert-UltixTest -Name "[Static 1d] Set-CustomDNS guards Update-DNSLabel on (`$null -eq `$UltixSync) & all 3 Z5 async handlers use Get-UltixTaskResult" `
        -Condition ($dnsGuardOk -and $z5MarkersOk) `
        -Detail $(if ($markerIssues.Count -eq 0) { "UpdateDnsLabelGuard=$dnsGuardOk, Markers=3/3" } else { $markerIssues -join " | " })

    # 1e. All 8 Start-Classic* launchers enforce try/catch + Start-Process -ErrorAction Stop + Write-GUI [ERROR]
    $badClassicStatic = [System.Collections.Generic.List[string]]::new()
    foreach ($cf in $classicLaunchers) {
        $cAst = Get-Z5AstFunction -RootAst $z5Ast -Name $cf
        if ($null -eq $cAst) {
            [void]$badClassicStatic.Add("${cf}:missing")
            continue
        }
        $tries     = @($cAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.TryStatementAst] }, $true))
        $catches   = @($cAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CatchClauseAst] }, $true))
        $spCmds    = @($cAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Start-Process" }, $true))
        $allSpStop = ($spCmds.Count -ge 1)
        foreach ($spc in $spCmds) {
            $eaAst = Get-Z5CmdParamValueAst -CmdAst $spc -ParamName "ErrorAction"
            if ($null -eq $eaAst -or $eaAst.Extent.Text.Trim("'", '"') -ine "Stop") {
                $allSpStop = $false
                break
            }
        }
        $catchHasErr = ($catches.Count -ge 1) -and (@($catches | Where-Object -FilterScript { $_.Body.Extent.Text -match 'Write-GUI[^\r\n]*\[ERROR\]' }).Count -eq $catches.Count)
        if (-not ($tries.Count -ge 1 -and $allSpStop -and $catchHasErr)) {
            [void]$badClassicStatic.Add("${cf}(Try=$($tries.Count),SpStop=$allSpStop,CatchErr=$catchHasErr)")
        }
    }
    Assert-UltixTest -Name "[Static 1e] All 8 Start-Classic* launchers enforce try/catch, Start-Process -ErrorAction Stop & Write-GUI [ERROR]" `
        -Condition ($badClassicStatic.Count -eq 0) `
        -Detail $(if ($badClassicStatic.Count -eq 0) { "8/8 verified" } else { $badClassicStatic -join "; " })

    # ------------------------------------------
    # 2. LOAD Z5_UTILITIES & VERIFY PRIVACY / SYSTEMBOOT CATALOG CONTRACTS
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        # Compile real [WinUltix.NativeMethods] if not yet in AppDomain so GetTotalPhysicalMemoryKB() runs cleanly
        if ($null -eq ([System.Management.Automation.PSTypeName]'WinUltix.NativeMethods').Type) {
            . $runtimePath
        }
        [void](Import-UltixModuleFunctions -RepoRoot $root -FunctionNames @("Get-UltixTaskResult", "Get-UltixDnsCatalog"))
        . $z5Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Loaded Z5_Utilities.ps1, [WinUltix.NativeMethods] and Core_Engine helpers cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z5_Utilities behavioral tests after load failure.")
    }

    $catalogIso = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-RegState_Privacy", "Get-RegState_SystemBoot") `
        -ScriptBlock {
            Set-StrictMode -Off

            # Hermetic pass-through mock: inspects raw rules without reading real HKLM/HKCU
            Set-Item -Path "Function:\global:Invoke-RegistryAudit" -Value {
                param([array]$Rules)
                return @($Rules)
            } -Force

            $validTypes = @("DWord", "String", "ExpandString", "QWord", "Binary", "MultiString")

            $validateCatalog = {
                param([string]$Label, [array]$Rules)
                $issues = [System.Collections.Generic.List[string]]::new()
                $seen   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                $optIns = [System.Collections.Generic.List[string]]::new()
                $byName = @{}

                foreach ($r in $Rules) {
                    $disp = [string]$r.UIDisplayName
                    if ([string]::IsNullOrWhiteSpace($disp)) {
                        [void]$issues.Add("${Label}: empty UIDisplayName")
                    } elseif (-not $seen.Add($disp)) {
                        [void]$issues.Add("${Label}: duplicate UIDisplayName '$disp'")
                    }
                    if ([string]::IsNullOrWhiteSpace([string]$r.Path)) { [void]$issues.Add("${Label}::${disp} missing Path") }
                    if (-not $r.ContainsKey("Name") -or [string]::IsNullOrWhiteSpace([string]$r.Name)) { [void]$issues.Add("${Label}::${disp} missing Name") }
                    if (-not $r.ContainsKey("Expected") -or $null -eq $r.Expected) { [void]$issues.Add("${Label}::${disp} missing Expected") }
                    if (-not $r.ContainsKey("Default") -or $null -eq $r.Default)   { [void]$issues.Add("${Label}::${disp} missing Default") }
                    if (-not ($validTypes -contains [string]$r.Type)) { [void]$issues.Add("${Label}::${disp} invalid Type '$($r.Type)'") }
                    if ($null -ne $r.Expected -and $null -ne $r.Default -and ([string]$r.Expected -eq [string]$r.Default)) {
                        [void]$issues.Add("${Label}::${disp} Expected equals Default ($($r.Expected))")
                    }
                    if ($r.ContainsKey("OptIn") -and $r.OptIn -eq $true) {
                        [void]$optIns.Add([string]$r.Name)
                    }
                    $byName[[string]$r.Name] = $r
                }
                return [PSCustomObject]@{
                    Count  = $Rules.Count
                    Issues = @($issues)
                    OptIns = @($optIns)
                    ByName = $byName
                }
            }

            $privRules = @(Get-RegState_Privacy)
            $bootRules = @(Get-RegState_SystemBoot)
            $ramKB     = [WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()

            $pRes = & $validateCatalog "Privacy" $privRules
            $bRes = & $validateCatalog "SystemBoot" $bootRules

            $expectedPrivOptIn = @(
                "GlobalUserDisabled",
                "LetAppsAccessIdentity",
                "LetAppsAccessAccountInfo",
                "LetAppsAccessBluetooth",
                "LetAppsAccessRadios",
                "LetAppsAccessNotifications",
                "LetAppsAccessCamera",
                "LetAppsAccessMicrophone"
            )
            $missPrivOpt = @($expectedPrivOptIn | Where-Object -FilterScript { -not ($pRes.OptIns -contains $_) })
            $extrPrivOpt = @($pRes.OptIns       | Where-Object -FilterScript { -not ($expectedPrivOptIn -contains $_) })
            $privOptOk   = ($pRes.OptIns.Count -eq 8) -and ($missPrivOpt.Count -eq 0) -and ($extrPrivOpt.Count -eq 0)

            $wpbtRule  = $bRes.ByName["DisableWpbtExecution"]
            $svcRule   = $bRes.ByName["SvcHostSplitThresholdInKB"]
            $serRule   = $bRes.ByName["StartupDelayInMSec"]
            $rdpRule   = $bRes.ByName["fDenyTSConnections"]
            $svcValids = @(if ($null -ne $svcRule) { $svcRule.ValidValues })

            $bootDomOk = ($ramKB -gt 0) -and
                         ($null -ne $wpbtRule) -and ($wpbtRule.Expected -eq 1) -and ($wpbtRule.Default -eq 0) -and
                         ($null -ne $svcRule) -and ($svcRule.Expected -eq $ramKB) -and ($svcRule.Default -eq 3670016) -and
                         ($svcValids.Count -eq 2) -and ($svcValids -contains $ramKB) -and ($svcValids -contains ($ramKB + 1048576)) -and
                         ($null -ne $serRule) -and ($serRule.Expected -eq 0) -and ($serRule.Default -eq "DELETE_KEY") -and
                         ($null -ne $rdpRule) -and ($rdpRule.Expected -eq 1) -and ($rdpRule.Default -eq 0) -and ($rdpRule.OptIn -eq $true) -and
                         ($bRes.OptIns.Count -eq 1) -and ($bRes.OptIns[0] -eq "fDenyTSConnections")

            return [PSCustomObject]@{
                PrivCount  = $pRes.Count
                PrivIssues = @($pRes.Issues)
                PrivOptOk  = $privOptOk
                PrivOptDet = "OptIn=$($pRes.OptIns.Count)/8, Missing=[$($missPrivOpt -join ',')], Extra=[$($extrPrivOpt -join ',')]"
                BootCount  = $bRes.Count
                BootIssues = @($bRes.Issues)
                BootDomOk  = $bootDomOk
                RamKB      = $ramKB
            }
        }

    $catObj = if ($catalogIso.Output.Count -gt 0) { $catalogIso.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Catalog 2a] Get-RegState_Privacy: 53 rules, unique UIDisplayName, symmetric Expected/Default & exact 8 OptIn rules" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and ($catObj.PrivCount -eq 53) -and ($catObj.PrivIssues.Count -eq 0) -and $catObj.PrivOptOk) `
        -Detail $(if ($catalogIso.HadErrors) { $catalogIso.Errors -join "; " } elseif ($null -ne $catObj -and $catObj.PrivIssues.Count -gt 0) { $catObj.PrivIssues -join " | " } elseif ($null -ne $catObj) { "Count=$($catObj.PrivCount), $($catObj.PrivOptDet)" } else { "No result" })

    Assert-UltixTest -Name "[Catalog 2b] Get-RegState_SystemBoot: 9 rules (WPBT, dynamic SvcHostSplitThresholdInKB ValidValues, DELETE_KEY StartupDelay, RDP OptIn)" `
        -Condition ((-not $catalogIso.HadErrors) -and ($null -ne $catObj) -and ($catObj.BootCount -eq 9) -and ($catObj.BootIssues.Count -eq 0) -and $catObj.BootDomOk) `
        -Detail $(if ($null -ne $catObj -and $catObj.BootIssues.Count -gt 0) { $catObj.BootIssues -join " | " } elseif ($null -ne $catObj) { "Count=$($catObj.BootCount), RamKB=$($catObj.RamKB)" } else { "No result" })

    # ------------------------------------------
    # 3. SRP + IFEO: GET-DETERMINISTICSRPGUID, GET-REGSTATE_SRP & INVOKE-APPLYSRP
    # ------------------------------------------
    $isoSrp = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-DeterministicSrpGuid", "Get-RegState_SRP", "Invoke-ApplySRP", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            # 3a. Get-DeterministicSrpGuid determinism & format
            $sampleA   = "$env:SystemDrive\Program Files\Demo\Tool.exe"
            $sampleB   = "$env:SystemDrive\program files\demo\tool.exe"
            $sampleC   = "$env:SystemDrive\Program Files\Demo\Other.exe"
            $g1        = Get-DeterministicSrpGuid -InputString $sampleA
            $g2        = Get-DeterministicSrpGuid -InputString $sampleB
            $g3        = Get-DeterministicSrpGuid -InputString $sampleC
            $guidRegex = '^\{[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\}$'
            $guidOk    = ($g1 -eq $g2) -and ($g1 -ne $g3) -and ($g1 -match $guidRegex) -and ($g3 -match $guidRegex)

            # 3b. Get-RegState_SRP hermetic tests (5 built-ins + custom roster + scoped FilterFullPath vs global Debugger)
            $srpRoot   = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
            $srpBase   = "$srpRoot\0\Paths"
            $ifeoBase  = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
            $customKey = "HKLM:\SOFTWARE\WinUltix\SRP"
            $nullStub  = "$env:SystemRoot\System32\systray.exe"

            $widgetsPath   = "$env:ProgramFiles\WindowsApps\MicrosoftWindows.Client.WebExperience*\Dashboard\Widgets.exe"
            $compatPath    = "$env:windir\System32\CompatTelRunner.exe"
            $customConPath = "$env:SystemDrive\__WinUltix_Mock__\Apps\CustomTool.exe"
            $customWldPath = "$env:SystemDrive\__WinUltix_Mock__\Wild*\CustomWild.exe"

            $guidWidgets = Get-DeterministicSrpGuid -InputString $widgetsPath
            $guidCompat  = Get-DeterministicSrpGuid -InputString $compatPath
            $guidCustCon = Get-DeterministicSrpGuid -InputString $customConPath
            $guidCustWld = Get-DeterministicSrpGuid -InputString $customWldPath

            $stateFixtures = @{
                CustomMap = [ordered]@{
                    "CustomTool.exe" = $customConPath
                    "CustomWild.exe" = $customWldPath
                }
                RegProps  = @{}
                Existing  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }

            Set-Item -Path "Function:\global:Get-UltixRegValueMap" -Value {
                param([string]$Path)
                if ($Path -eq $customKey) { return $stateFixtures.CustomMap }
                return [ordered]@{}
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $stateFixtures.Existing.Contains($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($stateFixtures.RegProps.ContainsKey($p)) { return $stateFixtures.RegProps[$p] }
                return $null
            } -Force

            # Active Safer master: Widgets locked globally, Compat missing IFEO, CustomTool locked via scoped FilterFullPath, CustomWild unlocked
            $stateFixtures.RegProps[$srpRoot]                = [PSCustomObject]@{ DefaultLevel = 262144; TransparentEnabled = 1 }
            $stateFixtures.RegProps["$srpBase\$guidWidgets"] = [PSCustomObject]@{ SaferFlags = 0; ItemData = $widgetsPath }
            $stateFixtures.RegProps["$srpBase\$guidCompat"]  = [PSCustomObject]@{ SaferFlags = 0; ItemData = $compatPath }
            $stateFixtures.RegProps["$srpBase\$guidCustCon"] = [PSCustomObject]@{ SaferFlags = 0; ItemData = $customConPath }
            $stateFixtures.RegProps["$srpBase\$guidCustWld"] = [PSCustomObject]@{ SaferFlags = 0; ItemData = $customWldPath }

            [void]$stateFixtures.Existing.Add("$ifeoBase\Widgets.exe")
            $stateFixtures.RegProps["$ifeoBase\Widgets.exe"] = [PSCustomObject]@{ Debugger = $nullStub; UseFilter = $null }

            [void]$stateFixtures.Existing.Add("$ifeoBase\CustomTool.exe")
            $stateFixtures.RegProps["$ifeoBase\CustomTool.exe"]              = [PSCustomObject]@{ Debugger = $null; UseFilter = 1 }
            $stateFixtures.RegProps["$ifeoBase\CustomTool.exe\$guidCustCon"] = [PSCustomObject]@{ Debugger = $nullStub; FilterFullPath = $customConPath }

            $srpScan1  = @(Get-RegState_SRP)
            $scanByExe = @{}
            foreach ($s in $srpScan1) { $scanByExe[$s.ActionData.ExeName] = $s }

            $builtIns   = @($srpScan1 | Where-Object -FilterScript { -not $_.ActionData.IsCustom })
            $customs    = @($srpScan1 | Where-Object -FilterScript { $_.ActionData.IsCustom })
            $optInItems = @($srpScan1 | Where-Object -FilterScript { $_.OptIn })

            # Wrong FilterFullPath on scoped custom target must report IsDetected=$true
            $stateFixtures.RegProps["$ifeoBase\CustomTool.exe\$guidCustCon"] = [PSCustomObject]@{ Debugger = $nullStub; FilterFullPath = "$env:SystemDrive\Other\CustomTool.exe" }
            $srpScanMismatch = @(Get-RegState_SRP)
            $mismatchItem    = @($srpScanMismatch | Where-Object -FilterScript { $_.ActionData.ExeName -eq "CustomTool.exe" }) | Select-Object -First 1

            # Global Debugger fallback on custom concrete target reports IsDetected=$false
            $stateFixtures.RegProps["$ifeoBase\CustomTool.exe"] = [PSCustomObject]@{ Debugger = $nullStub; UseFilter = 0 }
            $srpScanFallback = @(Get-RegState_SRP)
            $fallbackItem    = @($srpScanFallback | Where-Object -FilterScript { $_.ActionData.ExeName -eq "CustomTool.exe" }) | Select-Object -First 1

            # Inactive Safer master forces IsDetected=$true even when IFEO is present
            $stateFixtures.RegProps[$srpRoot] = [PSCustomObject]@{ DefaultLevel = 0; TransparentEnabled = 0 }
            $srpScanNoMaster = @(Get-RegState_SRP)
            $noMasterWidgets = @($srpScanNoMaster | Where-Object -FilterScript { $_.ActionData.ExeName -eq "Widgets.exe" }) | Select-Object -First 1

            $getSrpOk = ($builtIns.Count -eq 5) -and ($customs.Count -eq 2) -and
                        ($optInItems.Count -eq 1) -and ($optInItems[0].ActionData.ExeName -eq "MicrosoftEdgeUpdate.exe") -and
                        ($scanByExe["Widgets.exe"].IsDetected -eq $false) -and
                        ($scanByExe["CompatTelRunner.exe"].IsDetected -eq $true) -and
                        ($scanByExe["CustomTool.exe"].IsDetected -eq $false) -and
                        ($scanByExe["CustomWild.exe"].IsDetected -eq $true) -and
                        ($mismatchItem.IsDetected -eq $true) -and
                        ($fallbackItem.IsDetected -eq $false) -and
                        ($noMasterWidgets.IsDetected -eq $true)

            # 3c. Invoke-ApplySRP isolated dry-runs (Apply wildcard vs concrete custom, Stop-UltixProcess -PassThru, gpupdate exit 0 vs non-zero/throw)
            $rec = @{
                GuiLogs        = [System.Collections.Generic.List[string]]::new()
                SetReg         = [System.Collections.Generic.List[PSCustomObject]]::new()
                RemReg         = [System.Collections.Generic.List[PSCustomObject]]::new()
                Steps          = [System.Collections.Generic.List[string]]::new()
                StopProcs      = [System.Collections.Generic.List[string]]::new()
                ExeCalls       = [System.Collections.Generic.List[PSCustomObject]]::new()
                LastResult     = $null
                GpExitCode     = 0
                GpThrow        = $false
                KillMap        = @{}
                ExistingPaths  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                PropMap        = @{}
                RegValueMaps   = @{}
                ThrowOnRemPath = ""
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
                return $rec.ExistingPaths.Contains($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($rec.PropMap.ContainsKey($p)) { return $rec.PropMap[$p] }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-UltixRegValueMap" -Value {
                param([string]$Path)
                if ($rec.RegValueMaps.ContainsKey($Path)) { return $rec.RegValueMaps[$Path] }
                return [ordered]@{}
            } -Force
            Set-Item -Path "Function:\global:New-Item" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [switch]$Force)
                $null = $Force
                [void]$rec.ExistingPaths.Add($Path)
                return [PSCustomObject]@{ FullName = $Path }
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                [void]$rec.SetReg.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type; Module = $Module })
                [void]$rec.ExistingPaths.Add($Path)
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                if (-not [string]::IsNullOrEmpty($rec.ThrowOnRemPath) -and $Path -eq $rec.ThrowOnRemPath) {
                    throw [System.UnauthorizedAccessException]::new("Simulated SRP remove denial on $Path")
                }
                [void]$rec.RemReg.Add([PSCustomObject]@{ Path = $Path; Name = $Name; IgnoreMissing = $IgnoreMissing.IsPresent; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "CORE")
                $null = $SuccessOutput, $Module
                [void]$rec.Steps.Add($Command)
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                $n = [string](@($Name)[0])
                [void]$rec.StopProcs.Add($n)
                $kr = if ($rec.KillMap.ContainsKey($n)) { $rec.KillMap[$n] } else { [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true } }
                if ($PassThru.IsPresent) { return $kr }
                return $kr.Killed
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "CORE")
                [void]$rec.ExeCalls.Add([PSCustomObject]@{ FilePath = $FilePath; ArgLine = ($Arguments -join " "); Module = $Module })
                if ($rec.GpThrow) { throw [System.InvalidOperationException]::new("Simulated gpupdate launch failure") }
                return $rec.GpExitCode
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $outerSync = Get-Variable -Name "UltixSync" -Scope Global -ValueOnly -ErrorAction SilentlyContinue
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $outerSync -and $null -ne $outerSync.Logs) {
                    $ln = $null
                    while ($outerSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                }
                $rec.LastResult = Get-UltixTaskResult -Output $out -MarkerProperty "UltixSrpResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $resetRec = {
                $rec.GuiLogs.Clear(); $rec.SetReg.Clear(); $rec.RemReg.Clear()
                $rec.Steps.Clear(); $rec.StopProcs.Clear(); $rec.ExeCalls.Clear()
                $rec.LastResult = $null; $rec.GpExitCode = 0; $rec.GpThrow = $false
                $rec.ThrowOnRemPath = ""; $rec.ExistingPaths.Clear(); $rec.PropMap = @{}; $rec.RegValueMaps = @{}
            }

            $itemWildcard = [PSCustomObject]@{
                UIDisplayName = "SRP+IFEO Lock: Widgets"
                ActionData    = @{ TargetPath = $widgetsPath; ExeName = "Widgets.exe"; IsCustom = $false }
            }
            $itemCustomConcrete = [PSCustomObject]@{
                UIDisplayName = "SRP+IFEO Lock (Custom): CustomTool.exe"
                ActionData    = @{ TargetPath = $customConPath; ExeName = "CustomTool.exe"; IsCustom = $true }
            }

            # Apply Case 1: wildcard -> global Debugger (no UseFilter) + custom concrete -> UseFilter=1 + FilterFullPath + Stop-UltixProcess + gpupdate exit 0
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.KillMap = @{
                "Widgets"    = [PSCustomObject]@{ Found = 1; Killed = 1; Exited = 0; Failed = 0; AllTerminated = $true }
                "CustomTool" = [PSCustomObject]@{ Found = 1; Killed = 0; Exited = 0; Failed = 1; AllTerminated = $false }
            }
            Invoke-ApplySRP -SelectedItems @($itemWildcard, $itemCustomConcrete) -Operation "Apply"

            $aRes          = $rec.LastResult
            $wIfeoKey      = "$ifeoBase\Widgets.exe"
            $cIfeoKey      = "$ifeoBase\CustomTool.exe"
            $cFilterSub    = "$cIfeoKey\$guidCustCon"
            $wildRemUf     = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -eq $wIfeoKey -and $_.Name -eq "UseFilter" }).Count -eq 1)
            $wildSetDbg    = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $wIfeoKey -and $_.Name -eq "Debugger" -and $_.Value -eq $nullStub }).Count -eq 1)
            $wildNoFilter  = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -like "$wIfeoKey*" -and $_.Name -eq "FilterFullPath" }).Count -eq 0)
            $custSetUf     = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $cIfeoKey -and $_.Name -eq "UseFilter" -and $_.Value -eq 1 }).Count -eq 1)
            $custSetFfp    = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $cFilterSub -and $_.Name -eq "FilterFullPath" -and $_.Value -eq $customConPath }).Count -eq 1)
            $custSetSubDbg = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $cFilterSub -and $_.Name -eq "Debugger" -and $_.Value -eq $nullStub }).Count -eq 1)
            $custNoGlobDbg = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $cIfeoKey -and $_.Name -eq "Debugger" }).Count -eq 0)
            $killLogsOk    = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[OK\] Flushed active process \(Widgets\)' }).Count -eq 1) -and
                             (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[\!\] Active process \(CustomTool\) could not be terminated' }).Count -eq 1)
            $gpOkCall      = ($rec.ExeCalls.Count -eq 1) -and ($rec.ExeCalls[0].FilePath -eq "gpupdate.exe") -and ($rec.ExeCalls[0].ArgLine -eq "/force")
            $applyBlankEnd = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -eq "")
            $applyOk = ($null -ne $aRes) -and $aRes.PolicyChanged -and ($aRes.ExitCode -eq 0) -and (-not $aRes.GpUpdateFailed) -and ($aRes.ErrorCount -eq 0) -and
                       $wildRemUf -and $wildSetDbg -and $wildNoFilter -and $custSetUf -and $custSetFfp -and $custSetSubDbg -and $custNoGlobDbg -and
                       $killLogsOk -and $gpOkCall -and $applyBlankEnd

            # Apply Case 2: gpupdate.exe /force returns non-zero & throw -> GpUpdateFailed=$true + ErrorCount=1 + [ERROR] + nested $UltixSync omits blank line
            & $resetRec
            $nestedSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            $rec.GpExitCode = 5
            $rec.KillMap    = @{}
            Invoke-ApplySRP -SelectedItems @($itemWildcard) -Operation "Apply"

            $gpFailRes = $rec.LastResult
            $gpFailLog = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] gpupdate\.exe /force failed \(ExitCode: 5\)' }).Count -eq 1)
            $nestedNoB = ($rec.GuiLogs.Count -gt 0) -and ($rec.GuiLogs[$rec.GuiLogs.Count - 1] -ne "")

            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.GpThrow = $true
            Invoke-ApplySRP -SelectedItems @($itemWildcard) -Operation "Apply"
            $gpThrowOk = ($null -ne $rec.LastResult) -and $rec.LastResult.GpUpdateFailed -and ($rec.LastResult.ErrorCount -eq 1) -and
                         (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Failed to execute gpupdate\.exe /force' }).Count -eq 1)

            $gpFailOk = ($null -ne $gpFailRes) -and $gpFailRes.GpUpdateFailed -and ($gpFailRes.ExitCode -eq 5) -and ($gpFailRes.ErrorCount -eq 1) -and $gpFailLog -and $nestedNoB -and $gpThrowOk

            # Revert Case 1: -ClearCustomRosterOnSuccess with 0 errors purges HKLM:\SOFTWARE\WinUltix\SRP
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            [void]$rec.ExistingPaths.Add($cIfeoKey)
            [void]$rec.ExistingPaths.Add($cFilterSub)
            [void]$rec.ExistingPaths.Add($customKey)
            $rec.PropMap[$cIfeoKey] = [PSCustomObject]@{ WinUltixManaged = 1; Debugger = $null }
            Invoke-ApplySRP -SelectedItems @($itemCustomConcrete) -Operation "Revert" -ClearCustomRosterOnSuccess

            $revOkRes     = $rec.LastResult
            $revPurgedKey = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -eq $customKey -and $_.Name -eq "" }).Count -eq 1)
            $revRemovedSb = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -eq $cFilterSub -and $_.Name -eq "" }).Count -eq 1)
            $revCleanOk   = ($null -ne $revOkRes) -and ($revOkRes.ErrorCount -eq 0) -and $revOkRes.CustomRosterCleared -and $revPurgedKey -and $revRemovedSb

            # Revert Case 2: -ClearCustomRosterOnSuccess with ErrorCount > 0 RETAINS HKLM:\SOFTWARE\WinUltix\SRP
            & $resetRec
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            [void]$rec.ExistingPaths.Add($cIfeoKey)
            [void]$rec.ExistingPaths.Add($cFilterSub)
            [void]$rec.ExistingPaths.Add($customKey)
            $rec.PropMap[$cIfeoKey] = [PSCustomObject]@{ WinUltixManaged = 1; Debugger = $null }
            $rec.ThrowOnRemPath     = $cFilterSub
            Invoke-ApplySRP -SelectedItems @($itemCustomConcrete) -Operation "Revert" -ClearCustomRosterOnSuccess

            $revErrRes     = $rec.LastResult
            $revKeptRoster = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -eq $customKey }).Count -eq 0)
            $revRetainLog  = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match 'Retained custom SRP roster \(HKLM:\\SOFTWARE\\WinUltix\\SRP\) because 1 revert error' }).Count -eq 1)
            $revKeepOk     = ($null -ne $revErrRes) -and ($revErrRes.ErrorCount -eq 1) -and (-not $revErrRes.CustomRosterCleared) -and $revKeptRoster -and $revRetainLog

            return [PSCustomObject]@{
                GuidOk       = $guidOk;     GuidDetail   = "$g1"
                GetSrpOk     = $getSrpOk;   GetSrpDetail = "BuiltIn=$($builtIns.Count), Custom=$($customs.Count), OptIn=$($optInItems.Count)"
                ApplyOk      = $applyOk;    ApplyDetail  = "WildGlobal=$($wildRemUf -and $wildSetDbg -and $wildNoFilter), CustScoped=$($custSetUf -and $custSetFfp -and $custSetSubDbg), Kill=$killLogsOk, Gp=$gpOkCall"
                GpFailOk     = $gpFailOk;   GpFailDetail = "GpFailed=$($gpFailRes.GpUpdateFailed), Err=$($gpFailRes.ErrorCount), ThrowOk=$gpThrowOk, NestedNoBlank=$nestedNoB"
                RevCleanOk   = $revCleanOk; RevKeepOk    = $revKeepOk
            }
        }

    # Dedicated clean Runspace for empty/non-empty Safer root & IFEO parent cleanup (Add-Type outside mocked Test-Path)
    if ($null -eq ([System.Management.Automation.PSTypeName]'WinUltix.TestMockRegistryKey').Type) {
        Add-Type -TypeDefinition 'namespace WinUltix { public sealed class TestMockRegistryKey : System.IDisposable { private readonly string[] _names; public TestMockRegistryKey(string[] names) { _names = names ?? new string[0]; } public string[] GetSubKeyNames() { return _names; } public void Dispose() { } } }'
    }

    $isoSrpCleanup = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-DeterministicSrpGuid", "Invoke-ApplySRP", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $srpDefText     = (Get-Command -Name "Invoke-ApplySRP" -CommandType Function).Definition
            $openSubLiteral = '$parentKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($relPath, $false)'
            $virtualizedDef = $srpDefText.Replace($openSubLiteral, '$parentKey = Invoke-UltixVirtualHklmOpenSubKey -RelPath $relPath')
            if ($virtualizedDef -eq $srpDefText) {
                throw "Failed to virtualize OpenSubKey read inside Invoke-ApplySRP."
            }
            Set-Item -Path "Function:\local:Invoke-ApplySRP_VirtualHklm" -Value ([scriptblock]::Create($virtualizedDef)) -Force

            $srpRoot       = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
            $srpBase       = "$srpRoot\0\Paths"
            $ifeoBase      = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
            $cIfeoKey      = "$ifeoBase\CustomTool.exe"
            $customConPath = "$env:SystemDrive\__WinUltix_Mock__\Apps\CustomTool.exe"
            $widgetsPath   = "$env:ProgramFiles\WindowsApps\MicrosoftWindows.Client.WebExperience*\Dashboard\Widgets.exe"
            $guidCustCon   = Get-DeterministicSrpGuid -InputString $customConPath
            $guidWidgets   = Get-DeterministicSrpGuid -InputString $widgetsPath
            $cFilterSub    = "$cIfeoKey\$guidCustCon"

            $vSubMap = @{
                "SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"                        = [System.Collections.Generic.List[string]]::new()
                "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\CustomTool.exe" = [System.Collections.Generic.List[string]]::new()
            }
            Set-Variable -Name "UltixVirtualHklmSubMap" -Scope Global -Value $vSubMap

            $remReg   = [System.Collections.Generic.List[PSCustomObject]]::new()
            $existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $props    = @{}
            $lastRes  = @{ Value = $null }

            Set-Item -Path "Function:\global:Invoke-UltixVirtualHklmOpenSubKey" -Value {
                param([string]$RelPath)
                $subMap = Get-Variable -Name "UltixVirtualHklmSubMap" -Scope Global -ValueOnly
                if ($subMap.ContainsKey($RelPath)) {
                    return [WinUltix.TestMockRegistryKey]::new([string[]]$subMap[$RelPath].ToArray())
                }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $existing.Contains($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($props.ContainsKey($p)) { return $props[$p] }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Get-UltixRegValueMap" -Value { param([string]$Path) $null = $Path; return [ordered]@{} } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value { param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "CORE") $null = $FilePath, $Arguments, $Module; return 0 } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                $null = $IgnoreMissing, $Module
                [void]$remReg.Add([PSCustomObject]@{ Path = $Path; Name = $Name })
                if ($Path -eq "$srpBase\$guidCustCon" -and [string]::IsNullOrEmpty($Name)) {
                    [void]$vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Remove($guidCustCon)
                }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $lastRes.Value = Get-UltixTaskResult -Output $out -MarkerProperty "UltixSrpResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $itemCustomConcrete = [PSCustomObject]@{
                UIDisplayName = "SRP+IFEO Lock (Custom): CustomTool.exe"
                ActionData    = @{ TargetPath = $customConPath; ExeName = "CustomTool.exe"; IsCustom = $true }
            }

            # 3d-i: Last SRP rule removed -> empty Safer root AND empty IFEO parent key are purged
            $remReg.Clear(); $existing.Clear(); $props = @{}; $lastRes.Value = $null
            $vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Clear()
            [void]$vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Add($guidCustCon)
            [void]$existing.Add($srpBase); [void]$existing.Add($cIfeoKey); [void]$existing.Add($cFilterSub)
            $props["$srpBase\$guidCustCon"] = [PSCustomObject]@{ ItemData = $customConPath }
            $props[$cIfeoKey]               = [PSCustomObject]@{ WinUltixManaged = 1; Debugger = $null }

            Invoke-ApplySRP_VirtualHklm -SelectedItems @($itemCustomConcrete) -Operation "Revert"
            $vEmptySaferRemoved = (@($remReg | Where-Object -FilterScript { $_.Path -eq $srpRoot -and $_.Name -eq "" }).Count -eq 1)
            $vEmptyIfeoRemoved  = (@($remReg | Where-Object -FilterScript { $_.Path -eq $cIfeoKey -and $_.Name -eq "" }).Count -eq 1)
            $err1               = if ($null -ne $lastRes.Value) { [int]$lastRes.Value.ErrorCount } else { -1 }

            # 3d-ii: Another SRP rule still remains -> Safer root MUST be preserved
            $remReg.Clear(); $existing.Clear(); $props = @{}; $lastRes.Value = $null
            $vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Clear()
            [void]$vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Add($guidCustCon)
            [void]$vSubMap["SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers\0\Paths"].Add($guidWidgets)
            [void]$existing.Add($srpBase); [void]$existing.Add($cIfeoKey); [void]$existing.Add($cFilterSub)
            $props["$srpBase\$guidCustCon"] = [PSCustomObject]@{ ItemData = $customConPath }
            $props["$srpBase\$guidWidgets"] = [PSCustomObject]@{ ItemData = $widgetsPath }
            $props[$cIfeoKey]               = [PSCustomObject]@{ WinUltixManaged = 1; Debugger = $null }

            Invoke-ApplySRP_VirtualHklm -SelectedItems @($itemCustomConcrete) -Operation "Revert"
            $vNonEmptySaferKept = (@($remReg | Where-Object -FilterScript { $_.Path -eq $srpRoot -and $_.Name -eq "" }).Count -eq 0)
            $err2               = if ($null -ne $lastRes.Value) { [int]$lastRes.Value.ErrorCount } else { -1 }

            return [PSCustomObject]@{
                EmptyCleanupOk = ($err1 -eq 0) -and ($err2 -eq 0) -and $vEmptySaferRemoved -and $vEmptyIfeoRemoved -and $vNonEmptySaferKept
                EmptyDetail    = "SaferPurged=$vEmptySaferRemoved, IfeoPurged=$vEmptyIfeoRemoved, NonEmptyKept=$vNonEmptySaferKept"
            }
        }

    $srpObj   = if ($isoSrp.Output.Count -gt 0) { $isoSrp.Output[-1] } else { $null }
    $srpClObj = if ($isoSrpCleanup.Output.Count -gt 0) { $isoSrpCleanup.Output[-1] } else { $null }
    Assert-UltixTest -Name "[SRP 3a] Get-DeterministicSrpGuid produces deterministic case-insensitive uppercase {GUID}s" `
        -Condition ((-not $isoSrp.HadErrors) -and ($null -ne $srpObj) -and $srpObj.GuidOk) `
        -Detail $(if ($isoSrp.HadErrors) { $isoSrp.Errors -join "; " } elseif ($null -ne $srpObj) { $srpObj.GuidDetail } else { "No result" })
    Assert-UltixTest -Name "[SRP 3b] Get-RegState_SRP: 5 built-ins (EdgeUpdate OptIn), custom roster merge & scoped FilterFullPath vs global Debugger detection" `
        -Condition ((-not $isoSrp.HadErrors) -and ($null -ne $srpObj) -and $srpObj.GetSrpOk) `
        -Detail $(if ($null -ne $srpObj) { $srpObj.GetSrpDetail } else { "" })
    Assert-UltixTest -Name "[SRP 3c] Invoke-ApplySRP Apply: wildcard global Debugger vs custom scoped FilterFullPath, Stop-UltixProcess -PassThru & gpupdate 0/non-zero/throw + `$UltixSync gate" `
        -Condition ((-not $isoSrp.HadErrors) -and ($null -ne $srpObj) -and $srpObj.ApplyOk -and $srpObj.GpFailOk) `
        -Detail $(if ($null -ne $srpObj) { "$($srpObj.ApplyDetail) | $($srpObj.GpFailDetail)" } else { "" })
    Assert-UltixTest -Name "[SRP 3d] Invoke-ApplySRP Revert: purges empty Safer root/IFEO (preserves non-empty) & -ClearCustomRosterOnSuccess purges roster only at ErrorCount=0" `
        -Condition ((-not $isoSrp.HadErrors) -and (-not $isoSrpCleanup.HadErrors) -and ($null -ne $srpObj) -and ($null -ne $srpClObj) -and $srpObj.RevCleanOk -and $srpObj.RevKeepOk -and $srpClObj.EmptyCleanupOk) `
        -Detail $(if ($isoSrpCleanup.HadErrors) { $isoSrpCleanup.Errors -join "; " } elseif ($null -ne $srpObj -and $null -ne $srpClObj) { "RosterClean=$($srpObj.RevCleanOk), RosterRetainedOnErr=$($srpObj.RevKeepOk), $($srpClObj.EmptyDetail)" } else { "No result" })

    # ------------------------------------------
    # 4. 4-LAYER USB GUARD: GET-USBSECURITYSTATE & INVOKE-APPLYUSBSECURITY
    # ------------------------------------------
    $isoUsb = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-UsbSecurityState", "Invoke-ApplyUsbSecurity", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $remBase    = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices"
            $remGuidKey = "$remBase\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"
            $wpd1       = "$remBase\{6ac27878-a6fa-4155-ba85-f98f491d4f33}"
            $wpd2       = "$remBase\{f33fdc04-d1ac-4e8e-9a30-19bbd4b108ae}"
            $storPolKey = "HKLM:\SYSTEM\CurrentControlSet\Control\StorageDevicePolicies"
            $usbstorKey = "HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR"
            $uaspKey    = "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor"
            $fveKey     = "HKLM:\SOFTWARE\Policies\Microsoft\FVE"
            $pwrKey     = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"

            $vReg = @{}
            $rec  = @{
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
                Ops        = [System.Collections.Generic.List[string]]::new()
                Reboots    = [System.Collections.Generic.List[string]]::new()
                LastResult = $null
                ThrowPath  = ""
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$rec.Reboots.Add($Reason)
                [void]$rec.Ops.Add("REBOOT:$Reason")
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $vReg.ContainsKey($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if (-not $vReg.ContainsKey($p)) { return $null }
                return [PSCustomObject]$vReg[$p]
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                $null = $Type, $Module
                if (-not [string]::IsNullOrEmpty($rec.ThrowPath) -and $Path -eq $rec.ThrowPath) {
                    throw [System.UnauthorizedAccessException]::new("Simulated USB reg write fail on $Path")
                }
                if (-not $vReg.ContainsKey($Path)) { $vReg[$Path] = @{} }
                $vReg[$Path][$Name] = $Value
                [void]$rec.Ops.Add("REGSET:${Path}::${Name}=${Value}")
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                $null = $IgnoreMissing, $Module
                if ($vReg.ContainsKey($Path)) {
                    if ([string]::IsNullOrEmpty($Name)) {
                        $vReg.Remove($Path)
                    } else {
                        $vReg[$Path].Remove($Name)
                    }
                }
                [void]$rec.Ops.Add("REGDEL:${Path}::${Name}")
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [string]$Module = "CORE")
                $null = $Module
                $svcKey = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
                if (-not $vReg.ContainsKey($svcKey)) { $vReg[$svcKey] = @{} }
                $vReg[$svcKey]["Start"] = $StartValue
                [void]$rec.Ops.Add("SVC:${ServiceName}=${StartValue}")
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $outerSync = Get-Variable -Name "UltixSync" -Scope Global -ValueOnly -ErrorAction SilentlyContinue
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $outerSync -and $null -ne $outerSync.Logs) {
                    $ln = $null
                    while ($outerSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                }
                $rec.LastResult = Get-UltixTaskResult -Output $out -MarkerProperty "UltixUsbResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # 4a. Get-UsbSecurityState: 4 layers, OptIn flags, UASPStor present vs absent
            $vReg.Clear()
            $vReg[$usbstorKey] = @{ Start = 3 }
            $vReg[$uaspKey]    = @{ Start = 3 }
            $scanDefault       = @(Get-UsbSecurityState)
            $byLayerDef        = @{}
            foreach ($u in $scanDefault) { $byLayerDef[$u.ActionData.Layer] = $u }

            $optFlagsOk = ($scanDefault.Count -eq 4) -and
                          ($byLayerDef["WriteProtect"].OptIn -eq $true) -and
                          ($byLayerDef["DenyExecute"].OptIn -eq $true) -and
                          ($byLayerDef["TotalBlock"].OptIn -eq $true) -and
                          ($null -eq $byLayerDef["LockScreenGuard"].PSObject.Properties["OptIn"]) -and
                          (@($scanDefault | Where-Object -FilterScript { $_.IsDetected }).Count -eq 4)

            # Locked state with UASPStor present (Start=3 -> still detected; Start=4 -> locked)
            $vReg[$storPolKey] = @{ WriteProtect = 1 }
            $vReg[$remGuidKey] = @{ Deny_Write = 1; Deny_Execute = 1; Deny_Read = 1 }
            $vReg[$usbstorKey] = @{ Start = 4 }
            $vReg[$uaspKey]    = @{ Start = 3 }
            $vReg[$fveKey]     = @{ DisableExternalDMAUnderLock = 1 }
            $vReg[$pwrKey]     = @{ DisableUsbEnumerationOnLock = 1 }
            $scanUasp3         = @(Get-UsbSecurityState)
            $uasp3Det          = (@($scanUasp3 | Where-Object -FilterScript { $_.ActionData.Layer -eq "TotalBlock" })[0]).IsDetected

            $vReg[$uaspKey]["Start"] = 4
            $scanUasp4      = @(Get-UsbSecurityState)
            $uasp4AllLocked = (@($scanUasp4 | Where-Object -FilterScript { $_.IsDetected }).Count -eq 0)

            # Locked state with UASPStor key ABSENT -> treated as 4 (locked)
            $vReg.Remove($uaspKey)
            $scanUaspAbsent   = @(Get-UsbSecurityState)
            $uaspAbsentLocked = (@($scanUaspAbsent | Where-Object -FilterScript { $_.IsDetected }).Count -eq 0)

            $usbScanOk = $optFlagsOk -and ($uasp3Det -eq $true) -and $uasp4AllLocked -and $uaspAbsentLocked

            $itemWP   = $byLayerDef["WriteProtect"]
            $itemExec = $byLayerDef["DenyExecute"]
            $itemTB   = $byLayerDef["TotalBlock"]
            $itemLock = $byLayerDef["LockScreenGuard"]

            # 4b. Apply all 4 layers -> USB Guard reboot triggered only for TotalBlock & LockScreenGuard
            $vReg.Clear(); $rec.GuiLogs.Clear(); $rec.Ops.Clear(); $rec.Reboots.Clear()
            $vReg[$usbstorKey] = @{ Start = 3 }
            $vReg[$uaspKey]    = @{ Start = 3 }
            Set-Variable -Name "UltixSync" -Scope Global -Value $null

            Invoke-ApplyUsbSecurity -SelectedItems @($itemWP, $itemExec) -Operation "Apply"
            $noRebootOnL12 = ($rec.Reboots.Count -eq 0)

            Invoke-ApplyUsbSecurity -SelectedItems @($itemTB, $itemLock) -Operation "Apply"
            $rebootOnL34  = ($rec.Reboots.Count -eq 2) -and (@($rec.Reboots | Where-Object -FilterScript { $_ -eq "USB Guard" }).Count -eq 2)
            $applyStateOk = ($vReg[$storPolKey]["WriteProtect"] -eq 1) -and ($vReg[$remGuidKey]["Deny_Write"] -eq 1) -and
                            ($vReg[$remGuidKey]["Deny_Execute"] -eq 1) -and ($vReg[$remGuidKey]["Deny_Read"] -eq 1) -and
                            ($vReg[$usbstorKey]["Start"] -eq 4) -and ($vReg[$uaspKey]["Start"] -eq 4) -and
                            ($vReg[$wpd1]["Deny_Read"] -eq 1) -and ($vReg[$wpd2]["Deny_Write"] -eq 1) -and
                            ($vReg[$fveKey]["DisableExternalDMAUnderLock"] -eq 1) -and ($vReg[$pwrKey]["DisableUsbEnumerationOnLock"] -eq 1)

            # 4c. Revert ordering (WriteProtect sorted BEFORE TotalBlock) + cross-layer symmetry
            $rec.GuiLogs.Clear(); $rec.Ops.Clear(); $rec.Reboots.Clear()
            # Intentionally pass TotalBlock first, WriteProtect second
            Invoke-ApplyUsbSecurity -SelectedItems @($itemTB, $itemWP) -Operation "Revert"
            $idxWpZero   = $rec.Ops.IndexOf("REGSET:${storPolKey}::WriteProtect=0")
            $idxUsb3     = $rec.Ops.IndexOf("SVC:USBSTOR=3")
            $bothOrderOk = ($idxWpZero -ge 0) -and ($idxUsb3 -gt $idxWpZero) -and
                           (-not $vReg[$remGuidKey].ContainsKey("Deny_Write")) -and
                           (-not $vReg[$remGuidKey].ContainsKey("Deny_Read")) -and
                           (-not $vReg[$wpd1].ContainsKey("Deny_Write")) -and
                           ($vReg[$usbstorKey]["Start"] -eq 3) -and ($vReg[$uaspKey]["Start"] -eq 3)

            # Cross-symmetry A: Revert WriteProtect alone while TotalBlock (Deny_Read=1) is active -> Deny_Write MUST stay
            $vReg[$storPolKey]["WriteProtect"] = 1
            $vReg[$remGuidKey]["Deny_Read"]    = 1
            $vReg[$remGuidKey]["Deny_Write"]   = 1
            $vReg[$wpd1]["Deny_Write"]         = 1
            $rec.Ops.Clear()
            Invoke-ApplyUsbSecurity -SelectedItems @($itemWP) -Operation "Revert"
            $symKeepWp = ($vReg[$storPolKey]["WriteProtect"] -eq 0) -and ($vReg[$remGuidKey]["Deny_Write"] -eq 1) -and ($vReg[$wpd1]["Deny_Write"] -eq 1)

            # Cross-symmetry B: Revert TotalBlock alone while WriteProtect=1 is active -> Deny_Write MUST stay
            $vReg[$storPolKey]["WriteProtect"] = 1
            $vReg[$remGuidKey]["Deny_Read"]    = 1
            $vReg[$remGuidKey]["Deny_Write"]   = 1
            $vReg[$wpd1]["Deny_Read"]          = 1
            $vReg[$wpd1]["Deny_Write"]         = 1
            $rec.Ops.Clear()
            Invoke-ApplyUsbSecurity -SelectedItems @($itemTB) -Operation "Revert"
            $symKeepTb = (-not $vReg[$remGuidKey].ContainsKey("Deny_Read")) -and (-not $vReg[$wpd1].ContainsKey("Deny_Read")) -and
                         ($vReg[$remGuidKey]["Deny_Write"] -eq 1) -and ($vReg[$wpd1]["Deny_Write"] -eq 1)

            # 4d. Per-layer try/catch isolation (error + unknown layer do not abort remaining layers) & $UltixSync trailing newline gate
            $vReg.Clear(); $rec.GuiLogs.Clear(); $rec.Ops.Clear(); $rec.Reboots.Clear()
            $rec.ThrowPath = $storPolKey
            $badLayerItem  = [PSCustomObject]@{ UIDisplayName = "Bogus Layer"; ActionData = @{ Layer = "NonExistentLayer" } }
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            Invoke-ApplyUsbSecurity -SelectedItems @($itemWP, $badLayerItem, $itemExec) -Operation "Apply"

            $isoRes     = $rec.LastResult
            $isoErrLogs = @($rec.GuiLogs | Where-Object -FilterScript { $_ -match '\[ERROR\] Failed on USB Security Layer' }).Count
            $isoTopNl   = ($rec.GuiLogs.Count -gt 0) -and $rec.GuiLogs[$rec.GuiLogs.Count - 1].EndsWith("`n")
            $isoExecRan = $vReg.ContainsKey($remGuidKey) -and ($vReg[$remGuidKey]["Deny_Execute"] -eq 1)

            $rec.ThrowPath = ""
            $rec.GuiLogs.Clear()
            $nestedSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            Invoke-ApplyUsbSecurity -SelectedItems @($itemExec) -Operation "Apply"
            $isoNestedNoNl = ($rec.GuiLogs.Count -gt 0) -and (-not $rec.GuiLogs[$rec.GuiLogs.Count - 1].EndsWith("`n"))

            $isolationOk = ($null -ne $isoRes) -and ($isoRes.ErrorCount -eq 2) -and ($isoRes.SucceededCount -eq 1) -and ($isoRes.TotalCount -eq 3) -and
                           ($isoErrLogs -eq 2) -and $isoExecRan -and $isoTopNl -and $isoNestedNoNl

            return [PSCustomObject]@{
                ScanOk      = $usbScanOk;   ScanDetail = "Opt4=$optFlagsOk, Uasp3Det=$uasp3Det, Uasp4Lock=$uasp4AllLocked, UaspAbsentLock=$uaspAbsentLocked"
                ApplyOk     = ($noRebootOnL12 -and $rebootOnL34 -and $applyStateOk)
                SymmetryOk  = ($bothOrderOk -and $symKeepWp -and $symKeepTb)
                SymDetail   = "Order=$bothOrderOk (wpIdx=$idxWpZero < usbIdx=$idxUsb3), KeepOnWpRev=$symKeepWp, KeepOnTbRev=$symKeepTb"
                IsolationOk = $isolationOk; IsoDetail  = "Err=$($isoRes.ErrorCount)/2, Ok=$($isoRes.SucceededCount)/1, ExecRan=$isoExecRan, TopNl=$isoTopNl, NestedNoNl=$isoNestedNoNl"
            }
        }

    $usbObj = if ($isoUsb.Output.Count -gt 0) { $isoUsb.Output[-1] } else { $null }
    Assert-UltixTest -Name "[USB 4a] Get-UsbSecurityState: 4 layers, OptIn flags & UASPStor present/absent handling" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.ScanOk) `
        -Detail $(if ($isoUsb.HadErrors) { $isoUsb.Errors -join "; " } elseif ($null -ne $usbObj) { $usbObj.ScanDetail } else { "No result" })
    Assert-UltixTest -Name "[USB 4b] Invoke-ApplyUsbSecurity Apply: enforces 4 layers & sets RebootRequired('USB Guard') only on TotalBlock/LockScreenGuard" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.ApplyOk)
    Assert-UltixTest -Name "[USB 4c] Invoke-ApplyUsbSecurity Revert: sorts WriteProtect before TotalBlock & enforces Deny_Write <-> Deny_Read/WriteProtect symmetry" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.SymmetryOk) `
        -Detail $(if ($null -ne $usbObj) { $usbObj.SymDetail } else { "" })
    Assert-UltixTest -Name "[USB 4d] Invoke-ApplyUsbSecurity isolates per-layer errors/unknown layer & gates `$UltixSync trailing newline" `
        -Condition ((-not $isoUsb.HadErrors) -and ($null -ne $usbObj) -and $usbObj.IsolationOk) `
        -Detail $(if ($null -ne $usbObj) { $usbObj.IsoDetail } else { "" })

    # ------------------------------------------
    # 5. ISOLATED DRY-RUNS: SET-CUSTOMDNS (DNS + NATIVE DOH)
    # ------------------------------------------
    $isoDns = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-CustomDNS", "Get-UltixDnsCatalog", "Get-UltixTaskResult") `
        -ScriptBlock {
            Set-StrictMode -Off

            $rec = @{
                GuiLogs      = [System.Collections.Generic.List[string]]::new()
                SetReg       = [System.Collections.Generic.List[PSCustomObject]]::new()
                RemReg       = [System.Collections.Generic.List[PSCustomObject]]::new()
                DnsServerOps = [System.Collections.Generic.List[PSCustomObject]]::new()
                DohGetCount  = 0
                DohSetAddrs  = [System.Collections.Generic.List[string]]::new()
                DohAddAddrs  = [System.Collections.Generic.List[string]]::new()
                CacheClears  = 0
                LabelUpdates = 0
                LastResult   = $null
                Adapters     = @()
                ExistingDoh  = @()
                Tcp6RegMap   = @{}
                FailV4Idx    = -1
                FailV6Idx    = -1
                FailDohIp    = ""
                FailCache    = $false
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Update-DNSLabel" -Value { $rec.LabelUpdates++ } -Force
            Set-Item -Path "Function:\global:Get-UltixActiveNetworkAdapters" -Value { return @($rec.Adapters) } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return $rec.Tcp6RegMap.ContainsKey($p)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                $null = $Name
                if ($rec.Tcp6RegMap.ContainsKey($p)) { return [PSCustomObject]@{ NameServer = $rec.Tcp6RegMap[$p] } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE")
                [void]$rec.SetReg.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [AllowEmptyString()][string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE")
                [void]$rec.RemReg.Add([PSCustomObject]@{ Path = $Path; Name = $Name; IgnoreMissing = $IgnoreMissing.IsPresent; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "CORE")
                $null = $Command, $SuccessOutput, $Module
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Set-DnsClientServerAddress" -Value {
                [CmdletBinding()]
                param([int]$InterfaceIndex, [string[]]$ServerAddresses = @(), [switch]$ResetServerAddresses)
                if ($ResetServerAddresses.IsPresent) {
                    [void]$rec.DnsServerOps.Add([PSCustomObject]@{ Idx = $InterfaceIndex; Kind = "Reset"; Addrs = @() })
                    return
                }
                $isV6Call = (@($ServerAddresses | Where-Object -FilterScript { $_ -match ':' }).Count -gt 0)
                if ((-not $isV6Call) -and ($InterfaceIndex -eq $rec.FailV4Idx)) {
                    throw [System.InvalidOperationException]::new("Simulated IPv4 DNS failure on ifIndex $InterfaceIndex")
                }
                if ($isV6Call -and ($InterfaceIndex -eq $rec.FailV6Idx)) {
                    throw [System.InvalidOperationException]::new("Simulated IPv6 DNS failure on ifIndex $InterfaceIndex")
                }
                [void]$rec.DnsServerOps.Add([PSCustomObject]@{ Idx = $InterfaceIndex; Kind = $(if ($isV6Call) { "IPv6" } else { "IPv4" }); Addrs = @($ServerAddresses) })
            } -Force
            Set-Item -Path "Function:\global:Get-DnsClientDohServerAddress" -Value {
                [CmdletBinding()]
                param()
                $rec.DohGetCount++
                return @($rec.ExistingDoh)
            } -Force
            Set-Item -Path "Function:\global:Set-DnsClientDohServerAddress" -Value {
                [CmdletBinding()]
                param([string]$ServerAddress, [string]$DohTemplate, [bool]$AllowFallbackToUdp, [bool]$AutoUpgrade)
                $null = $DohTemplate, $AllowFallbackToUdp, $AutoUpgrade
                if ($ServerAddress -eq $rec.FailDohIp) { throw [System.InvalidOperationException]::new("Simulated DoH Set fail") }
                [void]$rec.DohSetAddrs.Add($ServerAddress)
            } -Force
            Set-Item -Path "Function:\global:Add-DnsClientDohServerAddress" -Value {
                [CmdletBinding()]
                param([string]$ServerAddress, [string]$DohTemplate, [bool]$AllowFallbackToUdp, [bool]$AutoUpgrade)
                $null = $DohTemplate, $AllowFallbackToUdp, $AutoUpgrade
                if ($ServerAddress -eq $rec.FailDohIp) { throw [System.InvalidOperationException]::new("Simulated DoH Add fail") }
                [void]$rec.DohAddAddrs.Add($ServerAddress)
            } -Force
            Set-Item -Path "Function:\global:Clear-DnsClientCache" -Value {
                [CmdletBinding()]
                param()
                if ($rec.FailCache) { throw [System.InvalidOperationException]::new("Simulated Dnscache flush failure") }
                $rec.CacheClears++
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $outerSync = Get-Variable -Name "UltixSync" -Scope Global -ValueOnly -ErrorAction SilentlyContinue
                $out = @(& $ScriptBlock @Arguments)
                if ($null -ne $outerSync -and $null -ne $outerSync.Logs) {
                    $ln = $null
                    while ($outerSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                }
                $rec.LastResult = Get-UltixTaskResult -Output $out -MarkerProperty "UltixDnsResult"
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $resetDns = {
                $rec.GuiLogs.Clear(); $rec.SetReg.Clear(); $rec.RemReg.Clear()
                $rec.DnsServerOps.Clear(); $rec.DohSetAddrs.Clear(); $rec.DohAddAddrs.Clear()
                $rec.DohGetCount = 0; $rec.CacheClears = 0; $rec.LabelUpdates = 0; $rec.LastResult = $null
                $rec.Tcp6RegMap = @{}; $rec.FailV4Idx = -1; $rec.FailV6Idx = -1; $rec.FailDohIp = ""; $rec.FailCache = $false
            }

            $nic1 = [PSCustomObject]@{ InterfaceIndex = 11; InterfaceGuid = "{11111111-1111-1111-1111-111111111111}"; InterfaceName = "MockNIC-1"; StaticNameServerV6 = "" }
            $nic2 = [PSCustomObject]@{ InterfaceIndex = 12; InterfaceGuid = "{22222222-2222-2222-2222-222222222222}"; InterfaceName = "MockNIC-2"; StaticNameServerV6 = "" }

            # 5a. Aborted guards: unknown provider + zero active adapters
            & $resetDns
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.Adapters = @($nic1)
            Set-CustomDNS -Provider "UnknownProvider_XYZ" -EnableDoH $true -EnableIPv6 $false
            $abUnk = ($null -ne $rec.LastResult) -and $rec.LastResult.Aborted -and ($rec.LastResult.ErrorCount -eq 1) -and
                     ($rec.LastResult.AbortReason -match 'Unknown DNS provider') -and ($rec.DnsServerOps.Count -eq 0) -and ($rec.CacheClears -eq 0)

            & $resetDns
            $rec.Adapters = @()
            Set-CustomDNS -Provider "Cloudflare (1.1.1.1)" -EnableDoH $true -EnableIPv6 $false
            $abNoNic = ($null -ne $rec.LastResult) -and $rec.LastResult.Aborted -and ($rec.LastResult.ErrorCount -eq 1) -and
                       ($rec.LastResult.AbortReason -match 'No active network adapters') -and ($rec.DnsServerOps.Count -eq 0) -and ($rec.CacheClears -eq 0)

            # 5b. Default (DHCP): clears Doh/Doh6 + -ResetServerAddresses + Clear-DnsClientCache
            & $resetDns
            $rec.Adapters = @($nic1)
            Set-CustomDNS -Provider "Default (DHCP)" -EnableDoH $false -EnableIPv6 $false
            $dohClr4 = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -like "*$($nic1.InterfaceGuid)\DohInterfaceSettings\Doh" }).Count -eq 1)
            $dohClr6 = (@($rec.RemReg | Where-Object -FilterScript { $_.Path -like "*$($nic1.InterfaceGuid)\DohInterfaceSettings\Doh6" }).Count -eq 1)
            $dhcpRst = ($rec.DnsServerOps.Count -eq 1) -and ($rec.DnsServerOps[0].Kind -eq "Reset") -and ($rec.DnsServerOps[0].Idx -eq 11)
            $dhcpOk  = ($null -ne $rec.LastResult) -and (-not $rec.LastResult.Aborted) -and ($rec.LastResult.ErrorCount -eq 0) -and
                       ($rec.LastResult.ConfiguredAdapters -eq 1) -and $rec.LastResult.CacheFlushed -and ($rec.CacheClears -eq 1) -and
                       $dohClr4 -and $dohClr6 -and $dhcpRst

            # 5c. Static dual-stack + Native DoH (Quad9): single Get-DnsClientDohServerAddress, RFC 5952 Set vs Add, DohWellKnownServers & QWord DohFlags=1
            & $resetDns
            $rec.Adapters    = @($nic1, $nic2)
            $rec.ExistingDoh = @(
                [PSCustomObject]@{ ServerAddress = "9.9.9.9" }
                [PSCustomObject]@{ ServerAddress = "2620:00fe:0000:0000:0000:0000:0000:00fe" }
            )
            Set-CustomDNS -Provider "Quad9 (9.9.9.9)" -EnableDoH $true -EnableIPv6 $true

            # NIC1: 9.9.9.9 & 2620:fe::fe -> Set (2); 149.112.112.112 & 2620:fe::9 -> Add (2) and cached into $existingDohSet.
            # NIC2: all 4 are now in $existingDohSet -> Set (4), Add (0). Total: Get=1, Add=2, Set=6.
            $wkWrites   = @($rec.SetReg | Where-Object -FilterScript { $_.Path -like '*\DohWellKnownServers\*' -and $_.Name -eq "Template" -and $_.Value -eq "https://dns.quad9.net/dns-query" }).Count
            $flagWrites = @($rec.SetReg | Where-Object -FilterScript { $_.Name -eq "DohFlags" -and $_.Type -eq "QWord" -and $_.Value -eq ([uint64]1) }).Count
            $v4FlagCnt  = @($rec.SetReg | Where-Object -FilterScript { $_.Path -like '*\DohInterfaceSettings\Doh\*' -and $_.Name -eq "DohFlags" }).Count
            $v6FlagCnt  = @($rec.SetReg | Where-Object -FilterScript { $_.Path -like '*\DohInterfaceSettings\Doh6\*' -and $_.Name -eq "DohFlags" }).Count
            $dohDualOk  = ($null -ne $rec.LastResult) -and ($rec.LastResult.ErrorCount -eq 0) -and ($rec.LastResult.ConfiguredAdapters -eq 2) -and
                          ($rec.DohGetCount -eq 1) -and
                          ($rec.DohAddAddrs.Count -eq 2) -and ($rec.DohAddAddrs -contains "149.112.112.112") -and ($rec.DohAddAddrs -contains "2620:fe::9") -and
                          ($rec.DohSetAddrs.Count -eq 6) -and ($rec.DohSetAddrs -contains "2620:fe::fe") -and
                          ($wkWrites -eq 8) -and ($flagWrites -eq 8) -and ($v4FlagCnt -eq 4) -and ($v6FlagCnt -eq 4)

            # 5d. IPv4-only / EnableIPv6=$false with active StaticNameServerV6 -> immediate NSI Reset + Tcpip6 NameServer="" fallback
            & $resetDns
            $nicWithV6 = [PSCustomObject]@{ InterfaceIndex = 15; InterfaceGuid = "{55555555-5555-5555-5555-555555555555}"; InterfaceName = "MockNIC-V6"; StaticNameServerV6 = "2001:4860:4860::8888" }
            $tcp6Key   = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$($nicWithV6.InterfaceGuid)"
            $rec.Adapters             = @($nicWithV6)
            $rec.Tcp6RegMap[$tcp6Key] = "2001:4860:4860::8888"
            Set-CustomDNS -Provider "Cloudflare (1.1.1.1)" -EnableDoH $false -EnableIPv6 $false

            $v4OnlyOrder = ($rec.DnsServerOps.Count -eq 2) -and ($rec.DnsServerOps[0].Kind -eq "Reset") -and ($rec.DnsServerOps[1].Kind -eq "IPv4")
            $v6Fallback1 = (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $tcp6Key -and $_.Name -eq "NameServer" -and $_.Value -eq "" -and $_.Type -eq "String" }).Count -eq 1)

            # Also verify IPv4-only provider (OpenDNS Family) with EnableIPv6=$true clears static IPv6 override
            & $resetDns
            $rec.Adapters             = @($nicWithV6)
            $rec.Tcp6RegMap[$tcp6Key] = "2001:4860:4860::8888"
            Set-CustomDNS -Provider "OpenDNS Family (208.67.222.123)" -EnableDoH $false -EnableIPv6 $true
            $v4OnlyProv = ($rec.DnsServerOps.Count -eq 2) -and ($rec.DnsServerOps[0].Kind -eq "Reset") -and ($rec.DnsServerOps[1].Kind -eq "IPv4") -and
                          (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match 'is IPv4-only' }).Count -eq 1) -and
                          (@($rec.SetReg | Where-Object -FilterScript { $_.Path -eq $tcp6Key -and $_.Name -eq "NameServer" -and $_.Value -eq "" }).Count -eq 1)
            $v6ClearOk  = $v4OnlyOrder -and $v6Fallback1 -and $v4OnlyProv

            # 5e. Per-layer error counters (IPv4Errors, IPv6Errors, DoHErrors, CacheErrors) & -OnComplete Update-DNSLabel / trailing newline gate
            & $resetDns
            Set-Variable -Name "UltixSync" -Scope Global -Value $null
            $rec.Adapters    = @($nic1, $nic2)
            $rec.ExistingDoh = @()
            $rec.FailV4Idx   = 11
            $rec.FailV6Idx   = 11
            $rec.FailDohIp   = "149.112.112.112"
            $rec.FailCache   = $true
            Set-CustomDNS -Provider "Quad9 (9.9.9.9)" -EnableDoH $true -EnableIPv6 $true

            $errRes      = $rec.LastResult
            $topLabelCnt = $rec.LabelUpdates
            $topEndLine  = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $breakdownOk = ($topEndLine -match '\[IPv4: 1, IPv6: 1, DoH: 2, Cache: 1\]') -and $topEndLine.EndsWith("`n")
            $countersOk  = ($null -ne $errRes) -and ($errRes.ErrorCount -eq 5) -and ($errRes.IPv4Errors -eq 1) -and
                           ($errRes.IPv6Errors -eq 1) -and ($errRes.DoHErrors -eq 2) -and ($errRes.CacheErrors -eq 1) -and
                           (-not $errRes.CacheFlushed) -and ($errRes.ConfiguredAdapters -eq 0)

            # Nested $UltixSync must skip Update-DNSLabel and omit trailing newline
            & $resetDns
            $nestedSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
            Set-Variable -Name "UltixSync" -Scope Global -Value $nestedSync
            $rec.Adapters = @($nic1)
            Set-CustomDNS -Provider "Default (DHCP)" -EnableDoH $false -EnableIPv6 $false
            $nestedLabelCnt = $rec.LabelUpdates
            $nestedEndLine  = if ($rec.GuiLogs.Count -gt 0) { $rec.GuiLogs[$rec.GuiLogs.Count - 1] } else { "" }
            $syncGateOk     = ($topLabelCnt -eq 1) -and ($nestedLabelCnt -eq 0) -and (-not $nestedEndLine.EndsWith("`n"))

            return [PSCustomObject]@{
                AbortOk   = ($abUnk -and $abNoNic); AbortDetail = "Unknown=$abUnk, NoAdapters=$abNoNic"
                DhcpOk    = $dhcpOk
                DualDohOk = $dohDualOk;             DualDetail  = "Get=$($rec.DohGetCount), Add=$($rec.DohAddAddrs.Count)/2, Set=$($rec.DohSetAddrs.Count)/6, WK=$wkWrites, Flags=$flagWrites"
                V6ClearOk = $v6ClearOk;             V6Detail    = "Order=$v4OnlyOrder, Fallback=$v6Fallback1, V4OnlyProv=$v4OnlyProv"
                ErrGateOk = ($countersOk -and $breakdownOk -and $syncGateOk)
                ErrDetail = "Err=$($errRes.ErrorCount) [4=$($errRes.IPv4Errors),6=$($errRes.IPv6Errors),D=$($errRes.DoHErrors),C=$($errRes.CacheErrors)], TopLbl=$topLabelCnt, NestedLbl=$nestedLabelCnt"
            }
        }

    $dnsObj = if ($isoDns.Output.Count -gt 0) { $isoDns.Output[-1] } else { $null }
    Assert-UltixTest -Name "[DNS 5a] Set-CustomDNS aborts cleanly on unknown provider & zero active adapters (zero mutations)" `
        -Condition ((-not $isoDns.HadErrors) -and ($null -ne $dnsObj) -and $dnsObj.AbortOk) `
        -Detail $(if ($isoDns.HadErrors) { $isoDns.Errors -join "; " } elseif ($null -ne $dnsObj) { $dnsObj.AbortDetail } else { "No result" })
    Assert-UltixTest -Name "[DNS 5b] Set-CustomDNS Default (DHCP): clears Doh/Doh6, resets server addresses & flushes DNS cache" `
        -Condition ((-not $isoDns.HadErrors) -and ($null -ne $dnsObj) -and $dnsObj.DhcpOk)
    Assert-UltixTest -Name "[DNS 5c] Set-CustomDNS dual-stack + DoH: single Get-DnsClientDohServerAddress, RFC 5952 Set vs Add, DohWellKnownServers & QWord DohFlags=1" `
        -Condition ((-not $isoDns.HadErrors) -and ($null -ne $dnsObj) -and $dnsObj.DualDohOk) `
        -Detail $(if ($null -ne $dnsObj) { $dnsObj.DualDetail } else { "" })
    Assert-UltixTest -Name "[DNS 5d] Set-CustomDNS IPv4-only / EnableIPv6=`$false: immediate NSI reset & Tcpip6 NameServer='' fallback" `
        -Condition ((-not $isoDns.HadErrors) -and ($null -ne $dnsObj) -and $dnsObj.V6ClearOk) `
        -Detail $(if ($null -ne $dnsObj) { $dnsObj.V6Detail } else { "" })
    Assert-UltixTest -Name "[DNS 5e] Set-CustomDNS per-layer error counters & -OnComplete Update-DNSLabel / trailing newline gate on `$UltixSync" `
        -Condition ((-not $isoDns.HadErrors) -and ($null -ne $dnsObj) -and $dnsObj.ErrGateOk) `
        -Detail $(if ($null -ne $dnsObj) { $dnsObj.ErrDetail } else { "" })

    # ------------------------------------------
    # 6. RUNTIME: ALL 8 START-CLASSIC* LAUNCHERS
    # ------------------------------------------
    $isoClassic = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions $classicLaunchers `
        -Variables @{ LauncherList = $classicLaunchers } `
        -ScriptBlock {
            Set-StrictMode -Off

            $logs       = [System.Collections.Generic.List[string]]::new()
            $stepMods   = [System.Collections.Generic.List[string]]::new()
            $shouldFail = $true

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$logs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "CORE")
                $null = $Command, $Action, $SuccessOutput
                [void]$stepMods.Add($Module)
                if ($shouldFail) {
                    throw [System.ComponentModel.Win32Exception]::new("Simulated launch failure")
                }
                return "Mocked launch OK"
            } -Force

            $errFails = [System.Collections.Generic.List[string]]::new()
            foreach ($fn in $LauncherList) {
                $logs.Clear()
                $stepMods.Clear()
                $threw = $false
                try {
                    & $fn
                } catch {
                    $threw = $true
                }
                $logged = ($logs.Count -eq 1) -and ($logs[0] -match '\[ERROR\].*Simulated launch failure')
                $modOk  = ($stepMods.Count -eq 1) -and ($stepMods[0] -eq "Z5_Utilities")
                if ($threw -or (-not $logged) -or (-not $modOk)) {
                    [void]$errFails.Add("${fn}(Threw=$threw,Logged=$logged,ModOk=$modOk)")
                }
            }

            $shouldFail = $false
            $okFails    = [System.Collections.Generic.List[string]]::new()
            foreach ($fn in $LauncherList) {
                $logs.Clear()
                $stepMods.Clear()
                $threw = $false
                try {
                    & $fn
                } catch {
                    $threw = $true
                }
                if ($threw -or ($logs.Count -ne 0) -or ($stepMods.Count -ne 1) -or ($stepMods[0] -ne "Z5_Utilities")) {
                    [void]$okFails.Add("${fn}(Threw=$threw,Logs=$($logs.Count),Mods=$($stepMods.Count))")
                }
            }

            return [PSCustomObject]@{
                ErrFails = @($errFails)
                OkFails  = @($okFails)
            }
        }

    $clObj = if ($isoClassic.Output.Count -gt 0) { $isoClassic.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Classic 6a] All 8 Start-Classic* launchers swallow Invoke-UltixStep failures, log [ERROR] & tag -Module Z5_Utilities" `
        -Condition ((-not $isoClassic.HadErrors) -and ($null -ne $clObj) -and ($clObj.ErrFails.Count -eq 0) -and ($clObj.OkFails.Count -eq 0)) `
        -Detail $(if ($isoClassic.HadErrors) { $isoClassic.Errors -join "; " } elseif ($null -ne $clObj -and ($clObj.ErrFails.Count -gt 0 -or $clObj.OkFails.Count -gt 0)) { "Err=[$($clObj.ErrFails -join ', ')], Ok=[$($clObj.OkFails -join ', ')]" } else { "8/8 error + happy paths verified" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 08_Z5_Utilities" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
