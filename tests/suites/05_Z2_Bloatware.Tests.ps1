# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 05: Z2_BLOATWARE MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z2_Bloatware.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero OS/DISM/Appx/Registry Mutations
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

Initialize-UltixTestSuite -Name "05_Z2_Bloatware" -Tier "Mock" -FailFast:$FailFast

function Get-Z2AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z2CmdParamValueAst {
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

function Test-Z2CmdHasSwitch {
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

function Get-Z2MockSyncBag {
    return [hashtable]::Synchronized(@{
        Logs             = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        RebootReasons    = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        NestedErrors     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        Progress         = -1
        LockProgress     = $false
        TrackFailureLogs = $false
        TrackedFailures  = 0
    })
}

try {
    $root   = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $z2Path = Join-Path -Path (Join-Path -Path $root -ChildPath "src\Modules") -ChildPath "Z2_Bloatware.ps1"
    $z2Ast  = (Test-UltixAstString -Content ([System.IO.File]::ReadAllText($z2Path, [System.Text.UTF8Encoding]::new($false)))).Ast

    $lockAst     = Get-Z2AstFunction -RootAst $z2Ast -Name "Set-UltixAppxDeprovisionedLock"
    $oneDriveAst = Get-Z2AstFunction -RootAst $z2Ast -Name "Invoke-RemoveOneDrive"

    # ------------------------------------------
    # 1. STATIC DOMAIN CONTRACTS (Z2_BLOATWARE.PS1)
    # ------------------------------------------

    # 1a. Raw DISM/Appx removal cmdlets are strictly centralized in the 3 *Safe domain helpers
    $cmdletOwnerMap = [ordered]@{
        "Remove-AppxProvisionedPackage" = "Remove-UltixProvisionedAppxSafe"
        "Remove-AppxPackage"            = "Remove-UltixInstalledAppxSafe"
        "Remove-WindowsCapability"      = "Remove-UltixCapabilitySafe"
    }
    $centralErrs = [System.Collections.Generic.List[string]]::new()
    foreach ($kvp in $cmdletOwnerMap.GetEnumerator()) {
        $cmdName       = $kvp.Key
        $expectedOwner = $kvp.Value
        $callers       = [System.Collections.Generic.List[string]]::new()
        foreach ($cmdAst in @($z2Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))) {
            if ($cmdAst.GetCommandName() -ieq $cmdName) {
                $cur = $cmdAst.Parent
                while ($null -ne $cur -and $cur -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) {
                    $cur = $cur.Parent
                }
                $owner = if ($null -ne $cur) { $cur.Name } else { "<top-level>" }
                if (-not $callers.Contains($owner)) { [void]$callers.Add($owner) }
            }
        }
        if ($callers.Count -ne 1 -or $callers[0] -ine $expectedOwner) {
            [void]$centralErrs.Add("$cmdName -> [$($callers -join ', ')] (expected $expectedOwner)")
        }
    }
    Assert-UltixTest -Name "Raw Appx/FOD removal cmdlets are strictly centralized in the 3 *Safe helpers" `
        -Condition ($centralErrs.Count -eq 0) `
        -Detail $(if ($centralErrs.Count -eq 0) { "3/3 centralized" } else { $centralErrs -join " | " })

    # 1b. Core helper delegation & OneDrive reboot flagging contract
    $lockNewRegCalls = @(if ($null -ne $lockAst) {
        $lockAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "New-UltixRegKey"
        }, $true)
    })
    $lockContractOk = ($lockNewRegCalls.Count -eq 1) -and
                      (Test-Z2CmdHasSwitch -CmdAst $lockNewRegCalls[0] -SwitchName "EscalateAcl") -and
                      ($null -ne (Get-Z2CmdParamValueAst -CmdAst $lockNewRegCalls[0] -ParamName "Module"))

    $odRestartCalls = @(if ($null -ne $oneDriveAst) {
        $oneDriveAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Restart-UltixExplorerSafe"
        }, $true)
    })
    $odRestartMod = if ($odRestartCalls.Count -eq 1) { Get-Z2CmdParamValueAst -CmdAst $odRestartCalls[0] -ParamName "Module" } else { $null }
    $odRestartOk  = ($odRestartCalls.Count -eq 1) -and
                    ($odRestartMod -is [System.Management.Automation.Language.StringConstantExpressionAst]) -and
                    ($odRestartMod.Value -eq "Z2_Bloatware")

    $odRebootCalls = @(if ($null -ne $oneDriveAst) {
        $oneDriveAst.FindAll({
            param($n)
            if ($n -isnot [System.Management.Automation.Language.CommandAst] -or $n.GetCommandName() -ine "Set-UltixRebootRequired") { return $false }
            $rAst = Get-Z2CmdParamValueAst -CmdAst $n -ParamName "Reason"
            return ($rAst -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $rAst.Value -eq "OneDrive Cleanup")
        }, $true)
    })
    Assert-UltixTest -Name "Deprovisioned lock uses New-UltixRegKey -EscalateAcl; OneDrive uses Restart-UltixExplorerSafe & flags reboot" `
        -Condition ($lockContractOk -and $odRestartOk -and $odRebootCalls.Count -ge 2) `
        -Detail "LockKey=$lockContractOk, ExplorerHelper=$odRestartOk, RebootSites=$($odRebootCalls.Count)"

    # 1c. All 8 UltixZ2Result executors emit Removed/Failed/Skipped and consume Get-UltixTaskResult
    $statExecutors = @(
        "Invoke-RemoveOneDrive",
        "Invoke-RemoveCapabilities",
        "Invoke-GarbageCollector",
        "Invoke-RemoveBloatware",
        "Show-AppxGrid",
        "Show-AppxProvGrid",
        "Show-CapsGrid",
        "Show-OptFeaturesGrid"
    )
    $missingStatFns = [System.Collections.Generic.List[string]]::new()
    foreach ($exName in $statExecutors) {
        $exAst = Get-Z2AstFunction -RootAst $z2Ast -Name $exName
        $exTxt = if ($null -ne $exAst) { $exAst.Extent.Text } else { "" }
        $ok = ($exTxt -match 'UltixZ2Result\s*=\s*\$true') -and
              ($exTxt -match '\bRemoved\s*=') -and
              ($exTxt -match '\bFailed\s*=') -and
              ($exTxt -match '\bSkipped\s*=') -and
              ($exTxt -match 'Get-UltixTaskResult\s+-Output\s+\$\w+\s+-MarkerProperty\s+"UltixZ2Result"')
        if (-not $ok) { [void]$missingStatFns.Add($exName) }
    }
    Assert-UltixTest -Name "All 8 Z2 executors return UltixZ2Result (Removed/Failed/Skipped) & consume Get-UltixTaskResult" `
        -Condition ($missingStatFns.Count -eq 0) `
        -Detail $(if ($missingStatFns.Count -eq 0) { "8/8 verified" } else { "Missing: $($missingStatFns -join ', ')" })

    # 1d. Live verification of -OnComplete poisoned-pipeline filters across all 4 grid inspectors
    $gridTargets = @(
        @{ Func = "Show-AppxGrid";        Prop = "PackageFullName" }
        @{ Func = "Show-AppxProvGrid";    Prop = "PackageName" }
        @{ Func = "Show-CapsGrid";        Prop = "Name" }
        @{ Func = "Show-OptFeaturesGrid"; Prop = "FeatureName" }
    )
    $poisonedPayload = @(
        $null,
        0,
        "leaked-stdout-string",
        @{ NotCustom = "hash" },
        [PSCustomObject]@{ UnrelatedProp = 123 },
        [PSCustomObject]@{ PackageFullName = "Contoso.App_1.0_x64__abc"; Name = "" },
        [PSCustomObject]@{ PackageName     = "Contoso.Prov_1.0_neutral_~_abc" },
        [PSCustomObject]@{ Name            = "App.StepsRecorder~~~~0.0.1.0"; State = "Installed" },
        [PSCustomObject]@{ FeatureName     = "TelnetClient"; RawState = "Disabled" }
    )
    $gridFilterErrs = [System.Collections.Generic.List[string]]::new()
    foreach ($gt in $gridTargets) {
        $gAst = Get-Z2AstFunction -RootAst $z2Ast -Name $gt.Func
        $wherePipe = if ($null -ne $gAst) {
            $gAst.Find({
                param($n)
                $n -is [System.Management.Automation.Language.PipelineAst] -and
                $n.PipelineElements.Count -ge 2 -and
                $n.PipelineElements[0].Extent.Text -eq '$output' -and
                $n.PipelineElements[1] -is [System.Management.Automation.Language.CommandAst] -and
                $n.PipelineElements[1].GetCommandName() -ieq "Where-Object"
            }, $true)
        } else { $null }

        if ($null -eq $wherePipe) {
            [void]$gridFilterErrs.Add("$($gt.Func): missing '`$output | Where-Object' filter")
            continue
        }
        $sbExpr = $wherePipe.PipelineElements[1].Find({
            param($n) $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst]
        }, $false)
        if ($null -eq $sbExpr -or $sbExpr.Extent.Text -notmatch [regex]::Escape($gt.Prop)) {
            [void]$gridFilterErrs.Add("$($gt.Func): filter does not check '$($gt.Prop)'")
            continue
        }
        $predSb   = $sbExpr.ScriptBlock.GetScriptBlock()
        $filtered = @($poisonedPayload | Where-Object -FilterScript $predSb)
        if ($filtered.Count -ne 1 -or $null -eq $filtered[0].PSObject.Properties[$gt.Prop]) {
            [void]$gridFilterErrs.Add("$($gt.Func): isolated $($filtered.Count) item(s) instead of 1")
        }
    }
    Assert-UltixTest -Name "Grid -OnComplete filters isolate exact target object from 9-item poisoned payload (4/4 grids)" `
        -Condition ($gridFilterErrs.Count -eq 0) `
        -Detail $(if ($gridFilterErrs.Count -eq 0) { "4/4 verified" } else { $gridFilterErrs -join " | " })

    # ------------------------------------------
    # 2. LOAD Z2_BLOATWARE + WHITELIST (24H2-26H2), PFN & FOD/CBS GUARD CONTRACTS
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        [void](Import-UltixModuleFunctions -RepoRoot $root -FunctionNames @("Get-UltixTaskResult"))
        . $z2Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Loaded Z2_Bloatware.ps1 and auto-discovered Get-UltixTaskResult cleanly" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z2_Bloatware behavioral tests after load failure.")
    }

    # 2a. 24H2-26H2 Protected Appx Whitelist (positive + negative lookahead / anchor checks)
    $protRegex = Get-UltixProtectedAppxRegex
    $mustProtect = @(
        "Microsoft.Windows.ShellExperienceHost",
        "Microsoft.Windows.StartMenuExperienceHost",
        "Microsoft.Windows.Search",
        "Microsoft.Windows.CloudExperienceHost",
        "Microsoft.Windows.AssignedAccessLockApp",
        "Microsoft.Windows.CapturePicker",
        "Microsoft.Windows.XGpuEjectDialog",
        "Microsoft.Windows.PinningConfirmationDialog",
        "Microsoft.Windows.OOBENetworkCaptivePortal",
        "Microsoft.Windows.OOBENetworkConnectionFlow",
        "Microsoft.Windows.Apprep.ChxApp",
        "MicrosoftWindows.UndockedDevKit",
        "MicrosoftWindows.Client.CBS",
        "Microsoft.LanguageExperiencePacken-US",
        "Microsoft.AAD.BrokerPlugin",
        "Microsoft.Win32WebViewHost",
        "Microsoft.SecHealthUI",
        "Microsoft.Windows.SecHealthUI",
        "Microsoft.WindowsStore",
        "Microsoft.DesktopAppInstaller",
        "Microsoft.Winget.Source",
        "Microsoft.GamingServices",
        "Microsoft.XboxGameOverlay",
        "Microsoft.D3DMappingLayers",
        "Microsoft.WinAppRuntime.DDLM.5001",
        "Microsoft.WindowsAppRuntime.1.5",
        "Microsoft.JPEG-XLImageExtension",
        "Microsoft.Paint"
    )
    $mustNotProtect = @(
        "MicrosoftWindows.Client.WebExperience",
        "MicrosoftWindows.Client.WebExperience.Extra",
        "Microsoft.XboxGamingOverlay",
        "Microsoft.MSPaint",
        "Microsoft.Copilot",
        "Microsoft.StartExperiencesApp",
        "Microsoft.Windows.Photos",
        "Disney.37853FC22B2CE",
        "NVIDIACorp.NVIDIAControlPanel",
        "RealtekSemiconductorCorp.RealtekAudioControl"
    )
    $missedProt = @($mustProtect    | Where-Object -FilterScript { $_ -notmatch $protRegex })
    $overProt   = @($mustNotProtect | Where-Object -FilterScript { $_ -match $protRegex })
    Assert-UltixTest -Name "Get-UltixProtectedAppxRegex enforces 24H2-26H2 whitelist & preserves Widgets/GameBar/DCH/bloat targets" `
        -Condition (($missedProt.Count -eq 0) -and ($overProt.Count -eq 0)) `
        -Detail "Missed=[$($missedProt -join ',')], OverProtected=[$($overProt -join ',')]"

    # 2b. Resolve-UltixPackageFamilyName edge cases
    $pfnStd   = Resolve-UltixPackageFamilyName -PackageName "WinUltix.SmokeApp_1.0.0.0_x64__8wekyb3d8bbwe"
    $pfnUnder = Resolve-UltixPackageFamilyName -PackageName "Vendor_App_Name_2.1.0.0_neutral_~_8wekyb3d8bbwe"
    $pfnBad   = Resolve-UltixPackageFamilyName -PackageName "Short_Only"
    $pfnEmpty = Resolve-UltixPackageFamilyName -PackageName "   "
    Assert-UltixTest -Name "Resolve-UltixPackageFamilyName handles standard, multi-underscore & malformed names" `
        -Condition (($pfnStd -eq "WinUltix.SmokeApp_8wekyb3d8bbwe") -and
                    ($pfnUnder -eq "Vendor_App_Name_8wekyb3d8bbwe") -and
                    ($pfnBad -eq "") -and ($pfnEmpty -eq "")) `
        -Detail "Std=$pfnStd, MultiUnder=$pfnUnder"

    # 2c. FOD & CBS Stub safety guards (VBSCRIPT, LA57, ReleaseType gate, OptIn & active inbox NIC lock)
    $isoGuards = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Get-CapabilitiesState", "Get-CapabilityStubState") `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off

            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value {
                param([string]$Module = "CORE")
                $null = $Module
            } -Force
            Set-Item -Path "Function:\global:Get-UltixInboxNicFodStatus" -Value {
                return [PSCustomObject]@{ InboxEthActive = $true; InboxWifiActive = $false }
            } -Force
            Set-Item -Path "Function:\global:Get-WindowsCapability" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @(
                    [PSCustomObject]@{ Name = "App.StepsRecorder~~~~0.0.1.0";                         State = "Installed" }
                    [PSCustomObject]@{ Name = "Browser.InternetExplorer~~~~0.0.11.0";                 State = "Installed" }
                    [PSCustomObject]@{ Name = "VBSCRIPT~~~~0.0.1.0";                                  State = "Installed" }
                    [PSCustomObject]@{ Name = "Windows.Kernel.LA57~~~~0.0.1.0";                       State = "Installed" }
                    [PSCustomObject]@{ Name = "Microsoft.Windows.Ethernet.Client.Intel.E1i68x64~~~~"; State = "Installed" }
                    [PSCustomObject]@{ Name = "Microsoft.Windows.Wifi.Client.Intel.Netwbw02~~~~";     State = "Installed" }
                )
            } -Force
            Set-Item -Path "Function:\global:Get-WindowsPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @(
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-VBSCRIPT-FoD-Stub~31bf3856ad364e35~amd64~~10.0";   PackageState = "Installed"; ReleaseType = "OnDemand Pack" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-Kernel-LA57-Stub~31bf3856ad364e35~amd64~~10.0";    PackageState = "Installed"; ReleaseType = "OnDemand Pack" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-Ethernet-Client-Stub~31bf3856ad364e35~amd64~~10.0"; PackageState = "Installed"; ReleaseType = "OnDemand Pack" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-Wifi-Client-Stub~31bf3856ad364e35~amd64~~10.0";    PackageState = "Installed"; ReleaseType = "OnDemand Pack" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-RandomUpdate-Stub~31bf3856ad364e35~amd64~~10.0";   PackageState = "Installed"; ReleaseType = "Update" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-WordPad-FoD-Stub~31bf3856ad364e35~amd64~~10.0";    PackageState = "Installed"; ReleaseType = "Feature Pack" }
                    [PSCustomObject]@{ PackageName = "Microsoft-Windows-UnknownLegacy-Stub~31bf3856ad364e35~amd64~~10.0";  PackageState = "Installed"; ReleaseType = "OnDemand Pack" }
                )
            } -Force

            $fodRes  = @(Get-CapabilitiesState)
            $stubRes = @(Get-CapabilityStubState)

            $stepsEntry = @($fodRes | Where-Object -FilterScript { $_.UIDisplayName -match 'StepsRecorder' }) | Select-Object -First 1
            $ieEntry    = @($fodRes | Where-Object -FilterScript { $_.UIDisplayName -match 'InternetExplorer' }) | Select-Object -First 1
            $ethEntry   = @($fodRes | Where-Object -FilterScript { $_.UIDisplayName -match 'Ethernet\.Client' }) | Select-Object -First 1
            $wifiEntry  = @($fodRes | Where-Object -FilterScript { $_.UIDisplayName -match 'Wifi\.Client' }) | Select-Object -First 1
            $vbFodHit   = @($fodRes | Where-Object -FilterScript { $_.UIDisplayName -match 'VBSCRIPT|LA57' })

            $fodOk = ($fodRes.Count -eq 20) -and ($vbFodHit.Count -eq 0) -and
                     ($null -ne $stepsEntry -and $stepsEntry.IsDetected -and -not $stepsEntry.OptIn) -and
                     ($null -ne $ieEntry -and $ieEntry.IsDetected -and $ieEntry.OptIn) -and
                     ($null -ne $ethEntry -and -not $ethEntry.IsDetected -and @($ethEntry.ActionData).Count -eq 0 -and $ethEntry.UIDisplayName -match '\[LOCKED') -and
                     ($null -ne $wifiEntry -and $wifiEntry.IsDetected -and $wifiEntry.OptIn -and $wifiEntry.UIDisplayName -match 'OEM driver active')

            $stubNames   = @($stubRes | ForEach-Object -Process { [string]$_.ActionData })
            $wordpadStub = @($stubRes | Where-Object -FilterScript { $_.ActionData -match 'WordPad' }) | Select-Object -First 1
            $unknownStub = @($stubRes | Where-Object -FilterScript { $_.ActionData -match 'UnknownLegacy' }) | Select-Object -First 1
            $wifiStub    = @($stubRes | Where-Object -FilterScript { $_.ActionData -match 'Wifi-Client' }) | Select-Object -First 1

            $stubOk = ($stubRes.Count -eq 3) -and
                      (@($stubNames | Where-Object -FilterScript { $_ -match 'VBSCRIPT|LA57|Ethernet-Client|RandomUpdate' }).Count -eq 0) -and
                      ($null -ne $wordpadStub -and -not $wordpadStub.OptIn) -and
                      ($null -ne $unknownStub -and $unknownStub.OptIn -and $unknownStub.UIDisplayName -match 'Unverified') -and
                      ($null -ne $wifiStub -and $wifiStub.OptIn)

            return [PSCustomObject]@{ FodOk = $fodOk; StubOk = $stubOk; FodCount = $fodRes.Count; StubCount = $stubRes.Count }
        }
    $gObj = if ($isoGuards.Output.Count -gt 0) { $isoGuards.Output[-1] } else { $null }
    Assert-UltixTest -Name "Get-CapabilitiesState & Get-CapabilityStubState enforce VBSCRIPT/LA57, ReleaseType, OptIn & active NIC locks" `
        -Condition ((-not $isoGuards.HadErrors) -and ($null -ne $gObj) -and $gObj.FodOk -and $gObj.StubOk) `
        -Detail $(if ($isoGuards.HadErrors) { $isoGuards.Errors -join "; " } elseif ($null -ne $gObj) { "FodOk=$($gObj.FodOk)($($gObj.FodCount)), StubOk=$($gObj.StubOk)($($gObj.StubCount))" } else { "No result" })

    # ------------------------------------------
    # 3. ISOLATED READ-ONLY BEHAVIORAL DRY-RUNS (T1 - T9)
    # ------------------------------------------
    $z2HelperPreload = @(
        "Get-UltixProtectedAppxRegex",
        "Resolve-UltixPackageFamilyName",
        "Set-UltixAppxDeprovisionedLock",
        "Remove-UltixProvisionedAppxSafe",
        "Remove-UltixInstalledAppxSafe",
        "Remove-UltixCapabilitySafe",
        "Get-UltixTaskResult"
    )

    # --- T1: Set-UltixAppxDeprovisionedLock ---
    $isoT1 = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Set-UltixAppxDeprovisionedLock") `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs        = [System.Collections.Generic.List[string]]::new()
                NewRegKeyCalls = [System.Collections.Generic.List[PSCustomObject]]::new()
                MockPathExists = $false
                ThrowOnCreate  = $false
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $rec.MockPathExists
            } -Force
            Set-Item -Path "Function:\global:New-UltixRegKey" -Value {
                param([string]$Path, [string]$Module = "CORE", [switch]$EscalateAcl)
                [void]$rec.NewRegKeyCalls.Add([PSCustomObject]@{ Path = $Path; Module = $Module; EscalateAcl = $EscalateAcl.IsPresent })
                if ($rec.ThrowOnCreate) {
                    throw [System.UnauthorizedAccessException]::new("Mock ACL denied")
                }
            } -Force

            $fakePfn = "WinUltix.SmokeTest.NonExistent_0000000000000"

            # T1a: Whitespace -> $false; Absent -> creates key with -EscalateAcl; Existing -> short-circuit
            $rEmpty = @(Set-UltixAppxDeprovisionedLock -PackageFamilyName "   ")
            $rNew   = @(Set-UltixAppxDeprovisionedLock -PackageFamilyName $fakePfn -Module "Z2_Bloatware")
            $rec.MockPathExists = $true
            $rExist = @(Set-UltixAppxDeprovisionedLock -PackageFamilyName $fakePfn -Module "Z2_Bloatware")

            $t1aOk = ($rEmpty.Count -eq 1 -and $rEmpty[0] -eq $false) -and
                     ($rNew.Count -eq 1 -and $rNew[0] -eq $true) -and
                     ($rExist.Count -eq 1 -and $rExist[0] -eq $true) -and
                     ($rec.NewRegKeyCalls.Count -eq 1) -and
                     ($rec.NewRegKeyCalls[0].EscalateAcl -eq $true) -and
                     ($rec.NewRegKeyCalls[0].Module -eq "Z2_Bloatware") -and
                     ($rec.NewRegKeyCalls[0].Path -like "*\Deprovisioned\$fakePfn")

            # T1b: ACL throw -> returns exact 1 $false & logs explicit warning
            $rec.MockPathExists = $false
            $rec.ThrowOnCreate  = $true
            $rec.GuiLogs.Clear()
            $rFail = @(Set-UltixAppxDeprovisionedLock -PackageFamilyName $fakePfn -Module "Z2_Bloatware")
            $t1bOk = ($rFail.Count -eq 1 -and $rFail[0] -eq $false) -and
                     (($rec.GuiLogs -join "`n") -match 'Failed to lock Deprovisioned key.*Mock ACL denied')

            return [PSCustomObject]@{ T1aOk = $t1aOk; T1bOk = $t1bOk }
        }
    $t1Obj = if ($isoT1.Output.Count -gt 0) { $isoT1.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T1a] Set-UltixAppxDeprovisionedLock: whitespace guard, existing short-circuit, EscalateAcl & zero leak" `
        -Condition ((-not $isoT1.HadErrors) -and ($null -ne $t1Obj) -and $t1Obj.T1aOk) `
        -Detail $(if ($isoT1.HadErrors) { $isoT1.Errors -join "; " } else { "" })
    Assert-UltixTest -Name "[T1b] Set-UltixAppxDeprovisionedLock: returns false & logs warning on ACL throw" `
        -Condition ((-not $isoT1.HadErrors) -and ($null -ne $t1Obj) -and $t1Obj.T1bOk)

    # --- T2, T3, T4: Safe Removal Helpers (Provisioned, Installed + Expert Pairing, Capability) ---
    $isoSafe = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions $z2HelperPreload `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs        = [System.Collections.Generic.List[string]]::new()
                RebootReasons  = [System.Collections.Generic.List[string]]::new()
                ExpertEvents   = [System.Collections.Generic.List[PSCustomObject]]::new()
                NewRegKeyCalls = [System.Collections.Generic.List[PSCustomObject]]::new()
                ProvMode       = "SuccessReboot"
                AppAllMode     = "Success"
                AppCurMode     = "Success"
                CapMode        = "SuccessReboot"
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "Pending Changes")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $false
            } -Force
            Set-Item -Path "Function:\global:New-UltixRegKey" -Value {
                param([string]$Path, [string]$Module = "CORE", [switch]$EscalateAcl)
                [void]$rec.NewRegKeyCalls.Add([PSCustomObject]@{ Path = $Path; Module = $Module; EscalateAcl = $EscalateAcl.IsPresent })
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$PackageName = "")
                $null = $Online, $PackageName
                if ($rec.ProvMode -eq "StubMissing") { throw [System.IO.FileNotFoundException]::new("DISM failed: 0x80070002") }
                if ($rec.ProvMode -eq "HardFail")    { throw [System.InvalidOperationException]::new("Access denied 0x80070005") }
                return [PSCustomObject]@{ RestartNeeded = ($rec.ProvMode -eq "SuccessReboot") }
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxPackage" -Value {
                [CmdletBinding()]
                param([string]$Package = "", [switch]$AllUsers)
                $null = $Package
                if ($AllUsers.IsPresent) {
                    if ($rec.AppAllMode -eq "Fail") { throw [System.InvalidOperationException]::new("AllUsers removal failed") }
                    return
                }
                if ($rec.AppCurMode -eq "Fail") { throw [System.InvalidOperationException]::new("CurrentUser removal failed") }
            } -Force
            Set-Item -Path "Function:\global:Remove-WindowsCapability" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$Name = "")
                $null = $Online, $Name
                if ($rec.CapMode -eq "Fail") { throw [System.InvalidOperationException]::new("CBS capability removal error") }
                return [PSCustomObject]@{ RestartNeeded = ($rec.CapMode -eq "SuccessReboot") }
            } -Force

            $provPkg = "WinUltix.SmokeApp_1.0.0.0_x64__8wekyb3d8bbwe"
            $fakePfn = "WinUltix.SmokeApp_8wekyb3d8bbwe"

            # T2a: Provisioned Removed + RestartNeeded + finally lock
            $rec.ProvMode = "SuccessReboot"
            $p1 = Remove-UltixProvisionedAppxSafe -PackageName $provPkg -DisplayName "SmokeApp"
            $t2aSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t2a = ($p1.Status -eq "Removed") -and $p1.RestartNeeded -and $p1.LockApplied -and
                   ($rec.RebootReasons -contains "Appx Deprovision") -and
                   ($rec.NewRegKeyCalls.Count -eq 1) -and
                   ($rec.NewRegKeyCalls[0].Path -like "*\Deprovisioned\$fakePfn") -and
                   ($t2aSeq -eq "CMD,RES:0")

            # T2b: 0x80070002 -> StubMissing + finally lock
            $rec.ExpertEvents.Clear(); $rec.NewRegKeyCalls.Clear()
            $rec.ProvMode = "StubMissing"
            $p2 = Remove-UltixProvisionedAppxSafe -PackageName $provPkg -DisplayName "SmokeApp"
            $t2bSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t2b = ($p2.Status -eq "StubMissing") -and $p2.LockApplied -and ($rec.NewRegKeyCalls.Count -eq 1) -and ($t2bSeq -eq "CMD,RES:1")

            # T2c: HardFail -> Failed + finally lock + ErrorMessage
            $rec.ExpertEvents.Clear(); $rec.NewRegKeyCalls.Clear()
            $rec.ProvMode = "HardFail"
            $p3 = Remove-UltixProvisionedAppxSafe -PackageName $provPkg -DisplayName "SmokeApp"
            $t2cSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t2c = ($p3.Status -eq "Failed") -and $p3.LockApplied -and ($p3.ErrorMessage -match '0x80070005') -and ($t2cSeq -eq "CMD,RES:1")

            # T3a: Installed AllUsers -> CurrentUser fallback & Expert Console pairing
            $rec.ExpertEvents.Clear(); $rec.NewRegKeyCalls.Clear()
            $rec.AppAllMode = "Fail"; $rec.AppCurMode = "Success"
            $a1 = Remove-UltixInstalledAppxSafe -PackageFullName $provPkg -DisplayName "SmokeApp" -PackageFamilyName $fakePfn
            $t3aSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t3a = ($a1.Status -eq "Removed") -and $a1.UsedFallback -and ($rec.NewRegKeyCalls.Count -eq 1) -and ($t3aSeq -eq "CMD,RES:1,CMD,RES:0")

            # T3b: Both scopes fail -> Failed, zero lock & balanced Expert log
            $rec.ExpertEvents.Clear(); $rec.NewRegKeyCalls.Clear()
            $rec.AppAllMode = "Fail"; $rec.AppCurMode = "Fail"
            $a2 = Remove-UltixInstalledAppxSafe -PackageFullName $provPkg -DisplayName "SmokeApp" -PackageFamilyName $fakePfn
            $t3bSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t3b = ($a2.Status -eq "Failed") -and (-not $a2.UsedFallback) -and
                   ($a2.ErrorMessage -match 'CurrentUser removal failed') -and
                   ($rec.NewRegKeyCalls.Count -eq 0) -and ($t3bSeq -eq "CMD,RES:1,CMD,RES:1")

            # T4a: Capability Removed + RestartNeeded
            $rec.ExpertEvents.Clear(); $rec.RebootReasons.Clear()
            $rec.CapMode = "SuccessReboot"
            $c1 = Remove-UltixCapabilitySafe -Name "App.StepsRecorder~~~~0.0.1.0"
            $t4aSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t4a = ($c1.Status -eq "Removed") -and $c1.RestartNeeded -and
                   ($rec.RebootReasons -contains "Windows Capabilities (FOD)") -and ($t4aSeq -eq "CMD,RES:0")

            # T4b: Capability Failure -> Failed + ErrorMessage
            $rec.ExpertEvents.Clear()
            $rec.CapMode = "Fail"
            $c2 = Remove-UltixCapabilitySafe -Name "App.StepsRecorder~~~~0.0.1.0"
            $t4bSeq = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $t4b = ($c2.Status -eq "Failed") -and ($c2.ErrorMessage -match 'CBS capability removal error') -and ($t4bSeq -eq "CMD,RES:1")

            return [PSCustomObject]@{
                T2a = $t2a; T2b = $t2b; T2c = $t2c
                T3a = $t3a; T3aSeq = $t3aSeq; T3b = $t3b; T3bSeq = $t3bSeq
                T4a = $t4a; T4b = $t4b
            }
        }
    $sObj = if ($isoSafe.Output.Count -gt 0) { $isoSafe.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T2a] Remove-UltixProvisionedAppxSafe: Removed + RestartNeeded + finally lock + Expert pairing" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T2a) `
        -Detail $(if ($isoSafe.HadErrors) { $isoSafe.Errors -join "; " } else { "" })
    Assert-UltixTest -Name "[T2b] Remove-UltixProvisionedAppxSafe: 0x80070002 -> StubMissing + finally lock" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T2b)
    Assert-UltixTest -Name "[T2c] Remove-UltixProvisionedAppxSafe: HardFail -> Failed + finally lock + ErrorMessage" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T2c)
    Assert-UltixTest -Name "[T3a] Remove-UltixInstalledAppxSafe: AllUsers->CurrentUser fallback & balanced Expert Console" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T3a) `
        -Detail $(if ($null -ne $sObj) { $sObj.T3aSeq } else { "" })
    Assert-UltixTest -Name "[T3b] Remove-UltixInstalledAppxSafe: both scopes fail -> Failed, zero lock & balanced Expert Console" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T3b) `
        -Detail $(if ($null -ne $sObj) { $sObj.T3bSeq } else { "" })
    Assert-UltixTest -Name "[T4a] Remove-UltixCapabilitySafe: Removed + RestartNeeded + RebootRequired flag" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T4a)
    Assert-UltixTest -Name "[T4b] Remove-UltixCapabilitySafe: failure -> Failed + ErrorMessage + Expert pairing" `
        -Condition ((-not $isoSafe.HadErrors) -and ($null -ne $sObj) -and $sObj.T4b)

    # --- T5: Real Get-UltixTaskResult & Invoke-RemoveCapabilityStubs (Removed / 0x800f0825 Permanent / Failed) ---
    $noisyOut = @(
        "junk",
        $null,
        99,
        [PSCustomObject]@{ Other = 1 },
        [PSCustomObject]@{ UltixZ2Result = $true; Removed = 1; Skipped = 0; Failed = 9 },
        [PSCustomObject]@{ UltixZ2Result = $true; Removed = 3; Skipped = 2; Failed = 1 }
    )
    $extracted = Get-UltixTaskResult -Output $noisyOut -MarkerProperty "UltixZ2Result"
    Assert-UltixTest -Name "[T5a] Get-UltixTaskResult extracts last UltixZ2Result from noisy pipeline" `
        -Condition ($null -ne $extracted -and $extracted.Removed -eq 3 -and $extracted.Skipped -eq 2 -and $extracted.Failed -eq 1)

    $isoStubs = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-RemoveCapabilityStubs") `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                RebootReasons = [System.Collections.Generic.List[string]]::new()
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "CORE") $null = $Module } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "Pending Changes")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                $null = $CommandText, $Module
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                $null = $OutputText, $ExitCode, $Module
            } -Force
            Set-Item -Path "Function:\global:Remove-WindowsPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$PackageName = "", [switch]$NoRestart)
                $null = $Online, $NoRestart
                if ($PackageName -match 'PERM') { throw [System.InvalidOperationException]::new("CBS permanent package 0x800f0825") }
                if ($PackageName -match 'FAIL') { throw [System.InvalidOperationException]::new("CBS hard error 0x800f081f") }
                return [PSCustomObject]@{ RestartNeeded = $true }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $ln  = $null
                while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            $stubItems = @(
                [PSCustomObject]@{ UIDisplayName = "Stub OK";   ActionData = "Mock.Stub.OK~10.0" }
                [PSCustomObject]@{ UIDisplayName = "Stub PERM"; ActionData = "Mock.Stub.PERM~10.0" }
                [PSCustomObject]@{ UIDisplayName = "Stub FAIL"; ActionData = "Mock.Stub.FAIL~10.0" }
            )
            Invoke-RemoveCapabilityStubs -SelectedItems $stubItems
            $summary = ($rec.GuiLogs | Select-Object -Last 1)
            return [PSCustomObject]@{
                Summary   = $summary.Trim()
                SummaryOk = ($summary -match '\[\!\] CBS stub purge finished: 1 removed, 1 permanent/skipped, 1 failed\.')
                RebootOk  = ($rec.RebootReasons -contains "CBS Capability Stubs")
            }
        }
    $stObj = if ($isoStubs.Output.Count -gt 0) { $isoStubs.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T5b] Invoke-RemoveCapabilityStubs separates Removed+Reboot, 0x800f0825 Permanent & Hard Fail" `
        -Condition ((-not $isoStubs.HadErrors) -and ($null -ne $stObj) -and $stObj.SummaryOk -and $stObj.RebootOk) `
        -Detail $(if ($isoStubs.HadErrors) { $isoStubs.Errors -join "; " } elseif ($null -ne $stObj) { $stObj.Summary } else { "No result" })

    # --- T6: Invoke-RemoveCapabilities & Invoke-GarbageCollector (ordering + Removed/Skipped/Failed) ---
    $isoT6 = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions ($z2HelperPreload + @("Invoke-RemoveCapabilities", "Invoke-GarbageCollector")) `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                OpOrder       = [System.Collections.Generic.List[string]]::new()
                FailLockOnPkg = "LockFail"
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "CORE") $null = $Module } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value { param([string]$Reason = "") $null = $Reason } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                $null = $CommandText, $Module
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                $null = $OutputText, $ExitCode, $Module
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $false
            } -Force
            Set-Item -Path "Function:\global:New-UltixRegKey" -Value {
                param([string]$Path, [string]$Module = "CORE", [switch]$EscalateAcl)
                $null = $Module, $EscalateAcl
                if ($Path -match [regex]::Escape($rec.FailLockOnPkg)) {
                    throw [System.UnauthorizedAccessException]::new("Mock lock denied")
                }
            } -Force
            Set-Item -Path "Function:\global:Remove-WindowsCapability" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$Name = "")
                $null = $Online
                if ($Name -match 'FAIL') { throw [System.InvalidOperationException]::new("CBS fail") }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$PackageName = "")
                $null = $Online
                [void]$rec.OpOrder.Add("PROV:$PackageName")
                throw [System.IO.FileNotFoundException]::new("DISM failed: 0x80070002")
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxPackage" -Value {
                [CmdletBinding()]
                param([string]$Package = "", [switch]$AllUsers)
                [void]$rec.OpOrder.Add("FW:$Package")
                if ($AllUsers.IsPresent) { throw [System.InvalidOperationException]::new("AllUsers failed") }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $ln  = $null
                while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # T6a: Invoke-RemoveCapabilities
            $capItems = @(
                [PSCustomObject]@{ UIDisplayName = "Cap OK";    ActionData = @([PSCustomObject]@{ Name = "Cap.OK~~~~0.0.1.0" }) }
                [PSCustomObject]@{ UIDisplayName = "Cap FAIL";  ActionData = @([PSCustomObject]@{ Name = "Cap.FAIL~~~~0.0.1.0" }) }
                [PSCustomObject]@{ UIDisplayName = "Cap EMPTY"; ActionData = @() }
            )
            Invoke-RemoveCapabilities -SelectedItems $capItems
            $capSummary = ($rec.GuiLogs | Select-Object -Last 1)

            # T6b: Invoke-GarbageCollector (pass Framework BEFORE Provisioned to verify sort order)
            $rec.GuiLogs.Clear()
            $rec.OpOrder.Clear()
            $gcItems = @(
                [PSCustomObject]@{ UIDisplayName = "Orphan FW";        ActionData = @{ Type = "Framework";   Target = "WinUltix.FW_1.0_x64__8wekyb3d8bbwe" } }
                [PSCustomObject]@{ UIDisplayName = "Orphan Prov Lock"; ActionData = @{ Type = "Provisioned"; Target = "WinUltix.ProvOk_1.0_x64__8wekyb3d8bbwe" } }
                [PSCustomObject]@{ UIDisplayName = "Orphan Prov Fail"; ActionData = @{ Type = "Provisioned"; Target = "WinUltix.LockFail_1.0_x64__8wekyb3d8bbwe" } }
                [PSCustomObject]@{ UIDisplayName = "Unknown";          ActionData = @{ Type = "Other";       Target = "X" } }
            )
            Invoke-GarbageCollector -SelectedItems $gcItems
            $gcSummary = ($rec.GuiLogs | Select-Object -Last 1)

            $orderOk = ($rec.OpOrder.Count -ge 3) -and
                       ($rec.OpOrder[0] -like 'PROV:*') -and
                       ($rec.OpOrder[1] -like 'PROV:*') -and
                       ($rec.OpOrder[2] -like 'FW:*')

            return [PSCustomObject]@{
                CapSummary = $capSummary.Trim()
                CapOk      = ($capSummary -match '\[\!\] System features \(FOD\) removal finished: 1 removed, 1 skipped, 1 failed\.')
                GcSummary  = $gcSummary.Trim()
                GcOk       = ($gcSummary -match '\[\!\] Appx Garbage Collector finished: 1 removed, 2 skipped, 1 failed\.')
                OrderOk    = $orderOk
            }
        }
    $t6Obj = if ($isoT6.Output.Count -gt 0) { $isoT6.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T6a] Invoke-RemoveCapabilities: accurate Removed/Skipped/Failed summary" `
        -Condition ((-not $isoT6.HadErrors) -and ($null -ne $t6Obj) -and $t6Obj.CapOk) `
        -Detail $(if ($isoT6.HadErrors) { $isoT6.Errors -join "; " } elseif ($null -ne $t6Obj) { $t6Obj.CapSummary } else { "No result" })
    Assert-UltixTest -Name "[T6b] Invoke-GarbageCollector: sorts Provisioned before Framework, accounts StubMissing+Lock & fallback" `
        -Condition ((-not $isoT6.HadErrors) -and ($null -ne $t6Obj) -and $t6Obj.GcOk -and $t6Obj.OrderOk) `
        -Detail $(if ($null -ne $t6Obj) { "OrderOk=$($t6Obj.OrderOk) | $($t6Obj.GcSummary)" } else { "No result" })

    # --- T7: Invoke-RemoveBloatware (Recall Expert pairing, HKCU/SID dedup, ordering & selective process kill) ---
    $isoT7 = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions ($z2HelperPreload + @("Invoke-RemoveBloatware")) `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $curSid = ""
            $winId  = $null
            try {
                $winId = [System.Security.Principal.WindowsIdentity]::GetCurrent()
                if ($null -ne $winId -and $null -ne $winId.User) { $curSid = $winId.User.Value }
            } finally {
                if ($null -ne $winId) { $winId.Dispose() }
            }

            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                RebootReasons = [System.Collections.Generic.List[string]]::new()
                ExpertEvents  = [System.Collections.Generic.List[PSCustomObject]]::new()
                SetRegCalls   = [System.Collections.Generic.List[PSCustomObject]]::new()
                KilledProcs   = [System.Collections.Generic.List[string]]::new()
                OpOrder       = [System.Collections.Generic.List[string]]::new()
                MockProfiles  = @()
                MockProvList  = @()
                RecallRemFail = $false
                RecallAllFail = $false
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "CORE") $null = $Module } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "Pending Changes")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                foreach ($n in @($Name)) { [void]$rec.KilledProcs.Add($n) }
                if ($PassThru.IsPresent) { return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true } }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $false
            } -Force
            Set-Item -Path "Function:\global:New-UltixRegKey" -Value {
                param([string]$Path, [string]$Module = "CORE", [switch]$EscalateAcl)
                $null = $Path, $Module, $EscalateAcl
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", [AllowEmptyString()]$Value = "", [string]$Type = "DWord", [string]$Module = "CORE", [switch]$EscalateAcl)
                $null = $Type, $EscalateAcl
                [void]$rec.SetRegCalls.Add([PSCustomObject]@{ Path = $Path; Name = $Name; Value = $Value; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Get-UltixUserProfiles" -Value { return @($rec.MockProfiles) } -Force
            Set-Item -Path "Function:\global:Get-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @($rec.MockProvList)
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$PackageName = "")
                $null = $Online
                [void]$rec.OpOrder.Add("PROV:$PackageName")
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxPackage" -Value {
                [CmdletBinding()]
                param([string]$Package = "", [switch]$AllUsers)
                $null = $AllUsers
                [void]$rec.OpOrder.Add("INST:$Package")
                if ($Package -match 'Copilot|FailApp') { throw [System.InvalidOperationException]::new("API block") }
            } -Force
            Set-Item -Path "Function:\global:Disable-WindowsOptionalFeature" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$FeatureName = "", [switch]$Remove, [switch]$NoRestart)
                $null = $Online, $NoRestart
                if ($FeatureName -eq "Recall") {
                    if ($rec.RecallAllFail) { throw [System.InvalidOperationException]::new("CBS locked") }
                    if ($Remove.IsPresent -and $rec.RecallRemFail) { throw [System.InvalidOperationException]::new("Recall -Remove unsupported") }
                    return [PSCustomObject]@{ RestartNeeded = $true }
                }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $ln  = $null
                while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # T7a: Recall -Remove retry & SID/HKCU deduplication
            $rec.MockProfiles = @(
                [PSCustomObject]@{ SID = $curSid; UserName = $env:USERNAME; LocalPath = $env:USERPROFILE; HiveRoot = "Registry::HKEY_USERS\$curSid"; IsHiveLoaded = $true }
            )
            $rec.RecallRemFail = $true
            $recallAndCopilot = @(
                [PSCustomObject]@{ UIDisplayName = "Windows Recall & AI Snapshots";  ActionData = @{ IsRecall = $true;  RecallFeature = $true; Provisioned = @(); Installed = @() } }
                [PSCustomObject]@{ UIDisplayName = "Windows Copilot & AI Assistant"; ActionData = @{ IsRecall = $false; Provisioned = @(); Installed = @() } }
            )
            Invoke-RemoveBloatware -SelectedItems $recallAndCopilot

            $recallEvs = @($rec.ExpertEvents | Where-Object -FilterScript { $_.Text -match 'Recall|without -Remove' })
            $recallSeq = ($recallEvs | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $hkcuCnt   = @($rec.SetRegCalls | Where-Object -FilterScript { $_.Path -like 'HKCU:\*' }).Count
            $hkuCnt    = @($rec.SetRegCalls | Where-Object -FilterScript { $_.Path -like "Registry::HKEY_USERS\$curSid\*" }).Count
            $hklmCnt   = @($rec.SetRegCalls | Where-Object -FilterScript { $_.Path -like 'HKLM:\*' }).Count

            $t7aOk = ($recallSeq -eq "CMD,RES:1,CMD,RES:0") -and ($rec.RebootReasons -contains "Recall Feature")
            $t7bOk = ($hkcuCnt -eq 0) -and ($hkuCnt -eq 3) -and ($hklmCnt -eq 3)

            # T7c: Fallback to HKCU when no loaded SID hives exist + Recall double-fail Expert pairing
            $rec.GuiLogs.Clear(); $rec.ExpertEvents.Clear(); $rec.SetRegCalls.Clear(); $rec.RebootReasons.Clear()
            $rec.MockProfiles  = @()
            $rec.RecallAllFail = $true
            Invoke-RemoveBloatware -SelectedItems $recallAndCopilot
            $recallFailEvs = @($rec.ExpertEvents | Where-Object -FilterScript { $_.Text -match 'Recall|CBS locked' })
            $recallFailSeq = ($recallFailEvs | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","
            $hkcuFbCnt     = @($rec.SetRegCalls | Where-Object -FilterScript { $_.Path -like 'HKCU:\*' }).Count
            $t7cOk         = ($hkcuFbCnt -eq 3) -and ($recallFailSeq -eq "CMD,RES:1,CMD,RES:1")

            # T7d: Provisioned-before-Installed order, selective process kill & Copilot API-block -> Skipped vs normal -> Failed
            $rec.GuiLogs.Clear(); $rec.ExpertEvents.Clear(); $rec.SetRegCalls.Clear(); $rec.KilledProcs.Clear(); $rec.OpOrder.Clear()
            $rec.RecallAllFail = $false
            $rec.RecallRemFail = $false
            $widProvPkg = "MicrosoftWindows.Client.WebExperience_1.0_x64__cw5n1h2txyewy"
            $rec.MockProvList = @([PSCustomObject]@{ PackageName = $widProvPkg; DisplayName = "MicrosoftWindows.Client.WebExperience" })
            $mixedItems = @(
                [PSCustomObject]@{
                    UIDisplayName = "Windows Widgets (Client.WebExperience)"
                    ActionData    = @{
                        IsRecall    = $false
                        Provisioned = @([PSCustomObject]@{ PackageName = $widProvPkg; DisplayName = "MicrosoftWindows.Client.WebExperience" })
                        Installed   = @([PSCustomObject]@{ Name = "MicrosoftWindows.Client.WebExperience"; PackageFullName = $widProvPkg; PackageFamilyName = "MicrosoftWindows.Client.WebExperience_cw5n1h2txyewy" })
                    }
                }
                [PSCustomObject]@{
                    UIDisplayName = "Windows Copilot & AI Assistant"
                    ActionData    = @{
                        IsRecall    = $false
                        Provisioned = @()
                        Installed   = @([PSCustomObject]@{ Name = "Microsoft.Copilot"; PackageFullName = "Microsoft.Copilot_1.0_x64__8wekyb3d8bbwe"; PackageFamilyName = "Microsoft.Copilot_8wekyb3d8bbwe" })
                    }
                }
                [PSCustomObject]@{
                    UIDisplayName = "Contoso FailApp"
                    ActionData    = @{
                        IsRecall    = $false
                        Provisioned = @()
                        Installed   = @([PSCustomObject]@{ Name = "Contoso.FailApp"; PackageFullName = "Contoso.FailApp_1.0_x64__abc"; PackageFamilyName = "Contoso.FailApp_abc" })
                    }
                }
            )
            Invoke-RemoveBloatware -SelectedItems $mixedItems
            $mixedSummary = ($rec.GuiLogs | Select-Object -Last 1)
            $t7dOrderOk   = ($rec.OpOrder.Count -ge 2) -and ($rec.OpOrder[0] -eq "PROV:$widProvPkg") -and ($rec.OpOrder[1] -eq "INST:$widProvPkg")
            $t7dKillOk    = ($rec.KilledProcs -contains "Widgets") -and ($rec.KilledProcs -contains "Copilot") -and
                            ($rec.KilledProcs -notcontains "msteams") -and ($rec.KilledProcs -notcontains "GameBar")
            $t7dSumOk     = ($mixedSummary -match '\[\!\] Aggressive Bloatware Removal finished: 2 removed, 1 skipped, 1 failed\.')

            return [PSCustomObject]@{
                T7aOk = $t7aOk; RecallSeq = $recallSeq
                T7bOk = $t7bOk; HiveCounts = "HKCU=$hkcuCnt, HKU=$hkuCnt, HKLM=$hklmCnt"
                T7cOk = $t7cOk; FailSeq = $recallFailSeq; HkcuFb = $hkcuFbCnt
                T7dOk = ($t7dOrderOk -and $t7dKillOk -and $t7dSumOk); MixedSummary = $mixedSummary.Trim()
            }
        }
    $t7Obj = if ($isoT7.Output.Count -gt 0) { $isoT7.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T7a] Invoke-RemoveBloatware (Recall): closes -Remove with EXIT 1 before retry & flags reboot" `
        -Condition ((-not $isoT7.HadErrors) -and ($null -ne $t7Obj) -and $t7Obj.T7aOk) `
        -Detail $(if ($isoT7.HadErrors) { $isoT7.Errors -join "; " } elseif ($null -ne $t7Obj) { $t7Obj.RecallSeq } else { "No result" })
    Assert-UltixTest -Name "[T7b] Invoke-RemoveBloatware: zero HKCU duplication when current SID hive is loaded" `
        -Condition ((-not $isoT7.HadErrors) -and ($null -ne $t7Obj) -and $t7Obj.T7bOk) `
        -Detail $(if ($null -ne $t7Obj) { $t7Obj.HiveCounts } else { "" })
    Assert-UltixTest -Name "[T7c] Invoke-RemoveBloatware: falls back to HKCU when no SID hives loaded & pairs Recall double-fail" `
        -Condition ((-not $isoT7.HadErrors) -and ($null -ne $t7Obj) -and $t7Obj.T7cOk) `
        -Detail $(if ($null -ne $t7Obj) { "HKCU=$($t7Obj.HkcuFb), Seq=$($t7Obj.FailSeq)" } else { "" })
    Assert-UltixTest -Name "[T7d] Invoke-RemoveBloatware: Provisioned->Installed order, selective kill & Copilot GPO-skip vs fail" `
        -Condition ((-not $isoT7.HadErrors) -and ($null -ne $t7Obj) -and $t7Obj.T7dOk) `
        -Detail $(if ($null -ne $t7Obj) { $t7Obj.MixedSummary } else { "" })

    # --- T8: Invoke-RemoveOneDrive (absent items -> Skipped; locked folder -> Explorer restart + RebootRequired + Failed) ---
    $isoT8 = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-RemoveOneDrive", "Get-UltixTaskResult") `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs          = [System.Collections.Generic.List[string]]::new()
                RebootReasons    = [System.Collections.Generic.List[string]]::new()
                ExpertEvents     = [System.Collections.Generic.List[PSCustomObject]]::new()
                KilledProcs      = [System.Collections.Generic.List[string]]::new()
                ExplorerRestarts = [System.Collections.Generic.List[string]]::new()
                AclDirs          = [System.Collections.Generic.List[string]]::new()
                RemovedItems     = [System.Collections.Generic.List[string]]::new()
                LockedFolder     = 'Z:\__WinUltix_Mock_LockedOneDrive__'
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "Pending Changes")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "CMD"; Text = $CommandText; ExitCode = -1; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                [void]$rec.ExpertEvents.Add([PSCustomObject]@{ Kind = "RES"; Text = $OutputText; ExitCode = $ExitCode; Module = $Module })
            } -Force
            Set-Item -Path "Function:\global:Get-UltixUserProfiles" -Value { return @() } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                foreach ($n in @($Name)) { [void]$rec.KilledProcs.Add($n) }
                if ($PassThru.IsPresent) { return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true } }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Restart-UltixExplorerSafe" -Value {
                param([string]$Module = "CORE")
                [void]$rec.ExplorerRestarts.Add($Module)
            } -Force
            Set-Item -Path "Function:\global:Grant-UltixDirectoryAdminAccess" -Value {
                param([string]$TargetPath = "", [string]$Module = "CORE", [switch]$PassThru)
                $null = $Module
                [void]$rec.AclDirs.Add($TargetPath)
                if ($PassThru.IsPresent) { return $true }
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [string]$Name = "", [switch]$IgnoreMissing, [string]$Module = "CORE", [switch]$EscalateAcl)
                $null = $Path, $Name, $IgnoreMissing, $Module, $EscalateAcl
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -eq $rec.LockedFolder)
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string[]]$Include = @(), [switch]$Recurse, [switch]$File, [switch]$Force)
                $null = $LiteralPath, $Include, $Recurse, $File, $Force
                return @()
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [switch]$Recurse, [switch]$Force)
                $null = $Recurse, $Force
                [void]$rec.RemovedItems.Add($LiteralPath)
            } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value {
                [CmdletBinding()]
                param([int]$Milliseconds = 0, [int]$Seconds = 0)
                $null = $Milliseconds, $Seconds
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                $ln  = $null
                while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # T8a: Absent Registry + Folder -> 0 removed, 2 skipped, 0 failed
            $odAbsent = @(
                [PSCustomObject]@{ UIDisplayName = "Fake Reg";    ActionData = @{ Type = "Registry"; Path = 'HKCU:\Software\__WinUltix_Mock_Absent__' } }
                [PSCustomObject]@{ UIDisplayName = "Fake Folder"; ActionData = @{ Type = "Folder";   Path = 'Z:\__WinUltix_Mock_AbsentFolder__' } }
            )
            Invoke-RemoveOneDrive -SelectedItems $odAbsent
            $sumA = ($rec.GuiLogs | Select-Object -Last 1)

            # T8b: Locked Folder -> Explorer refresh via Restart-UltixExplorerSafe, RebootRequired & Failed=1
            $rec.GuiLogs.Clear(); $rec.ExpertEvents.Clear(); $rec.RebootReasons.Clear()
            $rec.KilledProcs.Clear(); $rec.ExplorerRestarts.Clear(); $rec.AclDirs.Clear()
            $odLocked = @(
                [PSCustomObject]@{ UIDisplayName = "Locked Folder"; ActionData = @{ Type = "Folder"; Path = $rec.LockedFolder } }
            )
            Invoke-RemoveOneDrive -SelectedItems $odLocked
            $sumB   = ($rec.GuiLogs | Select-Object -Last 1)
            $evSeqB = ($rec.ExpertEvents | ForEach-Object -Process { if ($_.Kind -eq "CMD") { "CMD" } else { "RES:$($_.ExitCode)" } }) -join ","

            return [PSCustomObject]@{
                T8aOk = ($sumA -match '\[SKIPPED\] OneDrive cleanup finished: 0 removed, 2 skipped, 0 failed\.')
                SumA  = $sumA.Trim()
                T8bOk = ($sumB -match '\[\!\] OneDrive cleanup finished: 0 removed, 0 skipped, 1 failed\.') -and
                        ($rec.KilledProcs -contains "explorer") -and
                        ($rec.ExplorerRestarts -contains "Z2_Bloatware") -and
                        ($rec.RebootReasons -contains "OneDrive Cleanup") -and
                        ($rec.AclDirs -contains $rec.LockedFolder) -and
                        ($evSeqB -eq "CMD,RES:1,CMD,RES:1")
                SumB  = "$($sumB.Trim()) | Ev=$evSeqB"
            }
        }
    $t8Obj = if ($isoT8.Output.Count -gt 0) { $isoT8.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T8a] Invoke-RemoveOneDrive: Get-UltixTaskResult stats on absent skipped items" `
        -Condition ((-not $isoT8.HadErrors) -and ($null -ne $t8Obj) -and $t8Obj.T8aOk) `
        -Detail $(if ($isoT8.HadErrors) { $isoT8.Errors -join "; " } elseif ($null -ne $t8Obj) { $t8Obj.SumA } else { "No result" })
    Assert-UltixTest -Name "[T8b] Invoke-RemoveOneDrive: locked folder restarts Explorer safely, flags reboot & pairs Expert log" `
        -Condition ((-not $isoT8.HadErrors) -and ($null -ne $t8Obj) -and $t8Obj.T8bOk) `
        -Detail $(if ($null -ne $t8Obj) { $t8Obj.SumB } else { "" })

    # --- T9: All 4 Grid Inspectors (Poisoned Scanner Pipeline, Guards & Execution Accounting) ---
    $isoT9 = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions ($z2HelperPreload + @("Show-AppxGrid", "Show-AppxProvGrid", "Show-CapsGrid", "Show-OptFeaturesGrid")) `
        -Variables @{ UltixSync = (Get-Z2MockSyncBag) } `
        -ScriptBlock {
            Set-StrictMode -Off
            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                RebootReasons = [System.Collections.Generic.List[string]]::new()
                OpOrder       = [System.Collections.Generic.List[string]]::new()
                RemovedCaps   = [System.Collections.Generic.List[string]]::new()
                DisabledFeats = [System.Collections.Generic.List[string]]::new()
                ModalData     = $null
                ModalSelector = $null
                PolluteNext   = $false
                MockAppx      = @()
                MockProv      = @()
                MockCaps      = @()
                MockOptFeats  = @()
            }
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "CORE") $null = $Module } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "Pending Changes")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value {
                param([string]$CommandText, [string]$Module = "CORE")
                $null = $CommandText, $Module
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value {
                param([AllowEmptyString()][string]$OutputText, [int]$ExitCode = 0, [string]$Module = "CORE")
                $null = $OutputText, $ExitCode, $Module
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $false
            } -Force
            Set-Item -Path "Function:\global:New-UltixRegKey" -Value {
                param([string]$Path, [string]$Module = "CORE", [switch]$EscalateAcl)
                $null = $Path, $Module, $EscalateAcl
            } -Force
            Set-Item -Path "Function:\global:Get-UltixInboxNicFodStatus" -Value {
                return [PSCustomObject]@{ InboxEthActive = $true; InboxWifiActive = $false }
            } -Force
            Set-Item -Path "Function:\global:Get-AppxPackage" -Value {
                [CmdletBinding()]
                param([switch]$AllUsers)
                $null = $AllUsers
                return @($rec.MockAppx)
            } -Force
            Set-Item -Path "Function:\global:Get-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @($rec.MockProv)
            } -Force
            Set-Item -Path "Function:\global:Get-WindowsCapability" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @($rec.MockCaps)
            } -Force
            Set-Item -Path "Function:\global:Get-WindowsOptionalFeature" -Value {
                [CmdletBinding()]
                param([switch]$Online)
                $null = $Online
                return @($rec.MockOptFeats)
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxProvisionedPackage" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$PackageName = "")
                $null = $Online
                [void]$rec.OpOrder.Add("PROV:$PackageName")
                if ($PackageName -match 'ProvFail') { throw [System.InvalidOperationException]::new("DISM 0x80070005") }
                if ($PackageName -match 'ProvStub') { throw [System.IO.FileNotFoundException]::new("DISM 0x80070002") }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Remove-AppxPackage" -Value {
                [CmdletBinding()]
                param([string]$Package = "", [switch]$AllUsers)
                $null = $AllUsers
                [void]$rec.OpOrder.Add("INST:$Package")
            } -Force
            Set-Item -Path "Function:\global:Remove-WindowsCapability" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$Name = "")
                $null = $Online
                [void]$rec.RemovedCaps.Add($Name)
                if ($Name -match 'VBSCRIPT') { throw [System.InvalidOperationException]::new("Mock cap fail") }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Disable-WindowsOptionalFeature" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$FeatureName = "", [switch]$Remove, [switch]$NoRestart)
                $null = $Online, $Remove, $NoRestart
                [void]$rec.DisabledFeats.Add($FeatureName)
                if ($FeatureName -eq "Feat.Fail")      { throw [System.InvalidOperationException]::new("CBS 0x800f081f") }
                if ($FeatureName -eq "Feat.DisableOk") { return [PSCustomObject]@{ RestartNeeded = $true } }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Enable-WindowsOptionalFeature" -Value {
                [CmdletBinding()]
                param([switch]$Online, [string]$FeatureName = "", [switch]$All, [switch]$NoRestart)
                $null = $Online, $All, $NoRestart
                if ($FeatureName -eq "Feat.PayloadGone") { throw [System.InvalidOperationException]::new("CBS 0x800f081f") }
                return [PSCustomObject]@{ RestartNeeded = $false }
            } -Force
            Set-Item -Path "Function:\global:Show-UltixGridModal" -Value {
                param(
                    [string]$Title = "",
                    [string]$Description = "",
                    [array]$Data = @(),
                    [array]$Columns = @(),
                    [string]$PrimaryButtonText = "",
                    [string]$SecondaryButtonText = ""
                )
                $null = $Title, $Description, $Columns, $PrimaryButtonText, $SecondaryButtonText
                $rec.ModalData = @($Data)
                if ($null -ne $rec.ModalSelector) {
                    return (& $rec.ModalSelector $rec.ModalData)
                }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $out = @(& $ScriptBlock @Arguments)
                if ($rec.PolluteNext) {
                    $rec.PolluteNext = $false
                    $out = @("stray pipeline string", $null, [PSCustomObject]@{ UnrelatedProp = 123 }) + $out
                }
                $ln = $null
                while ($UltixSync.Logs.TryDequeue([ref]$ln)) { [void]$rec.GuiLogs.Add($ln) }
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # T9a: Show-AppxGrid (whitelist + polluted output + Prov->Inst order + provHardFailed)
            $rec.PolluteNext = $true
            $rec.MockAppx = @(
                [PSCustomObject]@{ Name = "Microsoft.Windows.Search"; PackageFullName = "Microsoft.Windows.Search_1.0_x64__cw5n1h2txyewy"; PackageFamilyName = "Microsoft.Windows.Search_cw5n1h2txyewy"; IsFramework = $false; NonRemovable = $false; Status = "Ok" }
                [PSCustomObject]@{ Name = "Contoso.Clean";            PackageFullName = "Contoso.Clean_1.0_x64__abc";                       PackageFamilyName = "Contoso.Clean_abc";                       IsFramework = $false; NonRemovable = $false; Status = "Ok" }
                [PSCustomObject]@{ Name = "Contoso.ProvFail";         PackageFullName = "Contoso.ProvFail_1.0_x64__abc";                    PackageFamilyName = "Contoso.ProvFail_abc";                    IsFramework = $false; NonRemovable = $false; Status = "Ok" }
            )
            $rec.MockProv = @(
                [PSCustomObject]@{ DisplayName = "Contoso.Clean";    Version = "1.0"; PackageName = "Contoso.Clean_1.0_x64__abc" }
                [PSCustomObject]@{ DisplayName = "Contoso.ProvFail"; Version = "1.0"; PackageName = "Contoso.ProvFail_1.0_x64__abc" }
            )
            $rec.ModalSelector = { param($rows) return [PSCustomObject]@{ Action = "Primary"; Items = @($rows) } }
            Show-AppxGrid
            $appxSum = ($rec.GuiLogs | Select-Object -Last 1)
            $t9aOk   = ($rec.ModalData.Count -eq 2) -and
                       (@($rec.ModalData | Where-Object -FilterScript { $_.Name -eq "Microsoft.Windows.Search" }).Count -eq 0) -and
                       ($rec.OpOrder.Count -eq 4) -and
                       ($rec.OpOrder[0] -eq "PROV:Contoso.Clean_1.0_x64__abc") -and
                       ($rec.OpOrder[1] -eq "INST:Contoso.Clean_1.0_x64__abc") -and
                       ($appxSum -match '\[\!\] Selected Appx removal finished: 1 removed, 0 skipped, 1 failed\.')

            # T9b: Show-AppxProvGrid (whitelist + polluted output + Removed/StubMissing->Skipped)
            $rec.GuiLogs.Clear(); $rec.OpOrder.Clear()
            $rec.PolluteNext = $true
            $rec.MockProv = @(
                [PSCustomObject]@{ DisplayName = "Microsoft.WindowsStore"; Version = "1.0"; PackageName = "Microsoft.WindowsStore_1.0_x64__8wekyb3d8bbwe" }
                [PSCustomObject]@{ DisplayName = "Contoso.ProvOk";         Version = "1.0"; PackageName = "Contoso.ProvOk_1.0_x64__abc" }
                [PSCustomObject]@{ DisplayName = "Contoso.ProvStub";       Version = "1.0"; PackageName = "Contoso.ProvStub_1.0_x64__abc" }
            )
            $rec.ModalSelector = { param($rows) return [PSCustomObject]@{ Action = "Primary"; Items = @($rows) } }
            Show-AppxProvGrid
            $provSum = ($rec.GuiLogs | Select-Object -Last 1)
            $t9bOk   = ($rec.ModalData.Count -eq 2) -and
                       (@($rec.ModalData | Where-Object -FilterScript { $_.DisplayName -eq "Microsoft.WindowsStore" }).Count -eq 0) -and
                       ($provSum -match '\[OK\] Provisioned Appx removal finished: 1 removed, 1 skipped, 0 failed\.')

            # T9c: Show-CapsGrid (polluted output + LA57/ShellComponents/Language.Basic/active LAN locks + VBSCRIPT CAUTION + skip locked)
            $rec.GuiLogs.Clear(); $rec.RemovedCaps.Clear()
            $rec.PolluteNext = $true
            $rec.MockCaps = @(
                [PSCustomObject]@{ Name = "Windows.Kernel.LA57~~~~0.0.1.0";                       State = "Installed" }
                [PSCustomObject]@{ Name = "Windows.Client.ShellComponents~~~~0.0.1.0";            State = "Installed" }
                [PSCustomObject]@{ Name = "Language.Basic~~~en-US~0.0.1.0";                       State = "Installed" }
                [PSCustomObject]@{ Name = "Microsoft.Windows.Ethernet.Client.Intel.E1i68x64~~~~"; State = "Installed" }
                [PSCustomObject]@{ Name = "Microsoft.Windows.Wifi.Client.Intel.Netwbw02~~~~";     State = "Installed" }
                [PSCustomObject]@{ Name = "VBSCRIPT~~~~0.0.1.0";                                  State = "Installed" }
                [PSCustomObject]@{ Name = "App.StepsRecorder~~~~0.0.1.0";                         State = "Installed" }
            )
            $rec.ModalSelector = {
                param($rows)
                $pick = @($rows | Where-Object -FilterScript { $_.Name -match 'LA57|StepsRecorder|VBSCRIPT' })
                return [PSCustomObject]@{ Action = "Primary"; Items = $pick }
            }
            Show-CapsGrid
            $capsSum = ($rec.GuiLogs | Select-Object -Last 1)
            $byCap   = @{}
            foreach ($r in $rec.ModalData) { $byCap[$r.Name] = $r }
            $capsLocksOk = ($rec.ModalData.Count -eq 7) -and
                           $byCap["Windows.Kernel.LA57~~~~0.0.1.0"].IsLocked -and
                           $byCap["Windows.Client.ShellComponents~~~~0.0.1.0"].IsLocked -and
                           $byCap["Language.Basic~~~en-US~0.0.1.0"].IsLocked -and
                           $byCap["Microsoft.Windows.Ethernet.Client.Intel.E1i68x64~~~~"].IsLocked -and
                           (-not $byCap["Microsoft.Windows.Wifi.Client.Intel.Netwbw02~~~~"].IsLocked) -and
                           (-not $byCap["VBSCRIPT~~~~0.0.1.0"].IsLocked) -and
                           ($byCap["VBSCRIPT~~~~0.0.1.0"].State -match '\[CAUTION:')
            $t9cOk = $capsLocksOk -and
                     ($rec.RemovedCaps -notcontains "Windows.Kernel.LA57~~~~0.0.1.0") -and
                     ($capsSum -match '\[\!\] Capability removal finished: 1 removed, 1 skipped, 1 failed\.')

            # T9d: Show-OptFeaturesGrid (Primary Disable + Secondary Enable + NetFx4/Defender locks + ASPNET45 unlocked + PayloadRemoved)
            $rec.GuiLogs.Clear(); $rec.RebootReasons.Clear(); $rec.DisabledFeats.Clear()
            $rec.PolluteNext = $true
            $rec.MockOptFeats = @(
                [PSCustomObject]@{ FeatureName = "NetFx4-AdvSrvs";                       State = "Enabled" }
                [PSCustomObject]@{ FeatureName = "Windows-Defender-Default-Definitions"; State = "Enabled" }
                [PSCustomObject]@{ FeatureName = "NetFx4Extended-ASPNET45";              State = "Disabled" }
                [PSCustomObject]@{ FeatureName = "Feat.Pending";                         State = "EnablePending" }
                [PSCustomObject]@{ FeatureName = "Feat.Already";                         State = "Disabled" }
                [PSCustomObject]@{ FeatureName = "Feat.DisableOk";                       State = "Enabled" }
                [PSCustomObject]@{ FeatureName = "Feat.Fail";                            State = "Enabled" }
                [PSCustomObject]@{ FeatureName = "Feat.PayloadGone";                     State = "DisabledWithPayloadRemoved" }
            )
            $rec.ModalSelector = {
                param($rows)
                $pick = @($rows | Where-Object -FilterScript { $_.FeatureName -in @("NetFx4-AdvSrvs", "Feat.Pending", "Feat.Already", "Feat.DisableOk", "Feat.Fail") })
                return [PSCustomObject]@{ Action = "Primary"; Items = $pick }
            }
            Show-OptFeaturesGrid
            $optDisSum = ($rec.GuiLogs | Select-Object -Last 1)
            $byOpt     = @{}
            foreach ($r in $rec.ModalData) { $byOpt[$r.FeatureName] = $r }
            $optLocksOk = ($rec.ModalData.Count -eq 8) -and
                          $byOpt["NetFx4-AdvSrvs"].IsLocked -and
                          $byOpt["Windows-Defender-Default-Definitions"].IsLocked -and
                          (-not $byOpt["NetFx4Extended-ASPNET45"].IsLocked) -and
                          ($byOpt["Feat.Pending"].State -match '\[REBOOT PENDING\]') -and
                          ($rec.DisabledFeats -notcontains "NetFx4-AdvSrvs")
            $t9dPrimaryOk = $optLocksOk -and
                            ($rec.RebootReasons -contains "Optional Features") -and
                            ($optDisSum -match '\[\!\] Optional Features processing finished: 1 disabled, 3 skipped, 1 failed\.')

            # Secondary (Enable): already enabled -> Skipped, ASPNET45 -> Enabled, PayloadGone (0x800f081f) -> Failed + payload diagnostic
            $rec.GuiLogs.Clear()
            $rec.ModalSelector = {
                param($rows)
                $pick = @($rows | Where-Object -FilterScript { $_.FeatureName -in @("Feat.DisableOk", "NetFx4Extended-ASPNET45", "Feat.PayloadGone") })
                return [PSCustomObject]@{ Action = "Secondary"; Items = $pick }
            }
            Show-OptFeaturesGrid
            $optEnSum    = ($rec.GuiLogs | Select-Object -Last 1)
            $payloadLog  = (@($rec.GuiLogs | Where-Object -FilterScript { $_ -match 'payload removed \(requires Windows Update or local WIM -Source\)' }).Count -eq 1)
            $t9dSecondOk = $payloadLog -and ($optEnSum -match '\[\!\] Optional Features processing finished: 1 enabled, 1 skipped, 1 failed\.')

            return [PSCustomObject]@{
                T9aOk = $t9aOk; AppxSum = $appxSum.Trim()
                T9bOk = $t9bOk; ProvSum = $provSum.Trim()
                T9cOk = $t9cOk; CapsSum = $capsSum.Trim()
                T9dOk = ($t9dPrimaryOk -and $t9dSecondOk); OptSum = "$($optDisSum.Trim()) | $($optEnSum.Trim())"
            }
        }
    $t9Obj = if ($isoT9.Output.Count -gt 0) { $isoT9.Output[-1] } else { $null }
    Assert-UltixTest -Name "[T9a] Show-AppxGrid: filters PackageFullName, applies whitelist, runs Prov->Inst & accounts provHardFailed" `
        -Condition ((-not $isoT9.HadErrors) -and ($null -ne $t9Obj) -and $t9Obj.T9aOk) `
        -Detail $(if ($isoT9.HadErrors) { $isoT9.Errors -join "; " } elseif ($null -ne $t9Obj) { $t9Obj.AppxSum } else { "No result" })
    Assert-UltixTest -Name "[T9b] Show-AppxProvGrid: filters PackageName, applies whitelist & accounts Removed/StubMissing" `
        -Condition ((-not $isoT9.HadErrors) -and ($null -ne $t9Obj) -and $t9Obj.T9bOk) `
        -Detail $(if ($null -ne $t9Obj) { $t9Obj.ProvSum } else { "" })
    Assert-UltixTest -Name "[T9c] Show-CapsGrid: filters Name, locks LA57/Shell/BaseLang/active LAN, flags VBSCRIPT & skips locked" `
        -Condition ((-not $isoT9.HadErrors) -and ($null -ne $t9Obj) -and $t9Obj.T9cOk) `
        -Detail $(if ($null -ne $t9Obj) { $t9Obj.CapsSum } else { "" })
    Assert-UltixTest -Name "[T9d] Show-OptFeaturesGrid: filters FeatureName, locks NetFx4/Defender, unlocks ASPNET45, handles Disable+Enable" `
        -Condition ((-not $isoT9.HadErrors) -and ($null -ne $t9Obj) -and $t9Obj.T9dOk) `
        -Detail $(if ($null -ne $t9Obj) { $t9Obj.OptSum } else { "" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 05_Z2_Bloatware" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
