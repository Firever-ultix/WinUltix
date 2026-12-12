# ULTIX_SUITE_TIER: Live
# ==========================================
# SUITE 99: LIVE READ-ONLY OS PROBES (TIER 3 - OPT-IN)
# Scope : Full 15-module production stack (Core + Z1..Z7D) on live Windows
# Mode  : 100% Read-Only | Zero Mocks | Zero Registry/File/SCM/BCD/NIC/Timer Mutations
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

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.ServiceProcess

Initialize-UltixTestSuite -Name "99_LiveReadOnly" -Tier "Live" -FailFast:$FailFast

function Test-UltixAccessDeniedError {
    param([Parameter(Mandatory=$true)]$ErrorRecord)
    $ex = $ErrorRecord.Exception
    while ($null -ne $ex) {
        if ($ex -is [System.UnauthorizedAccessException] -or $ex -is [System.Security.SecurityException]) {
            return $true
        }
        if (-not [string]::IsNullOrWhiteSpace($ex.Message) -and $ex.Message -match "(?i)access\s+is\s+denied|unauthorized|privilege|not\s+held") {
            return $true
        }
        $ex = $ex.InnerException
    }
    return $false
}

function Test-UltixAuditContract {
    param(
        [AllowEmptyCollection()][array]$Items,
        [int]$MinCount = 0,
        [string]$BoolProperty = "IsDetected"
    )
    $arr = @(if ($null -ne $Items) { $Items })
    if ($arr.Count -lt $MinCount) { return $false }
    foreach ($it in $arr) {
        if ($null -eq $it) { return $false }
        if ($null -eq $it.PSObject.Properties["UIDisplayName"] -or [string]::IsNullOrWhiteSpace([string]$it.UIDisplayName)) { return $false }
        if ($null -eq $it.PSObject.Properties[$BoolProperty] -or ($it.$BoolProperty -isnot [bool])) { return $false }
        if ($null -eq $it.PSObject.Properties["ActionData"] -or $null -eq $it.ActionData) { return $false }
    }
    return $true
}

try {
    $root       = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $mainScript = Join-Path -Path $root -ChildPath "src\WinUltix.ps1"
    $modulesDir = Join-Path -Path $root -ChildPath "src\Modules"

    $winId   = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = $false
    try {
        $principal = New-Object System.Security.Principal.WindowsPrincipal($winId)
        $isAdmin   = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } finally {
        if ($null -ne $winId) { $winId.Dispose() }
    }

    # ------------------------------------------
    # 0. FULL 15-MODULE PRODUCTION STACK BOOT (MANIFEST ORDER)
    # ------------------------------------------
    $manifestMods = @(Get-UltixManifestModules -MainScriptPath $mainScript)
    Assert-UltixTest -Name "[Boot 0a] WinUltix.ps1 manifest resolves all 15 production modules" `
        -Condition ($manifestMods.Count -eq 15) `
        -Detail "Count=$($manifestMods.Count), IsAdmin=$isAdmin"

    # Production WinUltix modules run under default PS 5.1 variable semantics (StrictMode Off)
    Set-StrictMode -Off

    $mainRaw           = [System.IO.File]::ReadAllText($mainScript, [System.Text.UTF8Encoding]::new($false))
    $verMatch          = [regex]::Match($mainRaw, '\$Global:AppVersion\s*=\s*["'']([^"'']+)["'']')
    $Global:AppVersion = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { "v0.0" }
    $script:ScriptDir  = Join-Path -Path $root -ChildPath "src"

    $loadedCount = 0
    $loadFailed  = [System.Collections.Generic.List[string]]::new()
    foreach ($modFile in $manifestMods) {
        $modPath = Join-Path -Path $modulesDir -ChildPath $modFile
        try {
            . $modPath
            $loadedCount++
        } catch {
            [void]$loadFailed.Add("${modFile}: $($_.Exception.Message)")
        }
    }

    Assert-UltixTest -Name "[Boot 0b] All 15 production modules dot-sourced cleanly in manifest order (Core -> Z1..Z6 -> Z7A/D/B/C/Hw -> Profiles)" `
        -Condition (($loadedCount -eq 15) -and ($loadFailed.Count -eq 0)) `
        -Detail $(if ($loadFailed.Count -eq 0) { "Loaded=$loadedCount/15, AppVersion=$($Global:AppVersion), IsAdmin=$isAdmin" } else { $loadFailed -join " ; " })

    if ($loadedCount -lt 15) {
        throw [System.OperationCanceledException]::new("Cannot run live read-only probes with incomplete module stack.")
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
    Assert-UltixTest -Name "[Boot 0c] All 14 [WinUltix.*] C# P/Invoke runtime types loaded with zero type conflicts" `
        -Condition ($missingTypes.Count -eq 0) `
        -Detail $(if ($missingTypes.Count -eq 0) { "14/14 loaded" } else { "Missing: $($missingTypes -join ', ')" })

    # ------------------------------------------
    # 1. CORE_RUNTIME & CORE_ENGINE (LIVE NATIVE P/INVOKE + OS HELPERS)
    # ------------------------------------------
    $ramKB   = [WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()
    $ramText = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0} KB (~{1:F1} GB)", $ramKB, ($ramKB / 1048576.0))
    Assert-UltixTest -Name "[Core 1a] [WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB() returns positive physical RAM" `
        -Condition (($ramKB -is [int]) -and ($ramKB -gt 0)) `
        -Detail $ramText

    $sysDrive  = if (-not [string]::IsNullOrWhiteSpace($env:SystemDrive)) { $env:SystemDrive.TrimEnd("\") } else { [System.IO.Path]::GetPathRoot($env:SystemRoot).TrimEnd("\") }
    $dirtyCode = [WinUltix.NativeMethods]::IsVolumeDirty($sysDrive)
    Assert-UltixTest -Name "[Core 1b] [WinUltix.NativeMethods]::IsVolumeDirty($sysDrive) returns valid code (-1/0/1) without throwing" `
        -Condition ($dirtyCode -in @(-1, 0, 1)) `
        -Detail "Drive=$sysDrive, DirtyCode=$dirtyCode, IsAdmin=$isAdmin"

    $ramSummary = [WinUltix.SmbiosRamInfo]::GetRamSummary([uint64]$ramKB)
    Assert-UltixTest -Name "[Core 1c] [WinUltix.SmbiosRamInfo]::GetRamSummary() returns valid RAM summary or VM fallback" `
        -Condition ((-not [string]::IsNullOrWhiteSpace($ramSummary)) -and ($ramSummary -match '\d+(?:\.\d+)?\s*GB')) `
        -Detail $ramSummary

    $nativeCores  = @([WinUltix.CpuTopology]::GetProcessorCores())
    $nativeCaches = @([WinUltix.CpuTopology]::GetL3Caches())
    $coresValid   = ($nativeCores.Count -ge 1) -and (@($nativeCores | Where-Object { $_.Mask -eq 0 }).Count -eq 0)
    $cachesValid  = ($null -ne $nativeCaches) -and (@($nativeCaches | Where-Object { $_.SizeBytes -eq 0 -or $_.Mask -eq 0 }).Count -eq 0)
    [int64]$allMask = 0
    foreach ($c in $nativeCores) { $allMask = $allMask -bor [int64]$c.Mask }
    $tailMask    = [WinUltix.CpuTopology]::GetTailThreadsMask($allMask, 4)
    $tailMaskOk  = ($tailMask -ne 0) -and (($tailMask -band $allMask) -eq $tailMask)
    Assert-UltixTest -Name "[Core 1d] [WinUltix.CpuTopology] GetProcessorCores, GetL3Caches & GetTailThreadsMask return valid topology" `
        -Condition ($coresValid -and $cachesValid -and $tailMaskOk) `
        -Detail ("Cores={0}, L3Domains={1}, TailMask=0x{2:X}" -f $nativeCores.Count, $nativeCaches.Count, $tailMask)

    $timerData = @([WinUltix.NtDll]::GetTimerData())
    $dpcCounts = @([WinUltix.NtDll]::GetProcessorDpcCounts())
    $ntTimerOk = ($timerData.Count -eq 3) -and ($timerData[0] -gt 0) -and ($timerData[1] -gt 0) -and ($timerData[2] -gt 0) -and ($timerData[0] -ge $timerData[1])
    $ntDpcOk   = ($dpcCounts.Count -ge 1)
    $ntDetail  = if ($timerData.Count -eq 3) {
        "Max={0}, Min={1}, Cur={2} (100ns), DpcLPs={3}" -f $timerData[0], $timerData[1], $timerData[2], $dpcCounts.Count
    } else {
        "TimerDataCount=$($timerData.Count), DpcLPs=$($dpcCounts.Count)"
    }
    Assert-UltixTest -Name "[Core 1e] [WinUltix.NtDll] GetTimerData (Max/Min/Cur > 0) & GetProcessorDpcCounts (Count >= 1)" `
        -Condition ($ntTimerOk -and $ntDpcOk) `
        -Detail $ntDetail

    $profiles   = @(Get-UltixUserProfiles)
    $profilesOk = ($profiles.Count -ge 1) -and (@($profiles | Where-Object {
        [string]::IsNullOrWhiteSpace($_.UserName) -or [string]::IsNullOrWhiteSpace($_.LocalPath) -or [string]::IsNullOrWhiteSpace($_.HiveRoot) -or ($_.IsHiveLoaded -isnot [bool])
    }).Count -eq 0)
    Assert-UltixTest -Name "[Core 1f] Get-UltixUserProfiles discovers active local Windows profile(s)" `
        -Condition $profilesOk `
        -Detail "Profiles=$($profiles.Count)"

    $activeNics = @(Get-UltixActiveNetworkAdapters)
    $nicsOk     = (@($activeNics | Where-Object {
        ($_.InterfaceIndex -le 0) -or [string]::IsNullOrWhiteSpace($_.InterfaceGuid) -or [string]::IsNullOrWhiteSpace($_.ProviderName) -or ($_.IsDohActive -isnot [bool])
    }).Count -eq 0)
    Assert-UltixTest -Name "[Core 1g] Get-UltixActiveNetworkAdapters completes cleanly with valid adapter contract" `
        -Condition $nicsOk `
        -Detail "RoutedAdapters=$($activeNics.Count)"

    $dnsCatalog   = Get-UltixDnsCatalog
    $dnsCatalogOk = ($dnsCatalog.Count -eq 17) -and $dnsCatalog.Contains("Quad9 (9.9.9.9)") -and
                    $dnsCatalog.Contains("Cloudflare (1.1.1.1)") -and $dnsCatalog.Contains("Default (DHCP)")
    Assert-UltixTest -Name "[Core 1h] Get-UltixDnsCatalog returns complete 17-entry DoH + DHCP catalog" `
        -Condition $dnsCatalogOk `
        -Detail "Entries=$($dnsCatalog.Count)"

    $cppcGuids = @(
        "36687f9e-e3a5-4dbf-b1dc-15eb381c6863",
        "4b92d758-5a24-4851-a470-815d78aee119",
        "7b224883-b3cc-4d79-819f-8374152cbe7c"
    )
    $acVals = [System.Collections.Generic.List[string]]::new()
    $acOk   = $true
    foreach ($g in $cppcGuids) {
        $v = Get-UltixPowerAcIndex -SettingGuid $g -SubGroupGuid "SUB_PROCESSOR" -IncludeHidden
        if ($null -ne $v) {
            if (($v -isnot [int]) -or ($v -lt 0) -or ($v -gt 100)) { $acOk = $false }
            [void]$acVals.Add([string]$v)
        } else {
            [void]$acVals.Add("null")
        }
    }
    Assert-UltixTest -Name "[Core 1i] Get-UltixPowerAcIndex queries CPPC GUIDs (EPP/Demote/Promote) cleanly" `
        -Condition $acOk `
        -Detail ("AC=[{0}]" -f ($acVals -join ", "))

    $testsDir  = Join-Path -Path $root -ChildPath "tests"
    $testsSize = Get-UltixFastSize -TargetPaths @($testsDir)
    Assert-UltixTest -Name "[Core 1j] Get-UltixFastSize computes positive byte footprint on tests directory" `
        -Condition (($testsSize -is [int64]) -and ($testsSize -gt 0)) `
        -Detail ("{0} bytes" -f $testsSize)

    $expBefore     = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
    $expPidsBefore = @()
    try {
        $expPidsBefore = @($expBefore | ForEach-Object { $_.Id } | Sort-Object)
    } finally {
        foreach ($ep in $expBefore) { if ($null -ne $ep) { $ep.Dispose() } }
    }
    if ($expPidsBefore.Count -gt 0) {
        Restart-UltixExplorerSafe -Module "LIVE_TEST"
        $expAfter     = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
        $expPidsAfter = @()
        try {
            $expPidsAfter = @($expAfter | ForEach-Object { $_.Id } | Sort-Object)
        } finally {
            foreach ($ep in $expAfter) { if ($null -ne $ep) { $ep.Dispose() } }
        }
        Assert-UltixTest -Name "[Core 1k] Restart-UltixExplorerSafe executes verified read-only no-op while explorer.exe is running" `
            -Condition (($expPidsBefore -join ",") -eq ($expPidsAfter -join ",")) `
            -Detail ("ExplorerPIDs=[{0}]" -f ($expPidsAfter -join ","))
    } else {
        Skip-UltixTest -Name "[Core 1k] Restart-UltixExplorerSafe no-op probe" -Reason "explorer.exe is not running in this session (skipping to avoid launching shell)"
    }

    # ------------------------------------------
    # 2. Z1_CLEANUP (LIVE READ-ONLY DISK & REGISTRY SCANNERS)
    # ------------------------------------------
    $cleanWu   = @(Get-CleanupState -Category "WU")
    $cleanEv   = @(Get-CleanupState -Category "EventLogs")
    $cleanTemp = @(Get-CleanupState -Category "Temp")
    $cleanOk   = (Test-UltixAuditContract -Items $cleanWu -MinCount 4) -and
                 (Test-UltixAuditContract -Items $cleanEv -MinCount 1) -and
                 (Test-UltixAuditContract -Items $cleanTemp -MinCount 4)
    Assert-UltixTest -Name "[Z1 2a] Get-CleanupState (WU, EventLogs, Temp) returns valid read-only contracts" `
        -Condition $cleanOk `
        -Detail "WU=$($cleanWu.Count), EventLogs=$($cleanEv.Count), Temp=$($cleanTemp.Count)"

    $ghostSvcs = @(Get-GhostServicesState)
    $ghostOk   = (@($ghostSvcs | Where-Object {
        [string]::IsNullOrWhiteSpace($_.Name) -or [string]::IsNullOrWhiteSpace($_.Path) -or
        [string]::IsNullOrWhiteSpace($_.UIDisplayName) -or ($_.IsDetected -ne $true)
    }).Count -eq 0)
    Assert-UltixTest -Name "[Z1 2b] Get-GhostServicesState enumerates HKLM Services cleanly without unhandled deny-read errors" `
        -Condition $ghostOk `
        -Detail "GhostsFound=$($ghostSvcs.Count), IsAdmin=$isAdmin"

    $regOrphans = @(Get-RegistryOrphans_Worker)
    $orphanOk   = (@($regOrphans | Where-Object {
        [string]::IsNullOrWhiteSpace($_.Category) -or [string]::IsNullOrWhiteSpace($_.RegPath) -or
        [string]::IsNullOrWhiteSpace($_.MissingPath) -or ($_.EntryType -notin @("Value", "SubKey")) -or ($_.IsDetected -ne $true)
    }).Count -eq 0)
    Assert-UltixTest -Name "[Z1 2c] Get-RegistryOrphans_Worker scans all 6 orphan categories cleanly" `
        -Condition $orphanOk `
        -Detail "OrphansFound=$($regOrphans.Count)"

    # ------------------------------------------
    # 3. Z2_BLOATWARE (FAST ZERO-DISM READ-ONLY SCANNERS)
    # ------------------------------------------
    $appxRegex   = Get-UltixProtectedAppxRegex
    $appxRegexOk = $false
    try {
        $rxObj       = [regex]::new($appxRegex)
        $appxRegexOk = $rxObj.IsMatch("Microsoft.WindowsStore") -and $rxObj.IsMatch("Microsoft.GamingServices") -and (-not $rxObj.IsMatch("Microsoft.BingNews"))
    } catch {
        $appxRegexOk = $false
    }
    Assert-UltixTest -Name "[Z2 3a] Get-UltixProtectedAppxRegex compiles and protects core Shell/Store/Gaming packages" `
        -Condition $appxRegexOk

    $odState = @(Get-OneDriveState)
    $odOk    = (Test-UltixAuditContract -Items $odState -MinCount 5) -and
               (@($odState | Where-Object { $_.ActionData.Type -eq "Core" }).Count -eq 1)
    Assert-UltixTest -Name "[Z2 3b] Get-OneDriveState audits Core, multi-profile registry & folders without DISM" `
        -Condition $odOk `
        -Detail "Entries=$($odState.Count)"

    $nicFod    = Get-UltixInboxNicFodStatus
    $nicFodOk  = ($null -ne $nicFod) -and ($nicFod.InboxWifiActive -is [bool]) -and ($nicFod.InboxEthActive -is [bool])
    $nicFodDet = if ($null -ne $nicFod) { "InboxWifi=$($nicFod.InboxWifiActive), InboxEth=$($nicFod.InboxEthActive)" } else { "null" }
    Assert-UltixTest -Name "[Z2 3c] Get-UltixInboxNicFodStatus inspects Net class inbox drivers via native Registry + PnpTree" `
        -Condition $nicFodOk `
        -Detail $nicFodDet

    Skip-UltixTest -Name "[Z2 3d] Get-BloatwareState / Get-CapabilitiesState / Get-CapabilityStubState / Get-GarbageCollectorState" `
        -Reason "Excluded by Zero-DISM / Zero-Mutation policy (invoke DISM -Online queries and/or Unlock-UltixTrustedInstaller)"

    # ------------------------------------------
    # 4. Z3_REGISTRY & Z5_UTILITIES (LIVE REGISTRY & POLICY AUDITORS)
    # ------------------------------------------
    $z3Auditors = [ordered]@{
        "Get-RegState_Taskbar"    = 26
        "Get-RegState_Explorer"   = 11
        "Get-RegState_Annoyances" = 6
        "Get-RegState_Mouse"      = 3
        "Get-RegState_Gaming"     = 17
    }
    $z3Bad    = [System.Collections.Generic.List[string]]::new()
    $z3Totals = [System.Collections.Generic.List[string]]::new()
    foreach ($kvp in $z3Auditors.GetEnumerator()) {
        $res = @(& $kvp.Key)
        [void]$z3Totals.Add("$($kvp.Key)=$($res.Count)")
        if (-not (Test-UltixAuditContract -Items $res -MinCount $kvp.Value)) {
            [void]$z3Bad.Add("$($kvp.Key) (Count=$($res.Count), Expected>=$($kvp.Value))")
        }
    }
    Assert-UltixTest -Name "[Z3 4a] All 5 Z3_Registry Get-RegState_* auditors return valid live rule sets (63 rules)" `
        -Condition ($z3Bad.Count -eq 0) `
        -Detail $(if ($z3Bad.Count -eq 0) { $z3Totals -join ", " } else { $z3Bad -join " ; " })

    $pwrDisp = @(Get-PowerDisplayState)
    $pwrOk   = (Test-UltixAuditContract -Items $pwrDisp -MinCount 7) -and ($pwrDisp.Count -eq 7)
    Assert-UltixTest -Name "[Z3 4b] Get-PowerDisplayState audits all 7 Power & Display rules live" `
        -Condition $pwrOk `
        -Detail "Rules=$($pwrDisp.Count)"

    $smState = @(Get-StartMenuState)
    $smOk    = ($smState.Count -eq 1) -and (Test-UltixAuditContract -Items $smState -MinCount 1) -and ($smState[0].ActionData.Type -eq "StartMenuReset")
    $smDet   = if ($smState.Count -ge 1) { "IsDetected=$($smState[0].IsDetected)" } else { "Count=0" }
    Assert-UltixTest -Name "[Z3 4c] Get-StartMenuState inspects start2.bin & AllAppsViewMode without mutating shell" `
        -Condition $smOk `
        -Detail $smDet

    $privRes = @(Get-RegState_Privacy)
    $bootRes = @(Get-RegState_SystemBoot)
    $usbSec  = @(Get-UsbSecurityState)
    $srpRes  = @(Get-RegState_SRP)
    $z5Ok    = (Test-UltixAuditContract -Items $privRes -MinCount 50) -and
               (Test-UltixAuditContract -Items $bootRes -MinCount 9) -and
               (Test-UltixAuditContract -Items $usbSec -MinCount 4) -and ($usbSec.Count -eq 4) -and
               (Test-UltixAuditContract -Items $srpRes -MinCount 5)
    Assert-UltixTest -Name "[Z5 4d] Z5_Utilities auditors (Privacy/AppPrivacy, SystemBoot, UsbSecurity, SRP) return valid live contracts" `
        -Condition $z5Ok `
        -Detail "Privacy=$($privRes.Count), Boot=$($bootRes.Count), UsbGuard=$($usbSec.Count), SRP=$($srpRes.Count)"

    # ------------------------------------------
    # 5. Z4_SERVICES (LIVE SERVICES, TASKS & STARTUP SCANNERS)
    # ------------------------------------------
    $svcLight  = @(Get-ServicesState_Light)
    $svcHeavy  = @(Get-ServicesState_Heavy)
    $svcProfOk = ($svcLight.Count -eq 12) -and (Test-UltixAuditContract -Items $svcLight -MinCount 12) -and
                 ($svcHeavy.Count -eq 60) -and (Test-UltixAuditContract -Items $svcHeavy -MinCount 60)
    Assert-UltixTest -Name "[Z4 5a] Get-ServicesState_Light (12) & Get-ServicesState_Heavy (60) audit SCM registry cleanly" `
        -Condition $svcProfOk `
        -Detail "Light=$($svcLight.Count), Heavy=$($svcHeavy.Count)"

    $telTasks  = @(Get-TelemetryTasksState)
    $telTaskOk = ($telTasks.Count -eq 8) -and (Test-UltixAuditContract -Items $telTasks -MinCount 8)
    Assert-UltixTest -Name "[Z4 5b] Get-TelemetryTasksState audits all 8 telemetry task branches cleanly" `
        -Condition $telTaskOk `
        -Detail "Branches=$($telTasks.Count)"

    $sampleTask = Get-ScheduledTask -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $sampleTask) {
        $writableRes = Test-UltixTaskAdminWritable -TaskPath $sampleTask.TaskPath -TaskName $sampleTask.TaskName
        Assert-UltixTest -Name "[Z4 5c] Test-UltixTaskAdminWritable evaluates live TaskCache SD DACL cleanly" `
            -Condition ($writableRes -is [bool]) `
            -Detail "Task=$($sampleTask.TaskPath)$($sampleTask.TaskName), AdminWritable=$writableRes, IsAdmin=$isAdmin"
    } else {
        Skip-UltixTest -Name "[Z4 5c] Test-UltixTaskAdminWritable live DACL probe" -Reason "Get-ScheduledTask returned no visible tasks in this session"
    }

    $startupRows = @(Get-StartupState_Worker)
    $startupOk   = (@($startupRows | Where-Object {
        [string]::IsNullOrWhiteSpace($_.Name) -or [string]::IsNullOrWhiteSpace($_.Location) -or
        [string]::IsNullOrWhiteSpace($_.State) -or ($_.Type -notin @("Registry", "File"))
    }).Count -eq 0)
    Assert-UltixTest -Name "[Z4 5d] Get-StartupState_Worker enumerates Run/RunOnce/GPO/StartupApproved across loaded hives" `
        -Condition $startupOk `
        -Detail "Entries=$($startupRows.Count)"

    $svcTable   = @(Get-SystemServicesTable_Worker)
    $hasCritSvc = (@($svcTable | Where-Object { $_.Name -ieq "RpcSs" -and $_.IsLocked -eq $true }).Count -ge 1)
    $svcTableOk = ($svcTable.Count -ge 10) -and $hasCritSvc
    Assert-UltixTest -Name "[Z4 5e] Get-SystemServicesTable_Worker returns live SCM table with critical OS services locked" `
        -Condition $svcTableOk `
        -Detail "Services=$($svcTable.Count), RpcSsLocked=$hasCritSvc"

    # ------------------------------------------
    # 6. Z6_INTEGRITY (METADATA CHECK ONLY - ZERO DISM / SFC / MUTATION)
    # ------------------------------------------
    $z6LoadedOk = ($null -ne (Get-Command -Name "Get-WinSxSState" -CommandType Function -ErrorAction SilentlyContinue)) -and
                  ($null -ne (Get-Command -Name "Invoke-SystemHealthAudit" -CommandType Function -ErrorAction SilentlyContinue)) -and
                  ($null -ne (Get-Command -Name "Unlock-UltixProtectedDoSvc" -CommandType Function -ErrorAction SilentlyContinue))
    Assert-UltixTest -Name "[Z6 6a] Z6_Integrity functions loaded cleanly in session (zero external servicing calls executed)" `
        -Condition $z6LoadedOk

    Skip-UltixTest -Name "[Z6 6b] Z6_Integrity live runtime probes" `
        -Reason "No lightweight non-DISM/non-mutating synchronous probe exists in Z6_Integrity (Get-WinSxSState & Invoke-SystemHealthAudit invoke Unlock-UltixTrustedInstaller + DISM /Online)"

    # ------------------------------------------
    # 7. Z7 HARDWARE FAMILY (Z7_HARDWARE, Z7B_DIAGNOSTICS, Z7C_BUSNETWORK, Z7D_USBCLASSIFIER)
    # ------------------------------------------
    $physMasks = @(Get-UltixPhysicalCoreMasks)
    $cpuTopo   = Get-CPUTopologyProfile
    $topoOk    = ($physMasks.Count -ge 1) -and (@($physMasks | Where-Object { $_ -eq 0 }).Count -eq 0) -and
                 ($null -ne $cpuTopo) -and ($cpuTopo.IsSupported -is [bool]) -and ($cpuTopo.SmtEnabled -is [bool]) -and
                 (-not [string]::IsNullOrWhiteSpace($cpuTopo.Label)) -and (-not [string]::IsNullOrWhiteSpace($cpuTopo.CoreDesc))
    $topoDet   = if ($null -ne $cpuTopo) { "PhysCores=$($physMasks.Count), Profile=$($cpuTopo.Label), SMT=$($cpuTopo.SmtEnabled)" } else { "null" }
    Assert-UltixTest -Name "[Z7 7a] Get-UltixPhysicalCoreMasks & Get-CPUTopologyProfile resolve live CPU topology" `
        -Condition $topoOk `
        -Detail $topoDet

    $affState = @(Get-HardwareState_Affinity)
    $affOk    = (Test-UltixAuditContract -Items $affState -MinCount 1) -and
                (@($affState | Where-Object { [string]::IsNullOrWhiteSpace($_.ActionData.ExeName) }).Count -eq 0)
    Assert-UltixTest -Name "[Z7 7b] Get-HardwareState_Affinity enumerates live processes & roster cleanly" `
        -Condition $affOk `
        -Detail "Entries=$($affState.Count)"

    $cppcState = @(Get-HardwareState_CPPC)
    $cppcKeys  = @($cppcState | ForEach-Object { [string]$_.ActionData.KeyId })
    $cppcOk    = ($cppcState.Count -eq 3) -and (Test-UltixAuditContract -Items $cppcState -MinCount 3) -and
                 ($cppcKeys -contains "EPP") -and ($cppcKeys -contains "Demote") -and ($cppcKeys -contains "Promote")
    Assert-UltixTest -Name "[Z7 7c] Get-HardwareState_CPPC audits all 3 CPPC rules (EPP, Demote, Promote)" `
        -Condition $cppcOk `
        -Detail ("Keys=[{0}]" -f ($cppcKeys -join ", "))

    if ($isAdmin) {
        $bcdFlags = Get-UltixBcdTimerFlags
        $bcdOk    = ($null -ne $bcdFlags) -and ($bcdFlags.EnumOk -eq $true) -and ($null -ne $bcdFlags.Present) -and
                    ($bcdFlags.DisableDynamicTick -is [bool]) -and ($bcdFlags.UsePlatformClock -is [bool])
        $bcdDet   = if ($null -ne $bcdFlags) { "EnumOk=$($bcdFlags.EnumOk), DynTickOff=$($bcdFlags.DisableDynamicTick), PlatClock=$($bcdFlags.UsePlatformClock)" } else { "null" }
        Assert-UltixTest -Name "[Z7 7d] Get-UltixBcdTimerFlags parses live BCD {current} store (Elevated)" `
            -Condition $bcdOk `
            -Detail $bcdDet
    } else {
        Skip-UltixTest -Name "[Z7 7d] Get-UltixBcdTimerFlags live BCD store probe" `
            -Reason "Requires Administrator elevation (bcdedit.exe /enum {current} returns Access Denied when non-Admin)"
    }

    $timerState = @(Get-HardwareState_Timer)
    $timerRes   = Get-CurrentTimerResolution
    $timerStOk  = ($timerState.Count -ge 3) -and (Test-UltixAuditContract -Items $timerState -MinCount 3 -BoolProperty "IsOptimized")
    $timerResOk = ($null -ne $timerRes) -and ($timerRes.DefaultMs -gt 0) -and ($timerRes.LimitMs -gt 0) -and ($timerRes.CurrentMs -gt 0) -and ($timerRes.DefaultMs -ge $timerRes.LimitMs)
    $timerDet   = if ($null -ne $timerRes) { "Rules=$($timerState.Count), Cur=$($timerRes.CurrentMs)ms, Limit=$($timerRes.LimitMs)ms, Default=$($timerRes.DefaultMs)ms" } else { "TimerRes=null" }
    Assert-UltixTest -Name "[Z7 7e] Get-HardwareState_Timer & Get-CurrentTimerResolution return valid live timer metrics" `
        -Condition ($timerStOk -and $timerResOk) `
        -Detail $timerDet

    $nvmeState     = @(Get-HardwareState_NVMe)
    $allowedMmStat = @("Optimized", "Unoptimized", "SysMainDisabled", "Unavailable")
    $nvmeOk        = ($nvmeState.Count -eq 3) -and (Test-UltixAuditContract -Items $nvmeState -MinCount 3 -BoolProperty "IsOptimized") -and
                     ($nvmeState[2].State -in $allowedMmStat)
    $nvmeDet       = if ($nvmeState.Count -ge 3) { "MMAgentState=$($nvmeState[2].State), IsAdmin=$isAdmin" } else { "Count=$($nvmeState.Count)" }
    Assert-UltixTest -Name "[Z7 7f] Get-HardwareState_NVMe audits ASPM, StorNVMe APST & MMAgent (allowed state contract)" `
        -Condition $nvmeOk `
        -Detail $nvmeDet

    $qInfo = Get-QuantumSchedulerInfo
    $qOk   = ($null -ne $qInfo) -and ($qInfo.DecimalValue -is [int]) -and ($qInfo.HexValue -match '^0x[0-9A-F]{2,}$') -and
             ($qInfo.BitMask -match '^[01]{2}\|[01]{2}\|[01]{2}$') -and (-not [string]::IsNullOrWhiteSpace($qInfo.LengthDesc))
    $qDet  = if ($null -ne $qInfo) { "Value=$($qInfo.HexValue) ($($qInfo.DecimalValue) dec) [$($qInfo.BitMask)]" } else { "null" }
    Assert-UltixTest -Name "[Z7 7g] Get-QuantumSchedulerInfo decodes live Win32PrioritySeparation bitmask" `
        -Condition $qOk `
        -Detail $qDet

    $hwSnap       = Export-UltixHardwareSnapshot
    $expectedSnap = @("AffinityLasso", "CPPCUnhidden", "TimerTweaks", "NVMeTweaks", "GlobalNetwork")
    $snapKeys     = @(if ($null -ne $hwSnap) { $hwSnap.Keys })
    $missingSnap  = @($expectedSnap | Where-Object { $snapKeys -notcontains $_ })
    $snapDet      = if ($null -ne $hwSnap) {
        "Aff={0}, CPPC={1}, Timer={2}, NVMe={3}, Net={4}" -f @($hwSnap.AffinityLasso).Count, @($hwSnap.CPPCUnhidden).Count, @($hwSnap.TimerTweaks).Count, @($hwSnap.NVMeTweaks).Count, @($hwSnap.GlobalNetwork).Count
    } else {
        "Snapshot=null"
    }
    Assert-UltixTest -Name "[Z7 7h] Export-UltixHardwareSnapshot builds 5-key snapshot purely in memory" `
        -Condition (($snapKeys.Count -eq 5) -and ($missingSnap.Count -eq 0)) `
        -Detail $snapDet

    $dpcSnap1 = Get-KernelInterruptSnapshot
    Start-Sleep -Milliseconds 150
    $dpcSnap2 = if ($null -ne $dpcSnap1) { Get-KernelInterruptSnapshot -PreviousCounts $dpcSnap1.RawCounts } else { $null }
    $dpcOk    = ($null -ne $dpcSnap1) -and (-not $dpcSnap1.HasLiveDelta) -and ($dpcSnap1.CoreCount -ge 1) -and
                ($null -ne $dpcSnap2) -and ($dpcSnap2.CoreCount -eq $dpcSnap1.CoreCount) -and
                ($dpcSnap2.RawCounts.Count -eq $dpcSnap1.RawCounts.Count) -and
                ($dpcSnap2.HasLiveDelta -eq ($dpcSnap2.DpcRatePerSec -gt 0)) -and
                ($dpcSnap2.Core0SharePct -ge 0.0 -and $dpcSnap2.Core0SharePct -le 100.0)
    $dpcDet   = if ($null -ne $dpcSnap2) {
        [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "Cores={0}, DeltaDPC={1}, HasLiveDelta={2}, C0={3:F1}%", $dpcSnap2.CoreCount, $dpcSnap2.DpcRatePerSec, $dpcSnap2.HasLiveDelta, $dpcSnap2.Core0SharePct)
    } else {
        "Snapshot=null"
    }
    Assert-UltixTest -Name "[Z7B 7i] Get-KernelInterruptSnapshot captures baseline + 150ms delta cleanly" `
        -Condition $dpcOk `
        -Detail $dpcDet

    $wheaAccessDenied = $false
    $wheaItems        = @()
    try {
        $wheaItems = @(Get-HardwareState_WHEA)
    } catch {
        if ((-not $isAdmin) -and (Test-UltixAccessDeniedError -ErrorRecord $_)) {
            $wheaAccessDenied = $true
        } else {
            throw
        }
    }
    if ($wheaAccessDenied) {
        Skip-UltixTest -Name "[Z7B 7j] Get-HardwareState_WHEA live System Event Log probe" `
            -Reason "System Event Log denied read access in non-Admin session"
    } else {
        $wheaOk = (@($wheaItems | Where-Object {
            [string]::IsNullOrWhiteSpace($_.Time) -or [string]::IsNullOrWhiteSpace($_.ErrorType) -or [string]::IsNullOrWhiteSpace($_.UIDisplayName)
        }).Count -eq 0)
        Assert-UltixTest -Name "[Z7B 7j] Get-HardwareState_WHEA decodes System Event Log WHEA records cleanly (0+ results)" `
            -Condition $wheaOk `
            -Detail "WheaEvents=$($wheaItems.Count)"
    }

    $usbMap   = @(Get-UsbTopologyMap)
    $usbMapOk = (@($usbMap | Where-Object {
        [string]::IsNullOrWhiteSpace($_.ControllerName) -or [string]::IsNullOrWhiteSpace($_.InstanceId) -or
        [string]::IsNullOrWhiteSpace($_.RoutingBadge) -or ($_.Severity -notin @("Green", "Yellow", "Red", "Gray")) -or ($_.MsiEnabled -isnot [bool])
    }).Count -eq 0)
    Assert-UltixTest -Name "[Z7B 7k] Get-UsbTopologyMap maps live XHCI controllers & IOCTL port speeds cleanly" `
        -Condition $usbMapOk `
        -Detail "UsbControllers=$($usbMap.Count)"

    $irqItems = @(Get-HardwareState_IRQ)
    $irqOk    = (@($irqItems | Where-Object {
        [string]::IsNullOrWhiteSpace($_.RawDeviceName) -or ($_.MsiStatus -notin @("ON", "OFF")) -or
        ($_.DeviceRole -notin @("GPU", "NIC", "USB", "Storage", "Audio", "Other")) -or
        ($null -eq $_.ActionData) -or [string]::IsNullOrWhiteSpace([string]$_.ActionData.DevicePath)
    }).Count -eq 0)
    Assert-UltixTest -Name "[Z7C 7l] Get-HardwareState_IRQ enumerates live PCI MSI/IRQ devices cleanly" `
        -Condition $irqOk `
        -Detail "PciMsiDevices=$($irqItems.Count)"

    $firstUsbDev  = $irqItems | Where-Object { $_.DeviceRole -eq "USB" }     | Select-Object -First 1
    $firstStorDev = $irqItems | Where-Object { $_.DeviceRole -eq "Storage" } | Select-Object -First 1

    if ($null -ne $firstUsbDev) {
        $usbInstId = ([string]$firstUsbDev.ActionData.DevicePath) -replace '^HKLM:\\SYSTEM\\CurrentControlSet\\Enum\\', ''
        $usbSum    = Get-UltixPciEndpointSummary -InstanceId $usbInstId -DeviceRole "USB"
        $usbDet    = if ($null -ne $usbSum) { [string]$usbSum.Text } else { "null" }
        Assert-UltixTest -Name "[Z7C 7m] Get-UltixPciEndpointSummary resolves live USB controller endpoints" `
            -Condition (($null -ne $usbSum) -and ($usbSum.Text -match '^ATTACHED') -and ($usbSum.IsAlert -is [bool])) `
            -Detail $usbDet
    } else {
        Skip-UltixTest -Name "[Z7C 7m] Get-UltixPciEndpointSummary (USB controller)" -Reason "No active PCI USB controller detected in Get-HardwareState_IRQ"
    }

    if ($null -ne $firstStorDev) {
        $storInstId = ([string]$firstStorDev.ActionData.DevicePath) -replace '^HKLM:\\SYSTEM\\CurrentControlSet\\Enum\\', ''
        $storSum    = Get-UltixPciEndpointSummary -InstanceId $storInstId -DeviceRole "Storage"
        $storDet    = if ($null -ne $storSum) { [string]$storSum.Text } else { "null" }
        Assert-UltixTest -Name "[Z7C 7n] Get-UltixPciEndpointSummary resolves live Storage controller drives" `
            -Condition (($null -ne $storSum) -and ($storSum.Text -match '^DRIVES') -and ($storSum.IsAlert -eq $false)) `
            -Detail $storDet
    } else {
        Skip-UltixTest -Name "[Z7C 7n] Get-UltixPciEndpointSummary (Storage controller)" -Reason "No active PCI Storage controller detected in Get-HardwareState_IRQ"
    }

    $netAccessDenied = $false
    $netItems        = @()
    try {
        $netItems = @(Get-HardwareState_Network)
    } catch {
        if ((-not $isAdmin) -and (Test-UltixAccessDeniedError -ErrorRecord $_)) {
            $netAccessDenied = $true
        } else {
            throw
        }
    }
    if ($netAccessDenied) {
        Skip-UltixTest -Name "[Z7C 7o] Get-HardwareState_Network live TCP/NDIS probe" `
            -Reason "NetAdapter CIM provider denied read access in non-Admin session"
    } else {
        $netOk = (Test-UltixAuditContract -Items $netItems -MinCount 0 -BoolProperty "IsOptimized") -and
                 (@($netItems | Where-Object { [string]::IsNullOrWhiteSpace([string]$_.ActionData.Type) }).Count -eq 0)
        Assert-UltixTest -Name "[Z7C 7o] Get-HardwareState_Network audits live TCP/WDF/NDIS offload settings cleanly" `
            -Condition $netOk `
            -Detail "NetworkRules=$($netItems.Count)"
    }

    $missingUsb = Get-UltixUsbPhysicalDevices -InstanceId "PCI\VEN_0000&DEV_0000\NONEXISTENT_LIVE"
    $z7dNullOk  = ($null -ne $missingUsb) -and ($null -eq $missingUsb.RootHubInfo) -and
                  ($null -ne $missingUsb.Devices) -and ($missingUsb.Devices.Count -eq 0)
    Assert-UltixTest -Name "[Z7D 7p] Get-UltixUsbPhysicalDevices null-guard handles nonexistent PCI instance cleanly" `
        -Condition $z7dNullOk

    if ($null -ne $firstUsbDev) {
        $usbInstId2  = ([string]$firstUsbDev.ActionData.DevicePath) -replace '^HKLM:\\SYSTEM\\CurrentControlSet\\Enum\\', ''
        $liveUsbTree = Get-UltixUsbPhysicalDevices -InstanceId $usbInstId2
        $z7dLiveOk   = ($null -ne $liveUsbTree) -and ($null -ne $liveUsbTree.Devices)
        $epSummary   = if ($z7dLiveOk) { "Devices=$($liveUsbTree.Devices.Count)" } else { "null" }
        if ($z7dLiveOk -and $liveUsbTree.Devices.Count -gt 0) {
            $epRes     = Resolve-UltixUsbEndpointInfo -PhysDevice $liveUsbTree.Devices[0]
            $z7dLiveOk = ($null -ne $epRes) -and (@($epRes.PSObject.Properties).Count -eq 13) -and
                         (-not [string]::IsNullOrWhiteSpace($epRes.Role)) -and (-not [string]::IsNullOrWhiteSpace($epRes.ShortTag))
            if ($null -ne $epRes) { $epSummary = "$epSummary, Sample=$($epRes.Role) $($epRes.BestName)" }
        }
        Assert-UltixTest -Name "[Z7D 7q] Get-UltixUsbPhysicalDevices & Resolve-UltixUsbEndpointInfo validate live USB controller tree" `
            -Condition $z7dLiveOk `
            -Detail $epSummary
    } else {
        Skip-UltixTest -Name "[Z7D 7q] Z7D live USB controller tree probe" -Reason "No active PCI USB controller detected in Get-HardwareState_IRQ"
    }

    # ------------------------------------------
    # 8. CROSS-MODULE SANITY (IN-MEMORY UI & DETERMINISTIC CLEANUP)
    # ------------------------------------------
    $liveModal = $null
    $modalOk   = $false
    try {
        $liveModal = New-UltixModalDialog -Title "WinUltix Live Read-Only Probe" -Width 640 -Height 420 -EngineeringNote "In-memory read-only verification (no ShowDialog)."
        $fModal1   = Get-UltixFont -Role "ModalDesc"
        $fModal2   = Get-UltixFont -Role "ModalDesc"
        $modalOk   = ($null -ne $liveModal) -and (-not $liveModal.IsDisposed) -and ($null -ne $liveModal.UltixNotePanel) -and
                     ($liveModal.BackColor.R -eq 26 -and $liveModal.BackColor.G -eq 27 -and $liveModal.BackColor.B -eq 30) -and
                     ($fModal1 -is [System.Drawing.Font]) -and ([object]::ReferenceEquals($fModal1, $fModal2))
    } finally {
        if ($null -ne $liveModal) { $liveModal.Dispose() }
    }
    $modalDisposed = ($null -ne $liveModal) -and $liveModal.IsDisposed
    Assert-UltixTest -Name "[Sanity 8a] New-UltixModalDialog + Get-UltixFont live in-memory construction & deterministic .Dispose() (zero ShowDialog)" `
        -Condition ($modalOk -and $modalDisposed)

    # Verify live font scaling purely in memory (never calls Set-UltixFontScale which writes HKCU:\Software\WinUltix)
    $origScale = $global:UltixTypography.ScaleOffset
    $scaleOk   = $false
    try {
        $global:UltixTypography.ScaleOffset = -1.0
        $fGridMin   = Get-UltixFont -Role "GridText"
        $fTabMin    = Get-UltixFont -Role "TabHeader"
        $fFooterMin = Get-UltixFont -Role "FooterButton"

        $global:UltixTypography.ScaleOffset = 1.5
        $fGridMax   = Get-UltixFont -Role "GridText"
        $fTabMax    = Get-UltixFont -Role "TabHeader"
        $fFooterMax = Get-UltixFont -Role "FooterButton"

        $scaleOk = ($fGridMax.SizeInPoints -gt $fGridMin.SizeInPoints) -and
                   ([math]::Abs($fTabMin.SizeInPoints - 9.0) -lt 0.01) -and
                   ([math]::Abs($fTabMax.SizeInPoints - 9.0) -lt 0.01) -and
                   ([math]::Abs($fFooterMin.SizeInPoints - 9.25) -lt 0.01) -and
                   ([math]::Abs($fFooterMax.SizeInPoints - 9.25) -lt 0.01)
    } finally {
        $global:UltixTypography.ScaleOffset = $origScale
    }
    $scaleRestored = ($global:UltixTypography.ScaleOffset -eq $origScale)
    Assert-UltixTest -Name "[Sanity 8b] In-memory font scaling updates GridText while keeping TabHeader/FooterButton frozen & restores ScaleOffset" `
        -Condition ($scaleOk -and $scaleRestored) `
        -Detail "RestoredScaleOffset=$($global:UltixTypography.ScaleOffset)"

    $activeTasksCnt = if ($null -ne $global:UltixActiveTasks) { $global:UltixActiveTasks.Count } else { 0 }
    $noBgLeaks      = ($activeTasksCnt -eq 0) -and (-not [WinUltix.DpcDriverProfiler]::IsRunning) -and (-not [WinUltix.ExpertConsole]::IsVisible)
    Assert-UltixTest -Name "[Sanity 8c] Zero background Runspace timers, ETW sessions, or ExpertConsole windows left active" `
        -Condition $noBgLeaks `
        -Detail "ActiveTasks=$activeTasksCnt, EtwRunning=$([WinUltix.DpcDriverProfiler]::IsRunning), ExpertVisible=$([WinUltix.ExpertConsole]::IsVisible)"
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 99_LiveReadOnly" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
} finally {
    if ((Test-Path -LiteralPath "Variable:\global:UltixFontCache") -and ($global:UltixFontCache -is [System.Collections.IDictionary])) {
        foreach ($fObj in @($global:UltixFontCache.Values)) {
            if ($null -ne $fObj -and ($fObj -is [System.IDisposable])) {
                try { $fObj.Dispose() } catch { $null = $_ }
            }
        }
        $global:UltixFontCache.Clear()
    }
    if (([System.Management.Automation.PSTypeName]'WinUltix.DpcDriverProfiler').Type) {
        if ([WinUltix.DpcDriverProfiler]::IsRunning) {
            try { [WinUltix.DpcDriverProfiler]::Stop() } catch { $null = $_ }
        }
    }
    if (([System.Management.Automation.PSTypeName]'WinUltix.ExpertConsole').Type) {
        try { [WinUltix.ExpertConsole]::Shutdown() } catch { $null = $_ }
    }
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
