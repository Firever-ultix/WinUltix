# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z7_HARDWARE.PS1 - CPU, TIMER & STORAGE TUNERS MODULE
# Z7_Hardware: CPU, timer & storage tuners (Topology-Aware Affinity Lasso, CPPC Unhider + Dead Man's Switch, Quantum Scheduler Matrix, 0.5ms TSC Timer, NVMe/PCIe ASPM & MMAgent locks, JSON Snapshotter, and Hardware Tab UI).
# ==========================================

# ------------------------------------------
# Z7: CPU, TIMER & STORAGE TUNERS AUDITS
# ------------------------------------------
function Get-HardwareState_Affinity {
    $whitelist = @(
        "systemsettings.exe", "shellexperiencehost.exe", "cmd.exe", "powershell.exe", "pwsh.exe",
        "applicationframehost.exe", "rundll32.exe", "dllhost.exe", "ngciso.exe", "wmiadap.exe",
        "csrss.exe", "lsass.exe", "smss.exe", "services.exe", "svchost.exe", "wininit.exe",
        "winlogon.exe", "explorer.exe", "System", "Idle", "Registry", "dwm.exe", "fontdrvhost.exe",
        "Taskmgr.exe", "conhost.exe", "sihost.exe", "taskhostw.exe", "RuntimeBroker.exe",
        "SearchHost.exe", "StartMenuExperienceHost.exe", "SecurityHealthService.exe",
        "SecurityHealthSystray.exe", "MsMpEng.exe", "NisSrv.exe", "LsaIso.exe", "audiodg.exe",
        "WmiPrvSE.exe", "TiWorker.exe", "TrustedInstaller.exe", "spoolsv.exe", "WUDFHost.exe",
        "System.exe", "Idle.exe", "Registry.exe", "Secure System.exe", "ctfmon.exe",
        "MpDefenderCoreService.exe", "NVDisplay.Container.exe", "ShellHost.exe",
        "iFiUsbAudioCpl.exe", "Windows11FirewallService.exe", "Windows11FirewallControl.exe",
        "AmdPpkgSvc.exe", "nvcontainer.exe", "MoUsoCoreWorker.exe", "SearchIndexer.exe",
        "smartscreen.exe", "AppActions.exe", "SDXHelper.exe", "QuickControls.exe",
        "armsvc.exe", "BudsManager.exe", "WinUltix.exe"
    )
    $dictionary = @(
        "Discord.exe", "Spotify.exe", "msedgewebview2.exe", "steamwebhelper.exe",
        "EpicGamesLauncher.exe", "obs64.exe", "ArmouryCrate.exe", "iCUE.exe",
        "Razer Synapse Service.exe", "firefox.exe", "chrome.exe", "msedge.exe",
        "brave.exe", "opera.exe", "GalaxyClient.exe", "GOG Galaxy.exe", "EADesktop.exe",
        "upc.exe", "Battle.net.exe", "WhatsApp.exe", "Telegram.exe", "Teams.exe",
        "slack.exe", "Overwolf.exe", "LGHUB.exe", "LGHUB_Agent.exe", "MSIAfterburner.exe",
        "RTSS.exe", "NZXT CAM.exe", "vgc.exe", "vgtray.exe", "OneDrive.exe"
    )

    $whitelistSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($w in $whitelist) { [void]$whitelistSet.Add($w) }

    $topo = Get-CPUTopologyProfile
    $targetMask = $topo.Mask

    $liveProcsGrouped = @{}
    $allProcs = @(Get-Process -ErrorAction SilentlyContinue)
    try {
        foreach ($p in $allProcs) {
            if ($null -eq $p) { continue }
            $rawName = $null
            try { $rawName = $p.ProcessName } catch { continue }
            if ([string]::IsNullOrWhiteSpace($rawName)) { continue }
            $pName = "$rawName.exe"
            if (-not $liveProcsGrouped.ContainsKey($pName)) {
                $liveProcsGrouped[$pName] = [System.Collections.Generic.List[System.Diagnostics.Process]]::new()
            }
            [void]$liveProcsGrouped[$pName].Add($p)
        }

        $configPath = "HKCU:\Software\WinUltix\AffinityLasso"
        $savedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        if (Test-Path -LiteralPath $configPath) {
            $regProps = (Get-ItemProperty -LiteralPath $configPath -ErrorAction SilentlyContinue).PSObject.Properties
            foreach ($prop in $regProps) {
                if ($prop.Name -match '\.exe$') { [void]$savedSet.Add($prop.Name) }
            }
        }

        # Case-insensitive union preserving canonical casing from dictionary/saved roster
        $combinedMap = [ordered]@{}
        foreach ($src in @($dictionary, @($savedSet), @($liveProcsGrouped.Keys))) {
            foreach ($exe in $src) {
                if ([string]::IsNullOrWhiteSpace($exe) -or $whitelistSet.Contains($exe)) { continue }
                $keyLower = $exe.ToLowerInvariant()
                if (-not $combinedMap.Contains($keyLower)) {
                    $combinedMap[$keyLower] = $exe
                }
            }
        }

        $listRunning  = [System.Collections.Generic.List[PSCustomObject]]::new()
        $listSaved    = [System.Collections.Generic.List[PSCustomObject]]::new()
        $listTemplate = [System.Collections.Generic.List[PSCustomObject]]::new()

        foreach ($app in $combinedMap.Values) {
            $procName   = $app -replace '\.exe$', ''
            $procGroup  = $liveProcsGrouped[$app]
            $isDetected = $savedSet.Contains($app)

            if ($null -ne $procGroup -and $procGroup.Count -gt 0) {
                $activeProc = $null
                $procPath   = $null
                foreach ($candProc in $procGroup) {
                    $candPath = $null
                    try {
                        $candPath = [WinUltix.NativeMethods]::GetProcessExecutablePath([int]$candProc.Id)
                    } catch {
                        $candPath = $null
                    }
                    if (-not [string]::IsNullOrWhiteSpace($candPath)) {
                        $activeProc = $candProc
                        $procPath   = $candPath
                        break
                    }
                }

                if ([string]::IsNullOrWhiteSpace($procPath)) {
                    if ($isDetected) {
                        $activeProc = $procGroup[0]
                        $procPath   = "[Protected Process]"
                    } else {
                        continue
                    }
                }

                $priority = "---"
                try { $priority = $activeProc.PriorityClass.ToString() } catch { $priority = "Protected" }

                $isLockedNow = $false
                try { $isLockedNow = ($activeProc.ProcessorAffinity.ToInt64() -eq $targetMask.ToInt64()) } catch { $isLockedNow = $false }

                $statusTag = if ($isLockedNow) { "[LOCKED]  " } else { "[RUNNING] " }
                $listRunning.Add([PSCustomObject]@{
                    UIDisplayName = "$statusTag $app"
                    IsDetected    = $isDetected
                    Path          = $procPath
                    Priority      = $priority
                    ActionData    = @{ ExeName = $app; ProcName = $procName }
                })
            } elseif ($isDetected) {
                $listSaved.Add([PSCustomObject]@{
                    UIDisplayName = "[SAVED]    $app"
                    IsDetected    = $true
                    Path          = "---"
                    Priority      = "---"
                    ActionData    = @{ ExeName = $app; ProcName = $procName }
                })
            } else {
                $listTemplate.Add([PSCustomObject]@{
                    UIDisplayName = "[TEMPLATE] $app"
                    IsDetected    = $false
                    Path          = "---"
                    Priority      = "---"
                    ActionData    = @{ ExeName = $app; ProcName = $procName }
                })
            }
        }

        return @(($listRunning | Sort-Object UIDisplayName) + ($listSaved | Sort-Object UIDisplayName) + ($listTemplate | Sort-Object UIDisplayName))
    } finally {
        foreach ($p in $allProcs) {
            if ($null -ne $p) { $p.Dispose() }
        }
    }
}

function Get-HardwareState_CPPC {
    $basePath = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\54533251-82be-4824-96c1-47b60b740d00"
    
    $e  = Get-UltixPowerAcIndex -SettingGuid '36687f9e-e3a5-4dbf-b1dc-15eb381c6863' -IncludeHidden
    $d  = Get-UltixPowerAcIndex -SettingGuid '4b92d758-5a24-4851-a470-815d78aee119' -IncludeHidden
    $pr = Get-UltixPowerAcIndex -SettingGuid '7b224883-b3cc-4d79-819f-8374152cbe7c' -IncludeHidden

    $dispE  = if ($null -ne $e)  { "$e%" }  else { "Unknown" }
    $dispD  = if ($null -ne $d)  { "$d%" }  else { "Unknown" }
    $dispPr = if ($null -ne $pr) { "$pr%" } else { "Unknown" }

    $rules = @(
        @{
            KeyId         = "EPP"
            UIDisplayName = "Unhide: EPP [Current AC: $dispE]"
            Path          = "$basePath\36687f9e-e3a5-4dbf-b1dc-15eb381c6863"
            Name          = "Attributes"
            Expected      = 2
            Type          = "Registry"
            Note          = "[LIVE / NO REBOOT] Energy Performance Preference (0% = Max Boost, 100% = Power Saving). Unhiding exposes it in Power Options; ENGAGE locks EPP to 0% with a SYSTEM failsafe."
        }
        @{
            KeyId         = "Demote"
            UIDisplayName = "Unhide: Idle Demote [Current AC: $dispD]"
            Path          = "$basePath\4b92d758-5a24-4851-a470-815d78aee119"
            Name          = "Attributes"
            Expected      = 2
            Type          = "Registry"
            Note          = "[LIVE / NO REBOOT] Processor Idle Demote Threshold. Locking to 100% prevents CPU cores from dropping into deep C-States during gaming (eliminates wake-up stutter)."
        }
        @{
            KeyId         = "Promote"
            UIDisplayName = "Unhide: Idle Promote [Current AC: $dispPr]"
            Path          = "$basePath\7b224883-b3cc-4d79-819f-8374152cbe7c"
            Name          = "Attributes"
            Expected      = 2
            Type          = "Registry"
            Note          = "[LIVE / NO REBOOT] Processor Idle Promote Threshold. Locking to 100% keeps active cores out of idle sleep states until you click RELEASE (or reboot)."
        }
    )

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($rule in $rules) {
        $isDetected = $true
        $val = (Get-ItemProperty -LiteralPath $rule.Path -Name $rule.Name -ErrorAction SilentlyContinue).$($rule.Name)
        if ($null -ne $val -and $val -eq $rule.Expected) { $isDetected = $false }

        $results.Add([PSCustomObject]@{
            UIDisplayName = $rule.UIDisplayName
            IsDetected    = $isDetected
            Note          = $rule.Note
            ActionData    = $rule
        })
    }
    return @($results)
}

function Get-UltixBcdTimerFlags {
    $present        = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $bcdLines       = @(bcdedit.exe /enum "{current}" /v 2>$null)
    $enumOk         = ($LASTEXITCODE -eq 0 -and $bcdLines.Count -gt 0)
    $bcdText        = if ($enumOk) { $bcdLines -join "`n" } else { "" }
    $disableDynTick = $false
    $usePlatClock   = $false

    if ($enumOk) {
        # BCD element names are never localized by bcdedit.exe; evaluate boolean tokens via locale-aware negation
        $bcdNegPattern = '^(?i)(No|False|0|Nie|Nein|Non|Nee|Nej|Ei|Nao|N\u00e3o|Ne|Off|Hayir|Hay\u0131r|\u041d\u0435\u0442|\u041d\u0456|\u3044\u3044\u3048|\u5426|\uc544\ub2c8\uc624|\uc544\ub2c8\uc694)$'

        if ($bcdText -match '(?im)^\s*disabledynamictick\s+(\S+)') {
            [void]$present.Add("disabledynamictick")
            $disableDynTick = ($matches[1].Trim() -notmatch $bcdNegPattern)
        }
        if ($bcdText -match '(?im)^\s*useplatformclock\s+(\S+)') {
            [void]$present.Add("useplatformclock")
            $usePlatClock = ($matches[1].Trim() -notmatch $bcdNegPattern)
        }
        if ($bcdText -match '(?im)^\s*useplatformtick\s+\S') {
            [void]$present.Add("useplatformtick")
        }
    }

    return [PSCustomObject]@{
        EnumOk             = $enumOk
        Present            = $present
        DisableDynamicTick = $disableDynTick
        UsePlatformClock   = $usePlatClock
    }
}

function Get-HardwareState_Timer {
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel"
    $val = (Get-ItemProperty -LiteralPath $regPath -Name "GlobalTimerResolutionRequests" -ErrorAction SilentlyContinue).GlobalTimerResolutionRequests
    $isGlobalOpt = ($null -ne $val -and $val -eq 1)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Global Timer Resolution (Kernel Fix)"
        IsOptimized   = $isGlobalOpt
        ActionData    = @{ Type = "Reg"; Path = $regPath; Name = "GlobalTimerResolutionRequests"; Value = 1 }
        Note          = "[REBOOT REQUIRED] Restores pre-Windows 11 global timer propagation so a 0.5ms request applies system-wide instead of being scoped to one process."
    })
    
    $hpetInstance = $null
    $hpetRoot = "HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\PNP0103"
    if (Test-Path -LiteralPath $hpetRoot) {
        $hpetSubs = @(Get-ChildItem -LiteralPath $hpetRoot -ErrorAction SilentlyContinue)
        try {
            foreach ($sub in $hpetSubs) {
                $candId = "ACPI\PNP0103\$($sub.PSChildName)"
                if ([WinUltix.PnpTree]::GetDeviceConfigStatus($candId) -ge 0) {
                    $hpetInstance = $candId
                    break
                }
            }
        } finally {
            foreach ($sub in $hpetSubs) {
                if ($null -ne $sub -and $sub -is [System.IDisposable]) { $sub.Dispose() }
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($hpetInstance)) {
        $isHpetDisabled = [WinUltix.PnpTree]::IsDeviceDisabled($hpetInstance)
        $results.Add([PSCustomObject]@{
            UIDisplayName = "Disable HPET (Device Manager)"
            IsOptimized   = $isHpetDisabled
            ActionData    = @{ Type = "PNP"; Instance = $hpetInstance }
            Note          = "[REBOOT REQUIRED] Disables the legacy ACPI HPET device node (ACPI\PNP0103) so the kernel relies purely on the much faster invariant CPU TSC."
        })
    }

    $bcdState     = Get-UltixBcdTimerFlags
    $dynTickOpt   = ($bcdState.EnumOk -and $bcdState.DisableDynamicTick)
    $platClockOpt = ($bcdState.EnumOk -and -not $bcdState.UsePlatformClock)

    $results.Add([PSCustomObject]@{
        UIDisplayName = "Disable Dynamic Tick (Power Saving)"
        IsOptimized   = $dynTickOpt
        ActionData    = @{ Type = "BCD"; Cmd = "disabledynamictick yes" }
        Note          = "[REBOOT REQUIRED] Sets BCD disabledynamictick=yes. Prevents the OS clock tick from stopping during idle windows, eliminating timer wake-up jitter on desktops."
    })

    $results.Add([PSCustomObject]@{
        UIDisplayName = "Disable Platform Clock (Force TSC)"
        IsOptimized   = $platClockOpt
        ActionData    = @{ Type = "BCD"; Cmd = "useplatformclock no" }
        Note          = "[REBOOT REQUIRED] Deletes BCD useplatformclock=yes so Windows never forces the slow motherboard HPET/PMTimer over the CPU's native TSC."
    })

    return @($results)
}

function Get-CurrentTimerResolution {
    $data = [WinUltix.NtDll]::GetTimerData()
    return [PSCustomObject]@{
        DefaultMs = [math]::Round($data[0] / 10000.0, 4)
        LimitMs   = [math]::Round($data[1] / 10000.0, 4)
        CurrentMs = [math]::Round($data[2] / 10000.0, 4)
    }
}

function Get-HardwareState_NVMe {
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    
    $pciPath = "HKLM:\SYSTEM\CurrentControlSet\Services\PCI\Parameters"
    $aspm = (Get-ItemProperty -LiteralPath $pciPath -Name "DisableASPM" -ErrorAction SilentlyContinue).DisableASPM
    $isAspmOpt = ($null -ne $aspm -and $aspm -eq 1)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "PCIe ASPM Global Bus Lock (DisableASPM)"
        IsOptimized   = $isAspmOpt
        State         = if ($isAspmOpt) { "Optimized" } else { "Unoptimized" }
        Note          = "[REBOOT REQUIRED] Disables PCIe Active State Power Management (L0s/L1/L1.2) globally. Eliminates GPU & NVMe link wake-up micro-stutters on desktop PCs."
        ActionData    = @{ Type="Reg"; Path=$pciPath; Name="DisableASPM"; Val=1 }
    })

    $nvmePath = "HKLM:\SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device"
    $nvmeIdle = (Get-ItemProperty -LiteralPath $nvmePath -Name "IdlePowerMode" -ErrorAction SilentlyContinue).IdlePowerMode
    $isNvmeIdleOpt = ($null -ne $nvmeIdle -and $nvmeIdle -eq 0)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "StorNVMe APST Driver Lock (IdlePowerMode)"
        IsOptimized   = $isNvmeIdleOpt
        State         = if ($isNvmeIdleOpt) { "Optimized" } else { "Unoptimized" }
        Note          = "[REBOOT REQUIRED] Sets StorNVMe IdlePowerMode=0 to block NVMe APST sleep transitions (D3hot), preventing asset-streaming hitches when drives wake up."
        ActionData    = @{ Type="Reg"; Path=$nvmePath; Name="IdlePowerMode"; Val=0 }
    })

    $sysMainStart = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\SysMain" -Name "Start" -ErrorAction SilentlyContinue).Start
    $mmAgent = Get-MMAgent -ErrorAction SilentlyContinue
    if ($null -ne $mmAgent) {
        $isMemOpt = ($mmAgent.MemoryCompression -eq $false)
        $mmState  = if ($isMemOpt) { "Optimized" } else { "Unoptimized" }
        $mmNote   = "[LIVE / NO REBOOT] Disables Windows Memory Compression (MMAgent). Eliminates background compression CPU overhead & DPC spikes on 32GB+ RAM systems."
    } elseif ($sysMainStart -eq 4) {
        # Never assume Optimized when SysMain is disabled (Start=4): Get-MMAgent cannot query persisted state without unlocking SysMain
        $isMemOpt = $false
        $mmState  = "SysMainDisabled"
        $mmNote   = "[SYSMAIN DISABLED] SysMain (Start=4) is disabled, so Get-MMAgent cannot query live MemoryCompression state. Apply/Restore temporarily unlocks SysMain, verifies MMAgent before re-locking, and restores Start=4."
    } else {
        $isMemOpt = $false
        $mmState  = "Unavailable"
        $mmNote   = "[UNAVAILABLE] Get-MMAgent returned no data. Verify that the SysMain service and CIM provider are healthy."
    }

    $results.Add([PSCustomObject]@{
        UIDisplayName = "System Memory Compression (MMAgent)"
        IsOptimized   = $isMemOpt
        State         = $mmState
        Note          = $mmNote
        ActionData    = @{ Type="MMAgent" }
    })

    return @($results)
}

# ------------------------------------------
# Z7: CPU, TIMER & STORAGE TUNERS ENGINE
# ------------------------------------------
function Set-AppAffinity {
    param([array]$SelectedItems, [bool]$Execute = $true)
    if ($SelectedItems.Count -eq 0) { return }

    $topo = Get-CPUTopologyProfile
    $targetMask = $topo.Mask
    $maskHex = "0x$($targetMask.ToInt64().ToString('X'))"

    $configPath = "HKCU:\Software\WinUltix\AffinityLasso"

    foreach ($item in $SelectedItems) {
        $exeName  = $item.ActionData.ExeName
        $procName = $item.ActionData.ProcName

        try {
            Set-UltixRegValue -Path $configPath -Name $exeName -Value 1 -Type DWord -Module "Z7_Hardware"
        } catch {
            Write-GUI "    [ERROR] Failed to save Affinity roster entry for ${exeName}: $($_.Exception.Message)"
        }

        if ($Execute) {
            $procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
            if ($procs.Count -gt 0) {
                try {
                    Write-GUI " -> Live Locking ($($topo.CoreDesc)): $exeName ($($procs.Count) instances)"
                    try {
                        [void](Invoke-UltixStep -Command "Set-ProcessAffinity '$exeName' -Mask $maskHex -Priority BelowNormal" -Action {
                            $locked  = 0
                            $denied  = 0
                            $exited  = 0
                            $lastErr = ""
                            foreach ($p in $procs) {
                                try {
                                    if ($p.HasExited) { $exited++; continue }
                                    $p.ProcessorAffinity = $targetMask
                                    $p.PriorityClass     = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
                                    $locked++
                                } catch {
                                    $isGone = $false
                                    try { $isGone = $p.HasExited } catch { }
                                    if ($isGone) {
                                        $exited++
                                    } else {
                                        $denied++
                                        $lastErr = $_.Exception.Message
                                        Write-GUI "    [ERROR] Access denied: PID $($p.Id) ($exeName) - $lastErr"
                                    }
                                }
                            }
                            if ($locked -eq 0 -and $denied -gt 0) {
                                throw "Access denied for all $denied/$($procs.Count) instance(s) of $exeName ($lastErr)"
                            }
                            if ($denied -gt 0) {
                                Write-GUI "    [ERROR] Partial lock for ${exeName}: $locked locked, $denied access denied."
                                return "Locked $locked/$($procs.Count) instance(s) of $exeName to $maskHex ($denied denied)"
                            }
                            if ($locked -eq 0 -and $exited -gt 0) {
                                return "All $exited instance(s) of $exeName exited before lock"
                            }
                            return "Locked $locked instance(s) of $exeName to $maskHex"
                        } -SuccessOutput "Locked $($procs.Count) instance(s) of $exeName to $maskHex" -Module "Z7_Hardware")
                    } catch {
                        Write-GUI "    [ERROR] Failed to lock ${exeName}: $($_.Exception.Message)"
                    }
                } finally {
                    foreach ($p in $procs) { if ($null -ne $p) { $p.Dispose() } }
                }
            } else {
                Write-GUI " -> Saved to config (Currently not running): $exeName"
            }
        } else {
            Write-GUI " -> Saved to Target Roster: $exeName"
        }
    }
}

function Remove-AppAffinity {
    param([array]$SelectedItems, [bool]$Execute = $true, [bool]$KeepConfig = $false)
    if ($SelectedItems.Count -eq 0) { return }

    $configPath     = "HKCU:\Software\WinUltix\AffinityLasso"
    $lpCount        = [Environment]::ProcessorCount
    $fullMaskVal    = if ($lpCount -ge 64) { -1 } else { ([int64]1 -shl $lpCount) - 1 }
    $systemAffinity = [System.IntPtr]$fullMaskVal
    $sysMaskHex     = "0x$($systemAffinity.ToInt64().ToString('X'))"

    foreach ($item in $SelectedItems) {
        $exeName  = $item.ActionData.ExeName
        $procName = $item.ActionData.ProcName

        if (-not $KeepConfig -and (Test-Path -LiteralPath $configPath)) {
            try {
                Remove-UltixRegItem -Path $configPath -Name $exeName -IgnoreMissing -Module "Z7_Hardware"
            } catch {
                Write-GUI "    [!] Failed to remove Affinity roster entry for ${exeName}: $($_.Exception.Message)"
            }
        }

        if ($Execute) {
            $procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
            if ($procs.Count -gt 0) {
                try {
                    $needsUnlock = $false
                    $probeDenied = 0
                    foreach ($p in $procs) {
                        try {
                            if ($p.HasExited) { continue }
                            if ($p.ProcessorAffinity.ToInt64() -ne $systemAffinity.ToInt64() -or $p.PriorityClass -ne [System.Diagnostics.ProcessPriorityClass]::Normal) {
                                $needsUnlock = $true
                                break
                            }
                        } catch {
                            $isGone = $false
                            try { $isGone = $p.HasExited } catch { }
                            if (-not $isGone) { $probeDenied++ }
                        }
                    }

                    $wasTargeted = ($item.PSObject.Properties.Match("IsDetected").Count -gt 0 -and [bool]$item.IsDetected)
                    if ($needsUnlock -or ($wasTargeted -and $probeDenied -gt 0)) {
                        Write-GUI " -> Releasing CPU Restraints: $exeName"
                        try {
                            [void](Invoke-UltixStep -Command "Reset-ProcessAffinity '$exeName' -Mask $sysMaskHex -Priority Normal" -Action {
                                $restored = 0
                                $denied   = 0
                                $exited   = 0
                                $lastErr  = ""
                                foreach ($p in $procs) {
                                    try {
                                        if ($p.HasExited) { $exited++; continue }
                                        $p.ProcessorAffinity = $systemAffinity
                                        $p.PriorityClass     = [System.Diagnostics.ProcessPriorityClass]::Normal
                                        $restored++
                                    } catch {
                                        $isGone = $false
                                        try { $isGone = $p.HasExited } catch { }
                                        if ($isGone) {
                                            $exited++
                                        } else {
                                            $denied++
                                            $lastErr = $_.Exception.Message
                                            Write-GUI "    [!] Access denied restoring PID $($p.Id) ($exeName) - $lastErr"
                                        }
                                    }
                                }
                                if ($restored -eq 0 -and $denied -gt 0) {
                                    throw "Access denied for all $denied/$($procs.Count) instance(s) of $exeName ($lastErr)"
                                }
                                if ($denied -gt 0) {
                                    Write-GUI "    [!] Partial restore for ${exeName}: $restored restored, $denied access denied."
                                    return "Restored $restored/$($procs.Count) instance(s) of $exeName ($denied denied)"
                                }
                                if ($restored -eq 0 -and $exited -gt 0) {
                                    return "All $exited instance(s) of $exeName exited before restore"
                                }
                                return "Restored full CPU affinity ($sysMaskHex) for $restored instance(s) of $exeName"
                            } -SuccessOutput "Restored full CPU affinity ($sysMaskHex) for $exeName" -Module "Z7_Hardware")
                        } catch {
                            Write-GUI "    [!] Failed to release CPU affinity for ${exeName}: $($_.Exception.Message)"
                        }
                    }
                } finally {
                    foreach ($p in $procs) { if ($null -ne $p) { $p.Dispose() } }
                }
            }
        } else {
            if (-not $KeepConfig) { Write-GUI " -> Removed from Target Roster: $exeName" }
        }
    }
}

function Invoke-ApplyCPPC {
    param([array]$SelectedItems)
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> CPPC settings are already fully unhidden."; return }

    foreach ($item in $SelectedItems) {
        $rule = $item.ActionData
        Write-GUI " -> Unlocking Visibility: $($rule.UIDisplayName)"
        try {
            Set-UltixRegValue -Path $rule.Path -Name $rule.Name -Value $rule.Expected -Type DWord -Module "Z7_Hardware"
        } catch { Write-GUI "    [ERROR] Failed to unhide: $($rule.UIDisplayName) ($($_.Exception.Message))" }
    }
}

function Set-UltixCPPCState {
    param([Parameter(Mandatory=$true)][ValidateSet('Engage', 'Release')][string]$Mode)
    $p = 'HKLM:\SOFTWARE\WinUltix\CPPC'

    if ($Mode -eq 'Engage') {
        $e  = Get-UltixPowerAcIndex -SettingGuid '36687f9e-e3a5-4dbf-b1dc-15eb381c6863' -IncludeHidden
        $d  = Get-UltixPowerAcIndex -SettingGuid '4b92d758-5a24-4851-a470-815d78aee119' -IncludeHidden
        $pr = Get-UltixPowerAcIndex -SettingGuid '7b224883-b3cc-4d79-819f-8374152cbe7c' -IncludeHidden

        # Only archive when all 3 values are valid and neither already Engaged (0/100/100) nor corrupted all-zeros (0/0/0)
        if ($null -ne $e -and $null -ne $d -and $null -ne $pr -and
            -not ($e -eq 0 -and $d -eq 100 -and $pr -eq 100) -and
            -not ($e -eq 0 -and $d -eq 0 -and $pr -eq 0)) {
            try {
                Set-UltixRegValue -Path $p -Name 'EPP' -Value $e -Type DWord -Module "Z7_Hardware"
                Set-UltixRegValue -Path $p -Name 'Demote' -Value $d -Type DWord -Module "Z7_Hardware"
                Set-UltixRegValue -Path $p -Name 'Promote' -Value $pr -Type DWord -Module "Z7_Hardware"
            } catch {
                Write-GUI "    [!] Failed to archive baseline CPPC values: $($_.Exception.Message)"
                return
            }
        }

        $tsCmd = "`$p='HKLM:\SOFTWARE\WinUltix\CPPC'; if(Test-Path `$p){ `$r=Get-ItemProperty `$p; if(`$null -ne `$r.EPP){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP}; if(`$null -ne `$r.Demote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote}; if(`$null -ne `$r.Promote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote}; powercfg.exe /setactive SCHEME_CURRENT }; Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Confirm:`$false -ErrorAction SilentlyContinue"
        try {
            [void](Invoke-UltixStep -Command "Register-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Trigger AtStartup,AtLogon -User 'NT AUTHORITY\SYSTEM'" -Action {
                $tsAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command `"$tsCmd`""
                $tsTriggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogon))
                $tsPrincipal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
                Register-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Action $tsAction -Trigger $tsTriggers -Principal $tsPrincipal -Force -ErrorAction Stop | Out-Null
            } -SuccessOutput "Armed WinUltix_CPPC_Failsafe Dead Man's Switch" -Module "Z7_Hardware")
        } catch {
            Write-GUI "    [!] Failed to arm WinUltix_CPPC_Failsafe: $($_.Exception.Message). Aborting CPPC Engage for safety."
            return
        }

        $engageCmds = @(
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "0"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "0"),
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "100"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "100"),
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "100"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "100"),
            @("/setactive", "SCHEME_CURRENT")
        )

        $failedCmds = 0
        foreach ($cmdArgs in $engageCmds) {
            try {
                $ec = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments $cmdArgs -Module "Z7_Hardware"
                if ($ec -ne 0) {
                    $failedCmds++
                    Write-GUI "    [!] powercfg.exe failed (Exit: $ec): $($cmdArgs -join ' ')"
                }
            } catch {
                $failedCmds++
                Write-GUI "    [!] powercfg.exe launch failed: $($_.Exception.Message)"
            }
        }

        if ($failedCmds -eq 0) {
            Write-GUI " -> Engaged Max CPPC (EPP 0%, Demote/Promote 100%). Dead Man's Switch armed."
        } else {
            Write-GUI " -> [!] Partial CPPC Engage: $failedCmds/$($engageCmds.Count) powercfg command(s) failed. Dead Man's Switch remains armed."
        }
    } else {
        $e = 50; $d = 40; $pr = 60
        if (Test-Path -LiteralPath $p) {
            $reg = Get-ItemProperty -LiteralPath $p -ErrorAction SilentlyContinue
            if ($null -ne $reg.EPP -and $null -ne $reg.Demote -and $null -ne $reg.Promote) {
                # Self-heal if previous regex bug stored 0/0/0 into backup key
                if ($reg.EPP -eq 0 -and $reg.Demote -eq 0 -and $reg.Promote -eq 0) {
                    try {
                        Remove-UltixRegItem -Path $p -Name 'EPP' -IgnoreMissing -Module "Z7_Hardware"
                        Remove-UltixRegItem -Path $p -Name 'Demote' -IgnoreMissing -Module "Z7_Hardware"
                        Remove-UltixRegItem -Path $p -Name 'Promote' -IgnoreMissing -Module "Z7_Hardware"
                    } catch {
                        Write-GUI "    [!] Failed to clear corrupted 0/0/0 CPPC backup: $($_.Exception.Message)"
                    }
                } else {
                    $e  = $reg.EPP
                    $d  = $reg.Demote
                    $pr = $reg.Promote
                }
            }
        }

        $releaseCmds = @(
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "$e"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "36687f9e-e3a5-4dbf-b1dc-15eb381c6863", "$e"),
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "$d"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "4b92d758-5a24-4851-a470-815d78aee119", "$d"),
            @("/setacvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "$pr"),
            @("/setdcvalueindex", "SCHEME_CURRENT", "SUB_PROCESSOR", "7b224883-b3cc-4d79-819f-8374152cbe7c", "$pr"),
            @("/setactive", "SCHEME_CURRENT")
        )

        $failedCmds = 0
        foreach ($cmdArgs in $releaseCmds) {
            try {
                $ec = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments $cmdArgs -Module "Z7_Hardware"
                if ($ec -ne 0) {
                    $failedCmds++
                    Write-GUI "    [!] powercfg.exe failed (Exit: $ec): $($cmdArgs -join ' ')"
                }
            } catch {
                $failedCmds++
                Write-GUI "    [!] powercfg.exe launch failed: $($_.Exception.Message)"
            }
        }

        # CRITICAL: Never disarm the reboot failsafe if any powercfg restore command failed
        if ($failedCmds -gt 0) {
            Write-GUI " -> [!] Failed to fully release CPPC ($failedCmds/$($releaseCmds.Count) powercfg command(s) failed). WinUltix_CPPC_Failsafe left ARMED for safety."
            return
        }

        $existingTask = Get-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -ErrorAction SilentlyContinue
        if ($null -ne $existingTask) {
            try {
                [void](Invoke-UltixStep -Command "Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe'" -Action {
                    Unregister-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Confirm:$false -ErrorAction Stop | Out-Null
                } -SuccessOutput "Disarmed WinUltix_CPPC_Failsafe Scheduled Task" -Module "Z7_Hardware")
                Write-GUI " -> Released CPPC lock (Restored EPP: $e%, Demote: $d%, Promote: $pr%). Failsafe disarmed."
            } catch {
                Write-GUI " -> [!] Restored CPPC values (EPP: $e%, Demote: $d%, Promote: $pr%), but failed to disarm WinUltix_CPPC_Failsafe: $($_.Exception.Message)"
            }
        } else {
            Write-GUI " -> Released CPPC lock (Restored EPP: $e%, Demote: $d%, Promote: $pr%). Failsafe already inactive."
        }
    }
}

function Invoke-ApplyTimerTweaks {
    param(
        [array]$SelectedItems,
        [switch]$PassThru
    )
    if ($SelectedItems.Count -eq 0) {
        Write-GUI " -> No Timer modifications selected."
        if ($PassThru.IsPresent) { return [PSCustomObject]@{ Applied = 0; Failed = 0 } }
        return
    }

    $appliedCount = 0
    $failedCount  = 0
    $bcdState     = $null

    foreach ($item in $SelectedItems) {
        $data = $item.ActionData
        Write-GUI " -> Configuring Timer Subsystem: $($item.UIDisplayName)"

        try {
            if ($data.Type -eq "Reg") {
                Set-UltixRegValue -Path $data.Path -Name $data.Name -Value $data.Value -Type DWord -Module "Z7_Hardware"
                $appliedCount++
            } elseif ($data.Type -eq "BCD") {
                $cmdArgs = $data.Cmd.Split(' ')
                if ($cmdArgs[0] -eq "useplatformclock" -and $cmdArgs[1] -eq "no") {
                    if ($null -eq $bcdState) { $bcdState = Get-UltixBcdTimerFlags }
                    if ($bcdState.EnumOk -and -not $bcdState.Present.Contains("useplatformclock")) {
                        Write-GUI "    [SKIPPED] BCD value 'useplatformclock' is already absent (TSC active)."
                    } else {
                        $ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/deletevalue", "{current}", "useplatformclock") -Module "Z7_Hardware"
                        if ($ec -ne 0) {
                            throw "bcdedit /deletevalue useplatformclock failed (Exit: $ec)"
                        }
                        $appliedCount++
                    }
                } else {
                    $ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/set", "{current}", $cmdArgs[0], $cmdArgs[1]) -Module "Z7_Hardware"
                    if ($ec -ne 0) {
                        throw "bcdedit /set $($cmdArgs[0]) $($cmdArgs[1]) failed (Exit: $ec)"
                    }
                    $appliedCount++
                }
            } elseif ($data.Type -eq "PNP") {
                $ec = Invoke-UltixExe -FilePath "pnputil.exe" -Arguments @("/disable-device", "$($data.Instance)") -Module "Z7_Hardware"
                if ($ec -ne 0 -and $ec -ne 3010) {
                    throw "pnputil /disable-device failed (Exit: $ec)"
                }
                if ($ec -eq 0 -and -not [WinUltix.PnpTree]::IsDeviceDisabled($data.Instance)) {
                    throw "pnputil exited 0, but device $($data.Instance) did not report disabled state"
                }
                $appliedCount++
            }
        } catch {
            $failedCount++
            Write-GUI "    [ERROR] Failed to apply: $($item.UIDisplayName) ($($_.Exception.Message))"
        }
    }

    if ($appliedCount -gt 0) {
        Set-UltixRebootRequired -Reason "BCD/Timer"
    }

    if ($PassThru.IsPresent) {
        return [PSCustomObject]@{ Applied = $appliedCount; Failed = $failedCount }
    }
}

function Set-UltixMemoryCompression {
    param(
        [Parameter(Mandatory=$true)][ValidateSet('Enable', 'Disable')][string]$Mode,
        [string]$Module = "Z7_Hardware"
    )

    $enable        = ($Mode -eq 'Enable')
    $cmdText       = if ($enable) { "Enable-MMAgent -MemoryCompression" } else { "Disable-MMAgent -MemoryCompression" }
    $successOut    = if ($enable) { "Restored System Memory Compression" } else { "Disabled System Memory Compression" }
    $opTag         = if ($enable) { "revert" } else { "apply" }
    $verifiedLabel = if ($enable) { "Enabled" } else { "Disabled" }
    $mmAction      = if ($enable) {
        { Enable-MMAgent -MemoryCompression -ErrorAction Stop }
    } else {
        { Disable-MMAgent -MemoryCompression -ErrorAction Stop }
    }

    $smReg                 = "HKLM:\SYSTEM\CurrentControlSet\Services\SysMain"
    $smStart               = (Get-ItemProperty -LiteralPath $smReg -Name "Start" -ErrorAction SilentlyContinue).Start
    $smTemporarilyUnlocked = $false
    $verifiedState         = $null
    $actionError           = $null
    $relockError           = $null

    try {
        if ($smStart -eq 4) {
            Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 3 -Module $Module
            $smTemporarilyUnlocked = $true
        }

        [void](Invoke-UltixStep -Command $cmdText -Action $mmAction -SuccessOutput $successOut -Module $Module)

        $mmPost = Get-MMAgent -ErrorAction SilentlyContinue
        if ($null -eq $mmPost -or $mmPost.MemoryCompression -ne $enable) {
            $mmStateDesc = if ($null -eq $mmPost) { "Get-MMAgent returned null" } else { "MemoryCompression=$($mmPost.MemoryCompression)" }
            throw "Post-$opTag MMAgent verification failed ($mmStateDesc)"
        }

        $verifiedState = $verifiedLabel
        if ($smTemporarilyUnlocked) {
            Write-GUI "    [OK] Verified MMAgent MemoryCompression = $enable before re-locking SysMain (Start=4)."
        }
    } catch {
        $actionError = $_.Exception.Message
    } finally {
        if ($smTemporarilyUnlocked) {
            # Lock Start=4 BEFORE stopping service to prevent SCM trigger-start respawn race
            try {
                Set-ProtectedServiceStart -ServiceName "SysMain" -StartValue 4 -Module $Module
                [void](Stop-UltixService -ServiceName "SysMain" -Module $Module)
            } catch {
                $relockError = $_.Exception.Message
            }
        }
    }

    return [PSCustomObject]@{
        Success            = ([string]::IsNullOrEmpty($actionError) -and [string]::IsNullOrEmpty($relockError))
        VerifiedState      = $verifiedState
        WasSysMainUnlocked = $smTemporarilyUnlocked
        ActionError        = $actionError
        RelockError        = $relockError
    }
}

function Invoke-ApplyNVMeTweaks {
    param(
        [array]$SelectedItems,
        [switch]$PassThru
    )
    if ($SelectedItems.Count -eq 0) {
        Write-GUI " -> No I/O or Memory modifications selected."
        if ($PassThru.IsPresent) { return [PSCustomObject]@{ Applied = 0; Failed = 0; MmVerified = $null } }
        return
    }

    $appliedCount = 0
    $failedCount  = 0
    $mmVerified   = $null

    foreach ($item in $SelectedItems) {
        $data = $item.ActionData
        Write-GUI " -> Configuring Subsystem: $($item.UIDisplayName)"

        try {
            if ($data.Type -eq "Reg") {
                Set-UltixRegValue -Path $data.Path -Name $data.Name -Value $data.Val -Type DWord -Module "Z7_Hardware"
                Set-UltixRebootRequired -Reason "PCIe/NVMe"
                $appliedCount++
            } elseif ($data.Type -eq "MMAgent") {
                $mmRes = Set-UltixMemoryCompression -Mode Disable -Module "Z7_Hardware"
                if (-not [string]::IsNullOrEmpty($mmRes.RelockError)) {
                    Write-GUI "    [ERROR] Failed to re-lock SysMain after MMAgent update: $($mmRes.RelockError)"
                }
                if (-not [string]::IsNullOrEmpty($mmRes.ActionError)) {
                    throw $mmRes.ActionError
                }
                $mmVerified = $mmRes.VerifiedState
                if (-not [string]::IsNullOrEmpty($mmRes.RelockError)) {
                    $failedCount++
                } else {
                    $appliedCount++
                }
            }
        } catch {
            $failedCount++
            Write-GUI "    [ERROR] Failed to apply: $($item.UIDisplayName)"
            Write-GUI "    [DEBUG] $($_.Exception.Message)"
        }
    }

    if ($PassThru.IsPresent) {
        return [PSCustomObject]@{ Applied = $appliedCount; Failed = $failedCount; MmVerified = $mmVerified }
    }
}

# ------------------------------------------
# Z7: PROFILE SNAPSHOT INTEGRATION (EXPORT / IMPORT)
# ------------------------------------------
function Export-UltixHardwareSnapshot {
    $affRoster = [System.Collections.Generic.List[string]]::new()
    $affPath   = "HKCU:\Software\WinUltix\AffinityLasso"
    if (Test-Path -LiteralPath $affPath) {
        $regObj = Get-Item -LiteralPath $affPath -ErrorAction SilentlyContinue
        if ($null -ne $regObj) {
            try {
                foreach ($p in $regObj.Property) {
                    if ($p -match '\.exe$') { $affRoster.Add($p) }
                }
            } finally {
                $regObj.Dispose()
            }
        }
    }

    $cppcUnhidden = @(Get-HardwareState_CPPC | Where-Object { -not $_.IsDetected } | ForEach-Object { [string]$_.ActionData.KeyId })
    $timerOpt     = @(Get-HardwareState_Timer | Where-Object { $_.IsOptimized } | Select-Object -ExpandProperty UIDisplayName)
    $nvmeOpt      = @(Get-HardwareState_NVMe  | Where-Object { $_.IsOptimized } | Select-Object -ExpandProperty UIDisplayName)

    $globalNet = [System.Collections.Generic.List[string]]::new()
    $offload   = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
    if ($null -ne $offload) {
        if ($offload.ReceiveSideScaling -eq 'Enabled')          { $globalNet.Add("[Global] TCP Receive-Side Scaling (RSS)") }
        if ($offload.ReceiveSegmentCoalescing -eq 'Disabled')   { $globalNet.Add("[Global] TCP Recv Segment Coalescing (RSC)") }
    }

    return [ordered]@{
        AffinityLasso = @($affRoster)
        CPPCUnhidden  = @($cppcUnhidden)
        TimerTweaks   = @($timerOpt)
        NVMeTweaks    = @($nvmeOpt)
        GlobalNetwork = @($globalNet)
    }
}

function Import-UltixHardwareSnapshot {
    param([Parameter(Mandatory=$true)]$ProfileData)

    $affList = @($ProfileData.AffinityLasso)
    if ($affList.Count -gt 0) {
        $affItems = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($exe in $affList) {
            if ([string]::IsNullOrWhiteSpace($exe)) { continue }
            $affItems.Add([PSCustomObject]@{
                ActionData = @{
                    ExeName  = [string]$exe
                    ProcName = ([string]$exe -replace '\.exe$', '')
                }
            })
        }

        if ($affItems.Count -gt 0) {
            $topo = Get-CPUTopologyProfile
            if ($topo.IsSupported) {
                Set-AppAffinity -SelectedItems @($affItems) -Execute $true
            } else {
                Set-AppAffinity -SelectedItems @($affItems) -Execute $false
                Write-GUI " -> Restored $($affItems.Count) process(es) to Affinity Lasso roster (CPU <6C: live locking skipped)."
            }
        }
    }

    $hwLocks = $ProfileData.HardwareLocks
    if ($null -eq $hwLocks) { return }

    if (@($hwLocks.CPPCUnhidden).Count -gt 0) {
        $cppcSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($k in $hwLocks.CPPCUnhidden) { [void]$cppcSet.Add([string]$k) }
        $toUnhide = @(Get-HardwareState_CPPC | Where-Object { $cppcSet.Contains($_.ActionData.KeyId) -and $_.IsDetected })
        if ($toUnhide.Count -gt 0) { Invoke-ApplyCPPC -SelectedItems $toUnhide }
    }

    if (@($hwLocks.TimerTweaks).Count -gt 0) {
        $timerSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $hwLocks.TimerTweaks) { [void]$timerSet.Add([string]$t) }
        $toApplyTimer = @(Get-HardwareState_Timer | Where-Object { $timerSet.Contains($_.UIDisplayName) -and -not $_.IsOptimized })
        if ($toApplyTimer.Count -gt 0) { Invoke-ApplyTimerTweaks -SelectedItems $toApplyTimer }
    }

    if (@($hwLocks.NVMeTweaks).Count -gt 0) {
        $nvmeSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($n in $hwLocks.NVMeTweaks) { [void]$nvmeSet.Add([string]$n) }
        $toApplyNvme = @(Get-HardwareState_NVMe | Where-Object { $nvmeSet.Contains($_.UIDisplayName) -and -not $_.IsOptimized })
        if ($toApplyNvme.Count -gt 0) { Invoke-ApplyNVMeTweaks -SelectedItems $toApplyNvme }
    }

    if (@($hwLocks.GlobalNetwork).Count -gt 0) {
        $netApplied = 0
        $netFailed  = 0
        foreach ($gNet in $hwLocks.GlobalNetwork) {
            if ($gNet -match "RSS") {
                try {
                    [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
                        Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
                    } -SuccessOutput "Enabled Global TCP RSS" -Module "Z7_Hardware")
                    $netApplied++
                } catch {
                    $netFailed++
                    Write-GUI "    [ERROR] Failed to enforce Global TCP RSS: $($_.Exception.Message)"
                }
            }
            if ($gNet -match "RSC") {
                try {
                    [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled" -Action {
                        Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled -ErrorAction Stop
                    } -SuccessOutput "Disabled Global TCP RSC" -Module "Z7_Hardware")
                    $netApplied++
                } catch {
                    $netFailed++
                    Write-GUI "    [ERROR] Failed to enforce Global TCP RSC: $($_.Exception.Message)"
                }
            }
        }
        if ($netFailed -gt 0) {
            Write-GUI " -> [ERROR] Global TCP RSS/RSC offload profile completed with $netFailed error(s) ($netApplied applied)."
        } elseif ($netApplied -gt 0) {
            Write-GUI " -> Enforced Global TCP RSS/RSC offload profile."
        }
    }
}

# ------------------------------------------
# Z7: DEDICATED HARDWARE MODALS
# ------------------------------------------
function Show-AffinityModal {
    param ([string]$Title, [string]$Description)

    $modal = New-UltixModalDialog -Title $Title -Width 850 -Height 755 -MinWidth 850 -MinHeight 755 -BorderStyle "Sizable" `
        -EngineeringNote "'Save Roster' stores your preset in HKCU\Software\WinUltix\AffinityLasso. You can instantly apply it before gaming using the 'Pre-Flight' desktop shortcut." `
        -EngineeringNoteTitle "ENGINEERING NOTE" -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 62

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 15)
    $lblDesc.Size = New-Object System.Drawing.Size(650, 40)
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.Anchor = 'Top, Left, Right'

    $btnRefresh = New-UltixButton -Parent $modal -Text "Refresh List" -X 700 -Y 15 -Width 115 -Height 35 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Top, Right'

    $listView = New-Object System.Windows.Forms.ListView
    $listView.Location = New-Object System.Drawing.Point(15, 60)
    $listView.Size = New-Object System.Drawing.Size(800, 480)
    $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $listView.BorderStyle = "FixedSingle"
    $listView.Font = Get-UltixFont -Role "GridMono"
    $listView.Anchor = 'Top, Bottom, Left, Right'
    $listView.View = [System.Windows.Forms.View]::Details
    $listView.CheckBoxes = $true
    $listView.FullRowSelect = $true
    $listView.GridLines = $false
    Enable-UltixDoubleBuffer -Control $listView

    $listView.Columns.Add("Status & App Name", 250) | Out-Null
    $listView.Columns.Add("Priority", 110) | Out-Null
    $listView.Columns.Add("Executable Path", 415) | Out-Null
    
    $bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
    $localData = New-Object System.Collections.ArrayList

    $refreshData = ({
        $listView.BeginUpdate()
        $listView.Items.Clear(); $localData.Clear()
        $auditData = Get-HardwareState_Affinity
        $rIdx = 0
        foreach ($item in $auditData) {
            [void]$localData.Add($item)
            $lvItem = New-Object System.Windows.Forms.ListViewItem($item.UIDisplayName)
            $lvItem.SubItems.Add($item.Priority)
            $lvItem.SubItems.Add($item.Path)
            $lvItem.Checked = $item.IsDetected
            $lvItem.BackColor = if (($rIdx % 2) -eq 0) { $bgEven } else { $bgOdd }

            if ($item.UIDisplayName -match '^\[LOCKED\]') {
                $lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 145, 230, 165)
            } elseif ($item.UIDisplayName -match '^\[RUNNING\]') {
                $lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 175, 215, 250)
            } elseif ($item.UIDisplayName -match '^\[SAVED\]') {
                $lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
            } else {
                $lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 140, 148, 158)
            }

            [void]$listView.Items.Add($lvItem)
            $rIdx++
        }
        $listView.EndUpdate()
    }.GetNewClosure())
    &$refreshData
    $btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())

    $txtCustom = New-Object System.Windows.Forms.TextBox
    $txtCustom.Location = New-Object System.Drawing.Point(15, 555)
    $txtCustom.Size = New-Object System.Drawing.Size(250, 26)
    $txtCustom.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
    $txtCustom.ForeColor = [System.Drawing.Color]::White
    $txtCustom.BorderStyle = "FixedSingle"
    $txtCustom.Font = Get-UltixFont -Role "ModalInput"
    $txtCustom.Anchor = 'Bottom, Left'
    $btnAddExe = New-UltixButton -Parent $modal -Text "+ Add Custom .exe" -X 275 -Y 553 -Width 155 -Height 30 -RGB @(60, 60, 60)
    $btnAddExe.Anchor = 'Bottom, Left'
    $btnAddExe.Add_Click({
        $exe          = $txtCustom.Text.Trim()
        $invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
        $hasInvalid   = ($exe.IndexOfAny($invalidChars) -ge 0) -or ($exe -match '[\\/:]')
        $baseName     = if ($exe.Length -gt 4) { $exe.Substring(0, $exe.Length - 4) } else { "" }
        $isValidExe   = (-not [string]::IsNullOrWhiteSpace($exe)) -and
                        ($exe -match '(?i)\.exe$') -and
                        (-not [string]::IsNullOrWhiteSpace($baseName)) -and
                        ($baseName -notmatch '^\.+$') -and
                        (-not $hasInvalid)

        if ($isValidExe) {
            $configPath = "HKCU:\Software\WinUltix\AffinityLasso"
            try {
                Set-UltixRegValue -Path $configPath -Name $exe -Value 1 -Type DWord -Module "Z7_Hardware"
                $txtCustom.Text = ""
                &$refreshData
            } catch {
                Write-GUI "    [!] Failed to add custom Affinity target '${exe}': $($_.Exception.Message)"
                [void]([System.Windows.Forms.MessageBox]::Show("Failed to save custom executable:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error"))
            }
        } else {
            [void]([System.Windows.Forms.MessageBox]::Show("Enter a valid executable filename only (e.g. 'Discord.exe').`r`nMust end with .exe and cannot contain path separators (\, /, :) or invalid filename characters.", "Invalid Input", "OK", "Warning"))
        }
    }.GetNewClosure())

    $btnDelExe = New-UltixButton -Parent $modal -Text "- Remove Selected" -X 438 -Y 553 -Width 165 -Height 30 -RGB @(100, 60, 60)
    $btnDelExe.Anchor = 'Bottom, Left'
    $btnDelExe.Add_Click({
        $toRemove = @()
        foreach ($item in $listView.SelectedItems) {
            if ($item.Index -ge 0 -and $item.Index -lt $localData.Count) {
                $toRemove += $localData[$item.Index]
            }
        }
        if ($toRemove.Count -gt 0) {
            Remove-AppAffinity -SelectedItems $toRemove -Execute $true -KeepConfig $false
            &$refreshData
        }
    }.GetNewClosure())

    $getDelta = ({
        $apply = @(); $remove = @()
        for ($i = 0; $i -lt $listView.Items.Count; $i++) {
            $item = $localData[$i]
            $wasChecked = $item.IsDetected
            $isChecked = $listView.Items[$i].Checked
            if ($isChecked -and -not $wasChecked) { $apply += $item } elseif (-not $isChecked -and $wasChecked) { $remove += $item }
        }
        return @{ Apply = $apply; Remove = $remove }
    }.GetNewClosure())

    $btnSave = New-UltixButton -Parent $modal -Text "Save Roster" -X 15 -Y 594 -Width 150 -Height 38 -RGB @(60, 100, 150)
    $btnSave.Anchor = 'Bottom, Left'
    $btnSave.Add_Click({
        $delta = &$getDelta
        if ($delta.Apply.Count -gt 0) { Set-AppAffinity -SelectedItems $delta.Apply -Execute $false }
        if ($delta.Remove.Count -gt 0) { Remove-AppAffinity -SelectedItems $delta.Remove -Execute $false -KeepConfig $false }
        &$refreshData
    }.GetNewClosure())

    $btnEngage = New-UltixButton -Parent $modal -Text "ENGAGE (Lock)" -X 173 -Y 594 -Width 165 -Height 38 -RGB @(150, 60, 60)
    $btnEngage.Anchor = 'Bottom, Left'
    $btnEngage.Add_Click({
        $delta = &$getDelta
        if ($delta.Remove.Count -gt 0) { Remove-AppAffinity -SelectedItems $delta.Remove -Execute $true -KeepConfig $false }
        
        $allItems = @()
        for ($i = 0; $i -lt $listView.Items.Count; $i++) { if ($listView.Items[$i].Checked) { $allItems += $localData[$i] } }
        if ($allItems.Count -gt 0) { Set-AppAffinity -SelectedItems $allItems -Execute $true }
        &$refreshData 
    }.GetNewClosure())

    $btnRelease = New-UltixButton -Parent $modal -Text "RELEASE (Unlock)" -X 346 -Y 594 -Width 170 -Height 38 -RGB @(150, 100, 60)
    $btnRelease.Anchor = 'Bottom, Left'
    $btnRelease.Add_Click({
        Remove-AppAffinity -SelectedItems $localData -Execute $true -KeepConfig $true
        &$refreshData 
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 524 -Y 594 -Width 120 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $modal.Controls.AddRange(@($lblDesc, $listView, $txtCustom))
    try {
        [void]$modal.ShowOwnedDialog()
    } finally {
        $modal.Dispose()
    }
}

function Show-CPPCModal {
    param ([string]$Title, [string]$Description)

    $modal = New-UltixModalDialog -Title $Title -Width 700 -Height 520 -MinWidth 700 -MinHeight 520 -BorderStyle "Sizable" `
        -EngineeringNote "Click any CPPC setting above to inspect its hardware effect." `
        -EngineeringNoteTitle "ENGINEERING NOTE" -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 84 -EngineeringNoteY 334

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(654, 38)
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.Anchor = 'Top, Left, Right'

    $chkList = New-Object System.Windows.Forms.CheckedListBox
    $chkList.Location = New-Object System.Drawing.Point(15, 56)
    $chkList.Size = New-Object System.Drawing.Size(654, 270)
    $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
    $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $chkList.BorderStyle = "FixedSingle"
    $chkList.Font = Get-UltixFont -Role "GridMono"
    $chkList.CheckOnClick = $false
    $chkList.HorizontalScrollbar = $true
    $chkList.Anchor = 'Top, Bottom, Left, Right'

    $lblItemNote   = $modal.UltixNotePanel.Controls[$modal.UltixNotePanel.Controls.Count - 1]
    $localData     = New-Object System.Collections.ArrayList
    $asyncControls = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
    $uiState       = @{ PrevIdx = -1; ActiveMode = "" }

    $chkList.Add_SelectedIndexChanged({
        if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
            $lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
        }
    }.GetNewClosure())

    $renderAuditData = ({
        param([array]$AuditData, [int]$PreferredIndex = -1)
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $chkList.BeginUpdate()
        try {
            $chkList.Items.Clear()
            $localData.Clear()
            foreach ($item in $AuditData) {
                if ($null -eq $item) { continue }
                [void]$localData.Add($item)
                if (-not $item.IsDetected) {
                    [void]$chkList.Items.Add("[ UNHIDDEN ] " + $item.UIDisplayName, $false)
                } else {
                    [void]$chkList.Items.Add("[ HIDDEN ]   " + $item.UIDisplayName, $true)
                }
            }
        } finally {
            $chkList.EndUpdate()
        }
        if ($localData.Count -gt 0) {
            $targetIdx = if ($PreferredIndex -ge 0 -and $PreferredIndex -lt $localData.Count) { $PreferredIndex } else { 0 }
            $chkList.SelectedIndex = $targetIdx
            $lblItemNote.Text = [string]$localData[$targetIdx].Note
        } else {
            $lblItemNote.Text = "No CPPC power settings returned by powercfg.exe."
        }
    }.GetNewClosure())

    $refreshData = ({
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $uiState.PrevIdx = $chkList.SelectedIndex
        $chkList.Items.Clear()
        $localData.Clear()
        [void]$chkList.Items.Add("[ SCANNING ] Querying active CPPC powercfg values...", $false)
        $lblItemNote.Text = "Querying active power plan (EPP, Idle Demote, Idle Promote) in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            return @(Get-HardwareState_CPPC)
        } -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $auditData = @($output | Where-Object { $null -ne $_ })
            & $renderAuditData $auditData $uiState.PrevIdx
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $chkList.Items.Clear()
            [void]$chkList.Items.Add("[ ERROR ] Failed to query CPPC state.", $false)
            $lblItemNote.Text = "[ERROR] CPPC audit failed: $errText"
            Write-GUI "    [ERROR] CPPC background audit failed: $errText"
        }
    }.GetNewClosure())

    $runCppcModeAsync = ({
        param([string]$Mode)
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $uiState.PrevIdx    = $chkList.SelectedIndex
        $uiState.ActiveMode = $Mode
        $lblItemNote.Text   = "Executing CPPC $Mode (powercfg.exe + failsafe task) in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            param([string]$TargetMode)
            [void](Set-UltixCPPCState -Mode $TargetMode)
            return [PSCustomObject]@{
                AuditData = @(Get-HardwareState_CPPC)
            }
        } -Arguments @($Mode) -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $payload   = @($output | Where-Object { $null -ne $_ }) | Select-Object -Last 1
            $auditData = if ($null -ne $payload -and $null -ne $payload.AuditData) { @($payload.AuditData) } else { @() }
            & $renderAuditData $auditData $uiState.PrevIdx
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $lblItemNote.Text = "[ERROR] CPPC $($uiState.ActiveMode) failed: $errText"
            Write-GUI "    [ERROR] CPPC $($uiState.ActiveMode) background task failed: $errText"
            [void]([System.Windows.Forms.MessageBox]::Show("CPPC $($uiState.ActiveMode) failed:`r`n$errText", "CPPC Error", "OK", "Error"))
        }
    }.GetNewClosure())

    $btnUnhide = New-UltixButton -Parent $modal -Text "Unhide Checked" -X 15 -Y 428 -Width 155 -Height 38 -RGB @(60, 100, 150)
    $btnUnhide.Anchor = 'Bottom, Left'
    $btnUnhide.Add_Click({
        $toUnhide = @()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
            if ($i -lt $localData.Count -and $chkList.GetItemChecked($i)) { $toUnhide += $localData[$i] }
        }
        if ($toUnhide.Count -gt 0) { Invoke-ApplyCPPC -SelectedItems $toUnhide }
        &$refreshData
    }.GetNewClosure())

    $btnEngage = New-UltixButton -Parent $modal -Text "ENGAGE Max CPPC" -X 178 -Y 428 -Width 180 -Height 38 -RGB @(150, 60, 60)
    $btnEngage.Anchor = 'Bottom, Left'
    $btnEngage.Add_Click({
        & $runCppcModeAsync 'Engage'
    }.GetNewClosure())

    $btnRelease = New-UltixButton -Parent $modal -Text "RELEASE CPPC" -X 366 -Y 428 -Width 155 -Height 38 -RGB @(150, 100, 60)
    $btnRelease.Anchor = 'Bottom, Left'
    $btnRelease.Add_Click({
        & $runCppcModeAsync 'Release'
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 529 -Y 428 -Width 140 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    [void]$asyncControls.AddRange([System.Windows.Forms.Control[]]@($chkList, $btnUnhide, $btnEngage, $btnRelease))
    [void]$chkList.Items.Add("[ SCANNING ] Querying active CPPC powercfg values...", $false)

    $modal.Add_Shown({ &$refreshData }.GetNewClosure())
    $modal.Controls.AddRange(@($lblDesc, $chkList))
    try {
        [void]$modal.ShowOwnedDialog()
    } finally {
        $modal.Dispose()
    }
}

function Show-TimerModal {
    param ([string]$Title, [string]$Description)

    $modal = New-UltixModalDialog -Title $Title -Width 760 -Height 495 -MinWidth 760 -MinHeight 495 -BorderStyle "Sizable" `
        -EngineeringNote "Click any timer rule above to inspect its kernel/BCD effect." `
        -EngineeringNoteTitle "ENGINEERING NOTE" -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 82 -EngineeringNoteY 272

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(714, 38)
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.Anchor = 'Top, Left, Right'

    $lblWarning = New-Object System.Windows.Forms.Label
    $lblWarning.Text = "[!] BCD modifications require a system reboot to lock the TSC hardware timer."
    $lblWarning.UseMnemonic = $false
    $lblWarning.Location = New-Object System.Drawing.Point(15, 53)
    $lblWarning.Size = New-Object System.Drawing.Size(714, 20)
    $lblWarning.Font = Get-UltixFont -Role "ModalLabel"
    $lblWarning.ForeColor = [System.Drawing.Color]::Orange
    $lblWarning.Anchor = 'Top, Left, Right'

    $lblCurrentTimer = New-Object System.Windows.Forms.Label
    $lblCurrentTimer.UseMnemonic = $false
    $lblCurrentTimer.Location = New-Object System.Drawing.Point(15, 412)
    $lblCurrentTimer.Size = New-Object System.Drawing.Size(714, 22)
    $lblCurrentTimer.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblCurrentTimer.ForeColor = [System.Drawing.Color]::Yellow
    $lblCurrentTimer.Anchor = 'Bottom, Left, Right'

    $chkList = New-Object System.Windows.Forms.CheckedListBox
    $chkList.Location = New-Object System.Drawing.Point(15, 78)
    $chkList.Size = New-Object System.Drawing.Size(714, 188)
    $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
    $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $chkList.BorderStyle = "FixedSingle"
    $chkList.Font = Get-UltixFont -Role "GridMono"
    $chkList.CheckOnClick = $false
    $chkList.HorizontalScrollbar = $true
    $chkList.Anchor = 'Top, Bottom, Left, Right'

    $lblItemNote   = $modal.UltixNotePanel.Controls[$modal.UltixNotePanel.Controls.Count - 1]
    $localData     = New-Object System.Collections.ArrayList
    $testLockState = @{ IsLocked = $false }
    $asyncControls = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
    $uiState       = @{ PrevIdx = -1 }

    $chkList.Add_SelectedIndexChanged({
        if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
            $lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
        }
    }.GetNewClosure())

    $updateTimerLabel = ({
        param([System.Windows.Forms.Label]$Lbl)
        if ($null -eq $Lbl -or $Lbl.IsDisposed) { return }
        $tStats = Get-CurrentTimerResolution
        $modeTag = if ($testLockState.IsLocked) { " [0.5ms TEST ACTIVE]" } else { "" }
        $Lbl.Text = "LIVE TIMER (2Hz): $($tStats.CurrentMs) ms (Max precision: $($tStats.LimitMs) ms | Default: $($tStats.DefaultMs) ms)$modeTag"
        if ($tStats.CurrentMs -le 0.55) {
            $Lbl.ForeColor = [System.Drawing.Color]::LightGreen
        } elseif ($tStats.CurrentMs -le 1.05) {
            $Lbl.ForeColor = [System.Drawing.Color]::Yellow
        } else {
            $Lbl.ForeColor = [System.Drawing.Color]::OrangeRed
        }
    }.GetNewClosure())

    $renderAuditData = ({
        param([array]$AuditData, [int]$PreferredIndex = -1)
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $chkList.BeginUpdate()
        try {
            $chkList.Items.Clear()
            $localData.Clear()
            foreach ($item in $AuditData) {
                if ($null -eq $item) { continue }
                [void]$localData.Add($item)
                if ($item.IsOptimized) { [void]$chkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false) }
                else { [void]$chkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true) }
            }
        } finally {
            $chkList.EndUpdate()
        }
        if ($localData.Count -gt 0) {
            $targetIdx = if ($PreferredIndex -ge 0 -and $PreferredIndex -lt $localData.Count) { $PreferredIndex } else { 0 }
            $chkList.SelectedIndex = $targetIdx
            $lblItemNote.Text = [string]$localData[$targetIdx].Note
        } else {
            $lblItemNote.Text = "No timer rules returned by audit scanner."
        }
        &$updateTimerLabel $lblCurrentTimer
    }.GetNewClosure())

    $refreshData = ({
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $uiState.PrevIdx = $chkList.SelectedIndex
        $chkList.Items.Clear()
        $localData.Clear()
        [void]$chkList.Items.Add("[ SCANNING ] Querying BCD, HPET & kernel timer state...", $false)
        $lblItemNote.Text = "Auditing BCD timer flags (bcdedit.exe) and ACPI HPET state in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            return @(Get-HardwareState_Timer)
        } -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $auditData = @($output | Where-Object { $null -ne $_ })
            & $renderAuditData $auditData $uiState.PrevIdx
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $chkList.Items.Clear()
            [void]$chkList.Items.Add("[ ERROR ] Failed to query Timer/BCD state.", $false)
            $lblItemNote.Text = "[ERROR] Timer audit failed: $errText"
            Write-GUI "    [ERROR] Timer background audit failed: $errText"
        }
    }.GetNewClosure())

    &$updateTimerLabel $lblCurrentTimer

    $timerPoll = New-Object System.Windows.Forms.Timer
    $timerPoll.Interval = 500
    $timerPoll.Tag = @{
        Modal  = $modal
        Label  = $lblCurrentTimer
        Update = $updateTimerLabel
    }
    $timerPoll.Add_Tick({
        $ctx = $this.Tag
        if ($null -eq $ctx -or $ctx.Modal.IsDisposed -or $ctx.Label.IsDisposed) {
            $this.Stop()
            return
        }
        & $ctx.Update $ctx.Label
    })
    $timerPoll.Start()

    $btnEngage = New-UltixButton -Parent $modal -Text "Enforce 0.5ms & TSC" -X 15 -Y 362 -Width 185 -Height 38 -RGB @(150, 60, 60)
    $btnEngage.Anchor = 'Bottom, Left'
    $btnEngage.Add_Click({
        $applyQueue = @()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
            if ($i -lt $localData.Count -and $chkList.GetItemChecked($i)) { $applyQueue += $localData[$i] }
        }
        if ($applyQueue.Count -eq 0) {
            &$refreshData
            return
        }

        $uiState.PrevIdx = $chkList.SelectedIndex
        $lblItemNote.Text = "Applying timer, BCD (bcdedit.exe) and HPET (pnputil.exe) rules in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            param([array]$Queue)
            $res = Invoke-ApplyTimerTweaks -SelectedItems $Queue -PassThru
            return [PSCustomObject]@{
                Result    = $res
                AuditData = @(Get-HardwareState_Timer)
            }
        } -Arguments @(, [object[]]$applyQueue) -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $payload   = @($output | Where-Object { $null -ne $_ }) | Select-Object -Last 1
            $res       = if ($null -ne $payload) { $payload.Result } else { $null }
            $auditData = if ($null -ne $payload -and $null -ne $payload.AuditData) { @($payload.AuditData) } else { @() }
            & $renderAuditData $auditData $uiState.PrevIdx

            if ($null -ne $res -and $res.Failed -gt 0) {
                [void]([System.Windows.Forms.MessageBox]::Show("Applied $($res.Applied) timer rule(s), but $($res.Failed) failed.`r`nCheck the WinUltix log / Expert Console for details.", "Action Completed With Errors", "OK", "Warning"))
            } elseif ($null -ne $res -and $res.Applied -gt 0) {
                [void]([System.Windows.Forms.MessageBox]::Show("Hardware timers optimized. Reboot required for BCD changes.", "Action Completed", "OK", "Information"))
            } else {
                [void]([System.Windows.Forms.MessageBox]::Show("Selected timer settings are already in the target state.", "No Changes Needed", "OK", "Information"))
            }
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $lblItemNote.Text = "[ERROR] Timer apply failed: $errText"
            Write-GUI "    [ERROR] Timer apply background task failed: $errText"
            [void]([System.Windows.Forms.MessageBox]::Show("Failed to apply timer settings:`r`n$errText", "Timer Apply Error", "OK", "Error"))
        }
    }.GetNewClosure())

    $btnRevert = New-UltixButton -Parent $modal -Text "Restore Defaults" -X 208 -Y 362 -Width 155 -Height 38 -RGB @(100, 100, 100)
    $btnRevert.Anchor = 'Bottom, Left'
    $btnRevert.Add_Click({
        $uiState.PrevIdx = $chkList.SelectedIndex
        $lblItemNote.Text = "Restoring default OS timer flags (bcdedit.exe) and HPET (pnputil.exe) in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            $revertErrors = [System.Collections.Generic.List[string]]::new()
            $didChange    = $false

            $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel"
            try {
                $hadReg = ($null -ne (Get-ItemProperty -LiteralPath $regPath -Name "GlobalTimerResolutionRequests" -ErrorAction SilentlyContinue).GlobalTimerResolutionRequests)
                Remove-UltixRegItem -Path $regPath -Name "GlobalTimerResolutionRequests" -IgnoreMissing -Module "Z7_Hardware"
                if ($hadReg) { $didChange = $true }
            } catch {
                $revertErrors.Add("GlobalTimerResolutionRequests: $($_.Exception.Message)")
                Write-GUI "    [!] Failed to remove GlobalTimerResolutionRequests: $($_.Exception.Message)"
            }

            $bcdState = Get-UltixBcdTimerFlags
            foreach ($flag in @("disabledynamictick", "useplatformclock", "useplatformtick")) {
                if ($bcdState.EnumOk -and -not $bcdState.Present.Contains($flag)) {
                    continue
                }
                try {
                    $ec = Invoke-UltixExe -FilePath "bcdedit.exe" -Arguments @("/deletevalue", "{current}", $flag) -Module "Z7_Hardware"
                    if ($ec -ne 0) {
                        $revertErrors.Add("BCD ($flag): Exit $ec")
                        Write-GUI "    [!] bcdedit /deletevalue $flag failed (Exit: $ec)"
                    } else {
                        $didChange = $true
                    }
                } catch {
                    $revertErrors.Add("BCD ($flag): $($_.Exception.Message)")
                    Write-GUI "    [!] bcdedit /deletevalue $flag launch failed: $($_.Exception.Message)"
                }
            }

            $hpetRoot = "HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI\PNP0103"
            if (Test-Path -LiteralPath $hpetRoot) {
                $hpetSubs = @(Get-ChildItem -LiteralPath $hpetRoot -ErrorAction SilentlyContinue)
                try {
                    foreach ($sub in $hpetSubs) {
                        $hpetId = "ACPI\PNP0103\$($sub.PSChildName)"
                        if ([WinUltix.PnpTree]::IsDeviceDisabled($hpetId)) {
                            try {
                                $ec = Invoke-UltixExe -FilePath "pnputil.exe" -Arguments @("/enable-device", "$hpetId") -Module "Z7_Hardware"
                                if ($ec -ne 0 -and $ec -ne 3010) {
                                    $revertErrors.Add("HPET ($hpetId): pnputil Exit $ec")
                                    Write-GUI "    [!] pnputil /enable-device $hpetId failed (Exit: $ec)"
                                } else {
                                    $didChange = $true
                                }
                            } catch {
                                $revertErrors.Add("HPET ($hpetId): $($_.Exception.Message)")
                                Write-GUI "    [!] pnputil /enable-device $hpetId launch failed: $($_.Exception.Message)"
                            }
                        }
                    }
                } finally {
                    foreach ($sub in $hpetSubs) {
                        if ($null -ne $sub -and $sub -is [System.IDisposable]) { $sub.Dispose() }
                    }
                }
            }

            if ($didChange) {
                Set-UltixRebootRequired -Reason "BCD/Timer"
            }

            if ($revertErrors.Count -eq 0) {
                if ($didChange) {
                    Write-GUI " -> Reverted Timer Subsystem & BCD flags to OS defaults."
                } else {
                    Write-GUI " -> [SKIPPED] Timer Subsystem & BCD flags are already at OS defaults."
                }
            } else {
                Write-GUI " -> [!] Timer Revert completed with $($revertErrors.Count) error(s): $($revertErrors -join '; ')"
            }

            return [PSCustomObject]@{
                Errors    = @($revertErrors)
                DidChange = $didChange
                AuditData = @(Get-HardwareState_Timer)
            }
        } -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $payload   = @($output | Where-Object { $null -ne $_ }) | Select-Object -Last 1
            $errors    = if ($null -ne $payload -and $null -ne $payload.Errors) { @($payload.Errors) } else { @() }
            $didChange = if ($null -ne $payload) { [bool]$payload.DidChange } else { $false }
            $auditData = if ($null -ne $payload -and $null -ne $payload.AuditData) { @($payload.AuditData) } else { @() }
            & $renderAuditData $auditData $uiState.PrevIdx

            if ($errors.Count -eq 0) {
                if ($didChange) {
                    [void]([System.Windows.Forms.MessageBox]::Show("Default OS timer mechanisms and BCD values restored. HPET enabled. Reboot required.", "Revert Completed", "OK", "Information"))
                } else {
                    [void]([System.Windows.Forms.MessageBox]::Show("Timer subsystem and BCD flags are already at OS defaults. No changes were needed.", "Already At Defaults", "OK", "Information"))
                }
            } else {
                [void]([System.Windows.Forms.MessageBox]::Show("Timer revert finished with $($errors.Count) error(s):`r`n`r`n$($errors -join "`r`n")`r`n`r`nCheck the WinUltix log / Expert Console for details.", "Revert Completed With Errors", "OK", "Warning"))
            }
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $lblItemNote.Text = "[ERROR] Timer revert failed: $errText"
            Write-GUI "    [ERROR] Timer revert background task failed: $errText"
            [void]([System.Windows.Forms.MessageBox]::Show("Failed to restore default timer settings:`r`n$errText", "Timer Revert Error", "OK", "Error"))
        }
    }.GetNewClosure())

    $btnTestPulse = New-UltixButton -Parent $modal -Text "Test 0.5ms Lock" -X 371 -Y 362 -Width 155 -Height 38 -RGB @(45, 110, 65)
    $btnTestPulse.Anchor = 'Bottom, Left'
    $btnTestPulse.Add_Click({
        try {
            if (-not $testLockState.IsLocked) {
                [void](Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$true)" -Action {
                    $ntStatus = [WinUltix.NtDll]::SetTimerResolution(5000, $true)
                    if ($ntStatus -ne 0) {
                        throw ("NtSetTimerResolution(5000, true) failed (NTSTATUS: 0x{0:X8})" -f $ntStatus)
                    }
                } -SuccessOutput "Engaged 0.5ms (5000 x 100ns) kernel timer lock" -Module "Z7_Hardware")
                $testLockState.IsLocked = $true
                $this.Text = "Stop 0.5ms Test"
                $this.BackColor = [System.Drawing.Color]::FromArgb(255, 160, 90, 40)
                Write-GUI " -> Engaged live NtSetTimerResolution(5000) 0.5ms kernel clock test."
            } else {
                [void](Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$false)" -Action {
                    $ntStatus = [WinUltix.NtDll]::SetTimerResolution(5000, $false)
                    if ($ntStatus -ne 0) {
                        throw ("NtSetTimerResolution(5000, false) failed (NTSTATUS: 0x{0:X8})" -f $ntStatus)
                    }
                } -SuccessOutput "Released 0.5ms kernel timer lock" -Module "Z7_Hardware")
                $testLockState.IsLocked = $false
                $this.Text = "Test 0.5ms Lock"
                $this.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 110, 65)
                Write-GUI " -> Released 0.5ms kernel clock test lock."
            }
        } catch {
            Write-GUI "    [ERROR] 0.5ms timer test toggle failed: $($_.Exception.Message)"
            [void]([System.Windows.Forms.MessageBox]::Show("Failed to toggle 0.5ms kernel timer resolution:`r`n$($_.Exception.Message)", "Timer Resolution Error", "OK", "Error"))
        }
        &$updateTimerLabel $lblCurrentTimer
    }.GetNewClosure())

    $btnRefresh = New-UltixButton -Parent $modal -Text "Refresh" -X 534 -Y 362 -Width 95 -Height 38 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Bottom, Left'
    $btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 637 -Y 362 -Width 92 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    [void]$asyncControls.AddRange([System.Windows.Forms.Control[]]@($chkList, $btnEngage, $btnRevert, $btnRefresh))
    [void]$chkList.Items.Add("[ SCANNING ] Querying BCD, HPET & kernel timer state...", $false)

    $modal.Add_Shown({ &$refreshData }.GetNewClosure())
    $modal.Controls.AddRange(@($lblDesc, $lblWarning, $chkList, $lblCurrentTimer))
    try {
        [void]$modal.ShowOwnedDialog()
    } finally {
        if ($testLockState.IsLocked) {
            try {
                [void](Invoke-UltixStep -Command "[WinUltix.NtDll]::SetTimerResolution(5000, `$false)" -Action {
                    $ntStatus = [WinUltix.NtDll]::SetTimerResolution(5000, $false)
                    if ($ntStatus -ne 0) {
                        throw ("NtSetTimerResolution(5000, false) failed (NTSTATUS: 0x{0:X8})" -f $ntStatus)
                    }
                } -SuccessOutput "Released 0.5ms kernel timer lock on modal close" -Module "Z7_Hardware")
                Write-GUI " -> Released 0.5ms kernel clock test lock (Modal closed)."
            } catch {
                Write-GUI "    [!] Failed to release 0.5ms kernel clock test lock on close: $($_.Exception.Message)"
            }
        }
        $timerPoll.Stop()
        $timerPoll.Dispose()
        $modal.Dispose()
    }
}

function Show-NVMeModal {
    param ([string]$Title, [string]$Description)

    $modal = New-UltixModalDialog -Title $Title -Width 680 -Height 460 -MinWidth 680 -MinHeight 460 -BorderStyle "Sizable" `
        -EngineeringNote "Click any I/O or memory rule above to inspect its hardware effect." `
        -EngineeringNoteTitle "ENGINEERING NOTE" -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 92 -EngineeringNoteY 258

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(634, 38)
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.Anchor = 'Top, Left, Right'

    $lblWarning = New-Object System.Windows.Forms.Label
    $lblWarning.Text = "[!] System reboot is strictly required to apply PCI bus and NVMe driver changes."
    $lblWarning.UseMnemonic = $false
    $lblWarning.Location = New-Object System.Drawing.Point(15, 52)
    $lblWarning.Size = New-Object System.Drawing.Size(634, 20)
    $lblWarning.Font = Get-UltixFont -Role "ModalLabel"
    $lblWarning.ForeColor = [System.Drawing.Color]::Orange
    $lblWarning.Anchor = 'Top, Left, Right'

    $chkList = New-Object System.Windows.Forms.CheckedListBox
    $chkList.Location = New-Object System.Drawing.Point(15, 76)
    $chkList.Size = New-Object System.Drawing.Size(634, 174)
    $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
    $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $chkList.BorderStyle = "FixedSingle"
    $chkList.Font = Get-UltixFont -Role "GridMono"
    $chkList.CheckOnClick = $false
    $chkList.HorizontalScrollbar = $true
    $chkList.Anchor = 'Top, Bottom, Left, Right'

    $lblItemNote    = $modal.UltixNotePanel.Controls[$modal.UltixNotePanel.Controls.Count - 1]
    $localData      = New-Object System.Collections.ArrayList
    $mmSessionState = @{ Verified = $null }
    $asyncControls  = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
    $uiState        = @{ PrevIdx = -1 }

    $chkList.Add_SelectedIndexChanged({
        if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
            $lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
        }
    }.GetNewClosure())

    $renderAuditData = ({
        param([array]$AuditData, [int]$PreferredIndex = -1)
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $chkList.BeginUpdate()
        try {
            $chkList.Items.Clear()
            $localData.Clear()
            foreach ($item in $AuditData) {
                if ($null -eq $item) { continue }
                [void]$localData.Add($item)
                if ($item.State -eq "SysMainDisabled") {
                    if ($mmSessionState.Verified -eq "Enabled") {
                        [void]$chkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName + " [SysMain OFF]", $false)
                    } elseif ($mmSessionState.Verified -eq "Disabled") {
                        [void]$chkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName + " [SysMain OFF]", $false)
                    } else {
                        [void]$chkList.Items.Add("[ SYSMAIN OFF ] " + $item.UIDisplayName, $false)
                    }
                } elseif ($item.State -eq "Unavailable") {
                    [void]$chkList.Items.Add("[ UNAVAILABLE ] " + $item.UIDisplayName, $false)
                } elseif ($item.IsOptimized) {
                    [void]$chkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false)
                } else {
                    [void]$chkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true)
                }
            }
        } finally {
            $chkList.EndUpdate()
        }
        if ($localData.Count -gt 0) {
            $targetIdx = if ($PreferredIndex -ge 0 -and $PreferredIndex -lt $localData.Count) { $PreferredIndex } else { 0 }
            $chkList.SelectedIndex = $targetIdx
            $lblItemNote.Text = [string]$localData[$targetIdx].Note
        } else {
            $lblItemNote.Text = "No I/O or memory rules returned by audit scanner."
        }
    }.GetNewClosure())

    $refreshData = ({
        if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
        $uiState.PrevIdx = $chkList.SelectedIndex
        $chkList.Items.Clear()
        $localData.Clear()
        [void]$chkList.Items.Add("[ SCANNING ] Querying PCIe ASPM, StorNVMe & MMAgent state...", $false)
        $lblItemNote.Text = "Auditing PCIe ASPM, StorNVMe APST and MMAgent compression in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            return @(Get-HardwareState_NVMe)
        } -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $auditData = @($output | Where-Object { $null -ne $_ })
            & $renderAuditData $auditData $uiState.PrevIdx
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $chkList.Items.Clear()
            [void]$chkList.Items.Add("[ ERROR ] Failed to query I/O & MMAgent state.", $false)
            $lblItemNote.Text = "[ERROR] NVMe/MMAgent audit failed: $errText"
            Write-GUI "    [ERROR] NVMe/MMAgent background audit failed: $errText"
        }
    }.GetNewClosure())

    $btnEngage = New-UltixButton -Parent $modal -Text "Disable Power States" -X 15 -Y 360 -Width 195 -Height 38 -RGB @(150, 60, 60)
    $btnEngage.Anchor = 'Bottom, Left'
    $btnEngage.Add_Click({
        $applyQueue = @()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
            if ($i -lt $localData.Count -and $chkList.GetItemChecked($i)) { $applyQueue += $localData[$i] }
        }
        if ($applyQueue.Count -eq 0) {
            &$refreshData
            return
        }

        $uiState.PrevIdx = $chkList.SelectedIndex
        $lblItemNote.Text = "Applying PCIe ASPM, StorNVMe APST and MMAgent settings in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            param([array]$Queue)
            $res = Invoke-ApplyNVMeTweaks -SelectedItems $Queue -PassThru
            return [PSCustomObject]@{
                Result    = $res
                AuditData = @(Get-HardwareState_NVMe)
            }
        } -Arguments @(, [object[]]$applyQueue) -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $payload   = @($output | Where-Object { $null -ne $_ }) | Select-Object -Last 1
            $res       = if ($null -ne $payload) { $payload.Result } else { $null }
            $auditData = if ($null -ne $payload -and $null -ne $payload.AuditData) { @($payload.AuditData) } else { @() }

            if ($null -ne $res -and -not [string]::IsNullOrWhiteSpace($res.MmVerified)) {
                $mmSessionState.Verified = $res.MmVerified
            }
            & $renderAuditData $auditData $uiState.PrevIdx

            if ($null -ne $res -and $res.Failed -gt 0) {
                [void]([System.Windows.Forms.MessageBox]::Show("Applied $($res.Applied) I/O or Memory rule(s), but $($res.Failed) failed.`r`nCheck the WinUltix log / Expert Console for details.", "Optimization Completed With Errors", "OK", "Warning"))
            } else {
                [void]([System.Windows.Forms.MessageBox]::Show("Selected I/O and Memory optimizations applied.`r`nReboot is required for PCIe/NVMe bus changes.", "Optimization Completed", "OK", "Information"))
            }
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $lblItemNote.Text = "[ERROR] NVMe/MMAgent apply failed: $errText"
            Write-GUI "    [ERROR] NVMe/MMAgent apply background task failed: $errText"
            [void]([System.Windows.Forms.MessageBox]::Show("Failed to apply I/O and Memory optimizations:`r`n$errText", "Optimization Error", "OK", "Error"))
        }
    }.GetNewClosure())

    $btnRevert = New-UltixButton -Parent $modal -Text "Restore OS Defaults" -X 218 -Y 360 -Width 185 -Height 38 -RGB @(100, 100, 100)
    $btnRevert.Anchor = 'Bottom, Left'
    $btnRevert.Add_Click({
        $uiState.PrevIdx = $chkList.SelectedIndex
        $lblItemNote.Text = "Restoring default PCIe ASPM, StorNVMe APST and MMAgent settings in background thread..."

        Invoke-AsyncTask -ScriptBlock {
            $revertErrors          = [System.Collections.Generic.List[string]]::new()
            $busChanged            = $false
            $smTemporarilyUnlocked = $false
            $mmVerified            = $null

            $pciPath = "HKLM:\SYSTEM\CurrentControlSet\Services\PCI\Parameters"
            try {
                $hadAspm = ($null -ne (Get-ItemProperty -LiteralPath $pciPath -Name "DisableASPM" -ErrorAction SilentlyContinue).DisableASPM)
                Remove-UltixRegItem -Path $pciPath -Name "DisableASPM" -IgnoreMissing -Module "Z7_Hardware"
                if ($hadAspm) { $busChanged = $true }
            } catch {
                $revertErrors.Add("DisableASPM: $($_.Exception.Message)")
                Write-GUI "    [!] Failed to remove PCI DisableASPM: $($_.Exception.Message)"
            }

            $nvmePath = "HKLM:\SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device"
            try {
                $hadIdle = ($null -ne (Get-ItemProperty -LiteralPath $nvmePath -Name "IdlePowerMode" -ErrorAction SilentlyContinue).IdlePowerMode)
                Remove-UltixRegItem -Path $nvmePath -Name "IdlePowerMode" -IgnoreMissing -Module "Z7_Hardware"
                if ($hadIdle) { $busChanged = $true }
            } catch {
                $revertErrors.Add("IdlePowerMode: $($_.Exception.Message)")
                Write-GUI "    [!] Failed to remove StorNVMe IdlePowerMode: $($_.Exception.Message)"
            }

            $mmRes = Set-UltixMemoryCompression -Mode Enable -Module "Z7_Hardware"
            $smTemporarilyUnlocked = $mmRes.WasSysMainUnlocked
            if (-not [string]::IsNullOrEmpty($mmRes.ActionError)) {
                $revertErrors.Add("MMAgent: $($mmRes.ActionError)")
                Write-GUI "    [!] Failed to restore System Memory Compression (MMAgent): $($mmRes.ActionError)"
            } else {
                $mmVerified = $mmRes.VerifiedState
            }
            if (-not [string]::IsNullOrEmpty($mmRes.RelockError)) {
                $revertErrors.Add("SysMain re-lock: $($mmRes.RelockError)")
                Write-GUI "    [!] Failed to re-lock SysMain after MMAgent revert: $($mmRes.RelockError)"
            }

            if ($busChanged) {
                Set-UltixRebootRequired -Reason "PCIe/NVMe"
            }

            if ($revertErrors.Count -eq 0) {
                Write-GUI " -> Restored default PCI ASPM, StorNVMe APST, and MMAgent settings."
            } else {
                Write-GUI " -> [!] I/O & Memory Revert completed with $($revertErrors.Count) error(s): $($revertErrors -join '; ')"
            }

            return [PSCustomObject]@{
                Errors             = @($revertErrors)
                MmVerified         = $mmVerified
                WasSysMainUnlocked = $smTemporarilyUnlocked
                AuditData          = @(Get-HardwareState_NVMe)
            }
        } -ControlsToDisable $asyncControls.ToArray() -OnComplete {
            param($output)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $payload    = @($output | Where-Object { $null -ne $_ }) | Select-Object -Last 1
            $errors     = if ($null -ne $payload -and $null -ne $payload.Errors) { @($payload.Errors) } else { @() }
            $smUnlocked = if ($null -ne $payload) { [bool]$payload.WasSysMainUnlocked } else { $false }
            $auditData  = if ($null -ne $payload -and $null -ne $payload.AuditData) { @($payload.AuditData) } else { @() }

            if ($null -ne $payload -and -not [string]::IsNullOrWhiteSpace($payload.MmVerified)) {
                $mmSessionState.Verified = $payload.MmVerified
            }
            & $renderAuditData $auditData $uiState.PrevIdx

            if ($errors.Count -eq 0) {
                $mmSuffix = if ($smUnlocked) { "`r`nNote: SysMain was re-locked (Start=4), so Memory Compression stays dormant until SysMain is re-enabled." } else { "" }
                [void]([System.Windows.Forms.MessageBox]::Show("Standard PCI/NVMe drivers and Memory Compression restored. Reboot is required to apply bus changes.$mmSuffix", "Revert Completed", "OK", "Information"))
            } else {
                [void]([System.Windows.Forms.MessageBox]::Show("Revert finished with $($errors.Count) error(s):`r`n`r`n$($errors -join "`r`n")`r`n`r`nCheck the WinUltix log / Expert Console for details.", "Revert Completed With Errors", "OK", "Warning"))
            }
        } -OnError {
            param($err)
            if ($modal.IsDisposed -or $chkList.IsDisposed) { return }
            $errText = if ($err -is [System.Exception]) { $err.Message } elseif ($null -ne $err) { [string]$err } else { "Unknown error" }
            $lblItemNote.Text = "[ERROR] NVMe/MMAgent revert failed: $errText"
            Write-GUI "    [ERROR] NVMe/MMAgent revert background task failed: $errText"
            [void]([System.Windows.Forms.MessageBox]::Show("Failed to restore default I/O and Memory settings:`r`n$errText", "Revert Error", "OK", "Error"))
        }
    }.GetNewClosure())

    $btnRefresh = New-UltixButton -Parent $modal -Text "Refresh Audit" -X 411 -Y 360 -Width 135 -Height 38 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Bottom, Left'
    $btnRefresh.Add_Click({
        $mmSessionState.Verified = $null
        &$refreshData
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 554 -Y 360 -Width 95 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    [void]$asyncControls.AddRange([System.Windows.Forms.Control[]]@($chkList, $btnEngage, $btnRevert, $btnRefresh))
    [void]$chkList.Items.Add("[ SCANNING ] Querying PCIe ASPM, StorNVMe & MMAgent state...", $false)

    $modal.Add_Shown({ &$refreshData }.GetNewClosure())
    $modal.Controls.AddRange(@($lblDesc, $lblWarning, $chkList))
    try {
        [void]$modal.ShowOwnedDialog()
    } finally {
        $modal.Dispose()
    }
}

# ------------------------------------------
# Z7: QUANTUM SCHEDULER MATRIX (WIN32PRIORITYSEPARATION LIVE TUNER)
# ------------------------------------------
function Get-QuantumSchedulerInfo {
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
    $rawVal  = (Get-ItemProperty -LiteralPath $regPath -Name "Win32PrioritySeparation" -ErrorAction SilentlyContinue).Win32PrioritySeparation
    if ($null -eq $rawVal) { $rawVal = 2 }

    $lenBits   = ($rawVal -shr 4) -band 3
    $varBits   = ($rawVal -shr 2) -band 3
    $boostBits = $rawVal -band 3

    $lenStr = switch ($lenBits) {
        2 { "Short Quantum (Low Input Latency)" }
        1 { "Long Quantum (High Throughput / Workstation)" }
        default { "OS Default (Short on Client SKU)" }
    }
    $varStr = switch ($varBits) {
        1 { "Variable (Foreground Boosted vs Background)" }
        2 { "Fixed (Equal Determinism Across Threads)" }
        default { "OS Default (Variable on Client SKU)" }
    }
    $boostStr = switch ($boostBits) {
        2 { "3:1 Foreground Ratio (Max Gaming Boost)" }
        1 { "2:1 Foreground Ratio (Moderate Boost)" }
        default { "1:1 Equal Slice (No Foreground Bias)" }
    }

    $binStr = [Convert]::ToString(([int]$rawVal -band 0x3F), 2).PadLeft(6, '0')
    $bitFormatted = "$($binStr.Substring(0,2))|$($binStr.Substring(2,2))|$($binStr.Substring(4,2))"

    return [PSCustomObject]@{
        DecimalValue = [int]$rawVal
        HexValue     = ("0x{0:X2}" -f [int]$rawVal)
        BitMask      = $bitFormatted
        LengthDesc   = $lenStr
        VarDesc      = $varStr
        BoostDesc    = $boostStr
    }
}

function Show-QuantumSchedulerModal {
    $modal = New-UltixModalDialog -Title "WinUltix - Quantum Scheduler Matrix (Win32PrioritySeparation)" `
        -Width 760 -Height 520 -MinWidth 760 -MinHeight 520 -BorderStyle "FixedDialog" `
        -EngineeringNote "Select a quantum profile above to inspect its scheduler behavior." `
        -EngineeringNoteTitle "ENGINEERING NOTE" -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 96 -EngineeringNoteY 315

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = "Modifies HKLM\...\PriorityControl\Win32PrioritySeparation. The Windows kernel (PsChangeQuantumTable) applies changes INSTANTLY in real time without a reboot, allowing live A/B testing in games."
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(714, 38)
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"

    $lblTelemetry = New-Object System.Windows.Forms.Label
    $lblTelemetry.UseMnemonic = $false
    $lblTelemetry.Location = New-Object System.Drawing.Point(15, 55)
    $lblTelemetry.Size = New-Object System.Drawing.Size(714, 72)
    $lblTelemetry.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
    $lblTelemetry.ForeColor = [System.Drawing.Color]::LightGreen
    $lblTelemetry.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblTelemetry.BorderStyle = "FixedSingle"
    $lblTelemetry.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 6)

    $profiles = @(
        [PSCustomObject]@{ Value = 38; Hex = "0x26"; Name = "0x26 (38 dec) | Short | Variable | 3:1 Foreground Boost [Competitive FPS]"; Desc = "Fastest context switching + 3x CPU time slice for the active game window. Best for CS2, Valorant, Overwatch, and Apex." }
        [PSCustomObject]@{ Value = 40; Hex = "0x28"; Name = "0x28 (40 dec) | Short | Fixed    | 1:1 Equal Slice      [WinUltix Heavy Default]"; Desc = "Deterministic fixed quantum. Prevents foreground render threads from starving audio (audiodg) or worker threads in UE5/heavy titles." }
        [PSCustomObject]@{ Value = 42; Hex = "0x2A"; Name = "0x2A (42 dec) | Short | Fixed    | 3:1 Hybrid Matrix    [Enthusiast Low-Jitter]"; Desc = "Combines Fixed quantum bitmask (10) with maximum quantum table index (10). Popular among competitive latency tuners." }
        [PSCustomObject]@{ Value = 22; Hex = "0x16"; Name = "0x16 (22 dec) | Long  | Variable | 3:1 Foreground Boost [Cache-Heavy Simulators]"; Desc = "Longer execution slices reduce context-switch L1/L2 cache flushes. Useful in MSFS, Tarkov, or strategy sims." }
        [PSCustomObject]@{ Value = 2;  Hex = "0x02"; Name = "0x02 (2 dec)  | OS Default       | 3:1 Standard Client  [Windows 11 Factory]"; Desc = "Standard Windows 11 out-of-the-box scheduler behavior (6:2 quantum ticks)." }
    )

    $listBox = New-Object System.Windows.Forms.ListBox
    $listBox.Location = New-Object System.Drawing.Point(15, 140)
    $listBox.Size = New-Object System.Drawing.Size(714, 165)
    $listBox.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
    $listBox.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $listBox.BorderStyle = "FixedSingle"
    $listBox.Font = Get-UltixFont -Role "GridMono"
    foreach ($p in $profiles) { [void]$listBox.Items.Add($p.Name) }

    $lblDetail = $modal.UltixNotePanel.Controls[$modal.UltixNotePanel.Controls.Count - 1]

    $refreshInfo = ({
        $info = Get-QuantumSchedulerInfo
        $lblTelemetry.Text = "ACTIVE KERNEL STATE : $($info.HexValue) ($($info.DecimalValue) dec) | 6-Bit Mask (AA|BB|CC): [$($info.BitMask)]`r`n" +
                             "QUANTUM LENGTH      : $($info.LengthDesc)`r`n" +
                             "SCHEDULER MODE      : $($info.VarDesc) | $($info.BoostDesc)"
        for ($i = 0; $i -lt $profiles.Count; $i++) {
            if ($profiles[$i].Value -eq $info.DecimalValue) {
                $listBox.SelectedIndex = $i
                break
            }
        }
    }.GetNewClosure())

    $listBox.Add_SelectedIndexChanged({
        if ($listBox.SelectedIndex -ge 0) {
            $lblDetail.Text = $profiles[$listBox.SelectedIndex].Desc
        }
    }.GetNewClosure())

    &$refreshInfo
    if ($listBox.SelectedIndex -lt 0) { $listBox.SelectedIndex = 0 }

    $btnApply = New-UltixButton -Parent $modal -Text "Apply Selected Quantum (Live)" -X 15 -Y 425 -Width 295 -Height 38 -RGB @(150, 60, 60)
    $btnApply.Add_Click({
        if ($listBox.SelectedIndex -lt 0) { return }
        $sel = $profiles[$listBox.SelectedIndex]
        try {
            Set-UltixRegValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -Name "Win32PrioritySeparation" -Value $sel.Value -Type DWord -Module "Z7_Hardware"
            Write-GUI " -> [LIVE QUANTUM] Enforced Win32PrioritySeparation = $($sel.Hex) ($($sel.Value) dec) [$($sel.Name)]"
        } catch {
            Write-GUI "    [!] [LIVE QUANTUM] Failed to enforce Win32PrioritySeparation = $($sel.Hex): $($_.Exception.Message)"
            [System.Windows.Forms.MessageBox]::Show("Failed to write Win32PrioritySeparation:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error")
        }
        &$refreshInfo
    }.GetNewClosure())

    $btnReset = New-UltixButton -Parent $modal -Text "Restore Factory (0x02)" -X 320 -Y 425 -Width 215 -Height 38 -RGB @(60, 100, 150)
    $btnReset.Add_Click({
        try {
            Set-UltixRegValue -Path "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl" -Name "Win32PrioritySeparation" -Value 2 -Type DWord -Module "Z7_Hardware"
            Write-GUI " -> [LIVE QUANTUM] Restored factory Win32PrioritySeparation = 0x02 (2 dec)."
        } catch {
            Write-GUI "    [!] [LIVE QUANTUM] Failed to restore factory Win32PrioritySeparation (0x02): $($_.Exception.Message)"
            [System.Windows.Forms.MessageBox]::Show("Failed to restore Win32PrioritySeparation:`r`n$($_.Exception.Message)", "Registry Write Error", "OK", "Error")
        }
        &$refreshInfo
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 609 -Y 425 -Width 120 -Height 38 -RGB @(60, 60, 60)
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $modal.Controls.AddRange(@($lblDesc, $lblTelemetry, $listBox))
    try {
        [void]$modal.ShowOwnedDialog()
    } finally {
        $modal.Dispose()
    }
}

# ------------------------------------------
# Z7: UI INITIALIZATION (PRE-FLIGHT HEADER + 2-COLUMN HARDWARE COCKPIT)
# ------------------------------------------
function Initialize-Z7UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tab = New-Object System.Windows.Forms.TabPage
    $tab.Text = "Hardware"
    $tab.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $topo = Get-CPUTopologyProfile

    # --- SECTION 1: PRE-FLIGHT CPU TOPOLOGY & P-STATE CONTROL ---
    $lblPreFlight = New-Object System.Windows.Forms.Label
    $lblPreFlight.Text = "Pre-Flight CPU Affinity & CPPC P-State Control"
    $lblPreFlight.AccessibleName = "SectionHeader"
    $lblPreFlight.UseMnemonic = $false
    $lblPreFlight.Location = New-Object System.Drawing.Point(15, 14)
    $lblPreFlight.Size = New-Object System.Drawing.Size(380, 20)
    $lblPreFlight.ForeColor = [System.Drawing.Color]::DarkGray
    $lblPreFlight.Font = Get-UltixFont -Role "SectionHeader"

    if ($topo.IsSupported) {
        [void](New-UltixButton -Parent $tab -X 15 -Y 36 -Width 240 -Height 40 -RGB @(135, 50, 50) `
            -Text "Affinity Lasso (CPU Core Lock)" `
            -Description "Lock background apps to specific cores ($($topo.CoreDesc)) to free up prime gaming cores." `
            -OnClick ({ Show-AffinityModal "Affinity Lasso - $($topo.Label)" "Lock background processes to $($topo.CoreDesc) with BelowNormal priority." }.GetNewClosure()))
    } else {
        $btnAffinity = New-UltixButton -Parent $tab -X 15 -Y 36 -Width 240 -Height 40 -RGB @(45, 45, 48) `
            -ForeColor ([System.Drawing.Color]::DarkGray) `
            -Text "Affinity Lasso (Requires 6+ Cores)" `
            -Description "Affinity Lasso is disabled on 2-Core and 4-Core CPUs because locking background threads leaves too few cores for games."
        $btnAffinity.Enabled = $false
    }

    [void](New-UltixButton -Parent $tab -X 15 -Y 86 -Width 240 -Height 40 -RGB @(55, 58, 64) `
        -Text "CPPC P-State Unhider" `
        -Description "Unhide and manage advanced AMD/Intel CPPC power states with an automatic SYSTEM Dead Man's Switch." `
        -OnClick { Show-CPPCModal "CPPC Management" "Unhide advanced power plan settings (EPP, Demote, Promote)." })

    [void](New-UltixButton -Parent $tab -X 265 -Y 36 -Width 120 -Height 90 -RGB @(45, 85, 125) `
        -Text "Generate Pre-Flight Shortcut" `
        -Description "Create a desktop shortcut to instantly toggle CPU Affinity Lasso and Max CPPC rules right before launching a game." `
        -OnClick { New-PreFlightShortcut })

    # --- SECTION 2A: LOW-LATENCY KERNEL & BUS TUNERS (REVERSIBLE) ---
    $lblTuners = New-Object System.Windows.Forms.Label
    $lblTuners.Text = "Kernel, Bus & Latency Tuners (Backup & Revert)"
    $lblTuners.AccessibleName = "SectionHeader"
    $lblTuners.UseMnemonic = $false
    $lblTuners.Location = New-Object System.Drawing.Point(15, 136)
    $lblTuners.Size = New-Object System.Drawing.Size(370, 19)
    $lblTuners.ForeColor = [System.Drawing.Color]::DarkGray
    $lblTuners.Font = Get-UltixFont -Role "SectionHeader"

    # Row 1 (Y = 157)
    [void](New-UltixButton -Parent $tab -X 15 -Y 157 -Width 180 -Height 38 -RGB @(55, 58, 64) `
        -Text "Quantum Scheduler Matrix" `
        -Description "[LIVE / NO REBOOT] Win32PrioritySeparation quantum tuner (0x26, 0x28, 0x2A, 0x16, 0x02). Applies instantly for live A/B testing in games." `
        -OnClick { Show-QuantumSchedulerModal })

    [void](New-UltixButton -Parent $tab -X 205 -Y 157 -Width 180 -Height 38 -RGB @(55, 58, 64) `
        -Text "MSI & IRQ Affinity Enforcer" `
        -Description "[REBOOT REQUIRED + LIVE ETW] Force PCI MSI mode, set Interrupt Priority, offload GPU/NIC IRQs from Core 0, and profile live kernel .sys DPC load." `
        -OnClick { Show-MsiModal "MSI & IRQ Affinity Enforcer" "Force PCI devices into MSI mode, adjust interrupt priority, and offload high-DPC drivers (GPU/NIC) from Core 0." })

    # Row 2 (Y = 201)
    [void](New-UltixButton -Parent $tab -X 15 -Y 201 -Width 180 -Height 38 -RGB @(55, 58, 64) `
        -Text "System Timer & TSC (0.5ms)" `
        -Description "[REBOOT REQUIRED] Fix Windows 11 global 0.5ms timer requests, disable Dynamic Tick/HPET, and verify live timer resolution at 2Hz." `
        -OnClick { Show-TimerModal "Timer Resolution Subsystem" "Enable legacy 0.5ms requests globally and stabilize DPC latency." })

    [void](New-UltixButton -Parent $tab -X 205 -Y 201 -Width 180 -Height 38 -RGB @(55, 58, 64) `
        -Text "I/O & Memory Optimizer" `
        -Description "[REBOOT REQUIRED / LIVE MMAGENT] Disable PCIe ASPM, StorNVMe APST sleep states, and System Memory Compression to eliminate micro-stutters." `
        -OnClick { Show-NVMeModal "I/O & Memory Optimizer" "Prevent NVMe and PCIe bus from entering low-power states (D3hot/L1.2) and disable RAM compression." })

    # Row 3 (Y = 245 - Full Width)
    [void](New-UltixButton -Parent $tab -X 15 -Y 245 -Width 370 -Height 36 -RGB @(55, 58, 64) `
        -Text "Network NDIS & TCP Latency Tuner" `
        -Description "[ADAPTER RESTART] Tune low-latency NDIS properties (Interrupt Moderation, EEE, Flow Control), TCPNoDelay, RSS/RSC/LSO with full backup & revert." `
        -OnClick { Show-NetworkModal "Network Optimizer" "Disable flow control, power saving, interrupt moderation, and enforce TCPNoDelay." })

    # --- SECTION 2B: READ-ONLY HARDWARE DIAGNOSTICS ---
    $lblDiag = New-Object System.Windows.Forms.Label
    $lblDiag.Text = "Hardware Diagnostics (Read-Only / Safe to Scan)"
    $lblDiag.AccessibleName = "SectionHeader"
    $lblDiag.UseMnemonic = $false
    $lblDiag.Location = New-Object System.Drawing.Point(15, 289)
    $lblDiag.Size = New-Object System.Drawing.Size(370, 19)
    $lblDiag.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblDiag.Font = Get-UltixFont -Role "SectionHeader"

    # Row 4 (Y = 310)
    [void](New-UltixButton -Parent $tab -X 15 -Y 310 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "USB XHCI Topology Map" `
        -Description "[READ-ONLY DIAGNOSTIC] Maps physical USB XHCI controllers to CPU Direct PCIe lanes vs Chipset PCH bridges and flags Mouse/DAC/VR contention." `
        -OnClick { Show-UsbTopologyModal })

    [void](New-UltixButton -Parent $tab -X 205 -Y 310 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "WHEA OC Error Decoder" `
        -Description "[READ-ONLY DIAGNOSTIC] Scans System Event Logs for CPU/FCLK/DDR5/PCIe instability, maps APIC IDs to physical cores, and inspects raw MCA logs." `
        -OnClick { Show-WHEAModal "WHEA Logger" "Analyze hardware errors to find unstable CPU cores, FCLK, DDR5 timings, or PCIe links." })

    # --- SECTION 3: LIVE KERNEL INTERRUPT / DPC TELEMETRY PANEL (Y = 365) ---
    $lblDpcHeader = New-Object System.Windows.Forms.Label
    $lblDpcHeader.Text = "Live Kernel Interrupt & DPC Monitor (ntdll.dll)"
    $lblDpcHeader.AccessibleName = "SectionHeader"
    $lblDpcHeader.UseMnemonic = $false
    $lblDpcHeader.Location = New-Object System.Drawing.Point(15, 365)
    $lblDpcHeader.Size = New-Object System.Drawing.Size(380, 20)
    $lblDpcHeader.ForeColor = [System.Drawing.Color]::DarkGray
    $lblDpcHeader.Font = Get-UltixFont -Role "SectionHeader"

    $fTabDpc    = New-Object System.Drawing.Font("Consolas", 8.5, [System.Drawing.FontStyle]::Bold)
    $fTabLegend = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Italic)

    $lblTabDpc = New-Object System.Windows.Forms.Label
    $lblTabDpc.Location = New-Object System.Drawing.Point(15, 387)
    $lblTabDpc.Size = New-Object System.Drawing.Size(370, 68)
    $lblTabDpc.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
    $lblTabDpc.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblTabDpc.Font = $fTabDpc
    $lblTabDpc.TextAlign = "TopLeft"
    $lblTabDpc.BorderStyle = "FixedSingle"
    $lblTabDpc.Padding = New-Object System.Windows.Forms.Padding(5, 5, 5, 4)

    $lblTabLegend = New-Object System.Windows.Forms.Label
    $lblTabLegend.Text = "C0..Cn = Physical Cores (SMT: 2 LP#/Core) | LP# = Logical Thread`r`nColor = Core 0 Load: Green (<30%) | Yellow (30-54%) | Red (>=55%)"
    $lblTabLegend.Location = New-Object System.Drawing.Point(15, 459)
    $lblTabLegend.Size = New-Object System.Drawing.Size(370, 30)
    $lblTabLegend.ForeColor = [System.Drawing.Color]::DarkGray
    $lblTabLegend.Font = $fTabLegend

    $tabDpcState = @{ PrevCounts = $null; IsRunning = $false; LastSnap = $null }
    Update-UltixDpcMonitorUI -TargetLabel $lblTabDpc -State $tabDpcState -CompactMode

    $tabDpcTimer = New-Object System.Windows.Forms.Timer
    $tabDpcTimer.Interval = 1000
    $tabDpcTimer.Tag = @{
        TabControl = $TabControl
        Tab        = $tab
        Label      = $lblTabDpc
        State      = $tabDpcState
    }
    $tabDpcTimer.Add_Tick({
        $ctx = $this.Tag
        if ($null -eq $ctx -or $ctx.Label.IsDisposed) {
            $this.Stop()
            return
        }
        if ($ctx.TabControl.SelectedTab -eq $ctx.Tab) {
            Update-UltixDpcMonitorUI -TargetLabel $ctx.Label -State $ctx.State -CompactMode
        }
    })

    $btnToggleDpc = New-UltixButton -Parent $tab -X 15 -Y 495 -Width 320 -Height 36 -RGB @(45, 85, 125) `
        -Text "Start Live DPC Monitor (1Hz Stream)" `
        -Description "Toggles real-time 1Hz polling of ntdll!NtQuerySystemInformation (SystemInterruptInformation). Automatically pauses if you switch tabs."

    $btnHelpDpc = New-UltixButton -Parent $tab -X 345 -Y 495 -Width 40 -Height 36 -RGB @(72, 76, 82) `
        -Text "?" `
        -Description "DPC LEGEND & REPORT: Samples per-core DPC distribution over 1s and prints a compact breakdown of all physical cores (C0..Cn) and logical threads (LP#) to the log."

    $uiContext = @{
        Timer = $tabDpcTimer
        Label = $lblTabDpc
        State = $tabDpcState
    }
    $btnToggleDpc.Tag = $uiContext
    $btnHelpDpc.Tag   = $uiContext

    $btnToggleDpc.Add_Click({
        $ctx   = $this.Tag
        $state = $ctx.State
        $timer = $ctx.Timer
        $lbl   = $ctx.Label

        if (-not $state.IsRunning) {
            $state.IsRunning  = $true
            $state.PrevCounts = $null
            $this.Text        = "Stop Live DPC Monitor [ACTIVE - 1Hz]"
            $this.BackColor   = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
            Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
            $timer.Start()
            Write-GUI " -> Live Kernel DPC Monitor started (1Hz polling)."
        } else {
            $timer.Stop()
            $state.IsRunning = $false
            $this.Text       = "Start Live DPC Monitor (1Hz Stream)"
            $this.BackColor  = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
            if ($null -ne $state.LastSnap -and $state.LastSnap.HasLiveDelta) {
                Write-UltixDpcReport -Snapshot $state.LastSnap
            } else {
                Write-GUI " -> Live Kernel DPC Monitor stopped.`n"
            }
            Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
        }
    })

    $btnHelpDpc.Add_Click({
        $ctx   = $this.Tag
        $state = $ctx.State
        $lbl   = $ctx.Label
        Write-UltixDpcReport -Snapshot $state.LastSnap
        Update-UltixDpcMonitorUI -TargetLabel $lbl -State $state -CompactMode
    })

    $tab.Tag = @{
        Timer = $tabDpcTimer
        Fonts = @($fTabDpc, $fTabLegend)
    }
    $tab.Add_Disposed({
        $ctx = $this.Tag
        if ($null -ne $ctx) {
            if ($null -ne $ctx.Timer) {
                $ctx.Timer.Stop()
                $ctx.Timer.Dispose()
            }
            if ($null -ne $ctx.Fonts) {
                foreach ($f in $ctx.Fonts) {
                    if ($null -ne $f) { $f.Dispose() }
                }
            }
        }
    })

    $tab.Controls.AddRange(@($lblPreFlight, $lblTuners, $lblDiag, $lblDpcHeader, $lblTabDpc, $lblTabLegend))
    $TabControl.Controls.Add($tab)
}