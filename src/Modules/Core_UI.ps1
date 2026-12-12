# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# CORE_UI.PS1 - LOGGING, TYPOGRAPHY, FACTORIES, MODALS & AUDIT DISPATCHER
# Main diagnostic log, live hardware banner, reboot tracker, 4-color engineering palette, live font scaling engine, button factories, searchable Action/Grid modals, and interactive audit flow dispatcher.
# ==========================================

# ------------------------------------------
# 1. MAIN LOG, SYSTEM BANNER, TAB HINTS & REBOOT TRACKER
# ------------------------------------------
function Write-GUI { 
    param(
        [AllowEmptyString()][string]$Message,
        [switch]$DeferUpdate
    )
    if ($null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
        if ($global:infoBox -is [System.Windows.Forms.RichTextBox]) {
            if ($Message -eq "") {
                $global:infoBox.AppendText("`r`n")
                if (-not $DeferUpdate) {
                    $global:infoBox.ScrollToCaret()
                    $global:infoBox.Update()
                }
                return
            }

            $msgColor = [System.Drawing.Color]::LightGray
            if ($Message -match '^\s*(===|---)') {
                $msgColor = [System.Drawing.Color]::Cyan
            } elseif ($Message -match '\[ERROR\]|\[\-\]|(?i)(?<!\b(?:0|no|zero)\s+)\bfailed\b|(?i)(?<!\b(?:Windows|Hardware|0|no|zero)\s+)\berror\b(?!\s+Reporting)') {
                $msgColor = [System.Drawing.Color]::IndianRed
            } elseif ($Message -match '\[!\]|(?i)(?<!\b(?:0|no|zero)\s+)\bwarnings?\b|-> STATUS:') {
                $msgColor = [System.Drawing.Color]::Orange
            } elseif ($Message -match '\[SKIP(?:PED)?\]') {
                $msgColor = [System.Drawing.Color]::Khaki
            } elseif ($Message -match '\[OK\]|\[\+\]|\[ENABLED\]|(?i)\b(completed|online|restored|clean)\b') {
                $msgColor = [System.Drawing.Color]::LightGreen
            } elseif ($Message -match '\[\*\]|\[DISABLED\]|^\s*->') {
                $msgColor = [System.Drawing.Color]::LightSkyBlue
            }

            $global:infoBox.SelectionStart  = $global:infoBox.TextLength
            $global:infoBox.SelectionLength = 0
            $global:infoBox.SelectionColor  = [System.Drawing.Color]::FromArgb(255, 115, 115, 115)
            $global:infoBox.AppendText("`r`n[$(Get-Date -Format 'HH:mm:ss')] ")

            $global:infoBox.SelectionStart  = $global:infoBox.TextLength
            $global:infoBox.SelectionLength = 0
            $global:infoBox.SelectionColor  = $msgColor
            $global:infoBox.AppendText($Message)

            if (-not $DeferUpdate) {
                $global:infoBox.ScrollToCaret()
                $global:infoBox.Update()
            }
        } else {
            $line = if ($Message -eq "") { "`r`n" } else { "`r`n[$(Get-Date -Format 'HH:mm:ss')] $Message" }
            $global:infoBox.AppendText($line)
            if (-not $DeferUpdate) {
                $global:infoBox.Update()
            }
        }
    } else {
        Write-Host $Message -ForegroundColor Cyan
    }
}

function Write-UltixSystemBanner {
    param(
        [string]$StatusMessage = "Ready for deployment. Modular architecture loaded successfully.",
        [switch]$ShowQuickGuide
    )

    if ($null -eq $global:infoBox -or $global:infoBox.IsDisposed) { return }

    # 1. OS Version, DisplayVersion (24H2/25H2/26H2), Build & UBR (<0.15ms)
    $ntCur = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -Name "ProductName", "DisplayVersion", "ReleaseId", "CurrentBuild", "UBR" -ErrorAction SilentlyContinue
    $prodName = if ($null -ne $ntCur -and $ntCur.ProductName) { [string]$ntCur.ProductName } else { "Windows OS" }
    $buildNum = if ($null -ne $ntCur -and $ntCur.CurrentBuild) { [int]$ntCur.CurrentBuild } else { [Environment]::OSVersion.Version.Build }
    if ($buildNum -ge 22000 -and $prodName -match 'Windows 10') {
        $prodName = $prodName -replace 'Windows 10', 'Windows 11'
    }
    $dispVer = if ($null -ne $ntCur -and $ntCur.DisplayVersion) { [string]$ntCur.DisplayVersion } elseif ($null -ne $ntCur -and $ntCur.ReleaseId) { [string]$ntCur.ReleaseId } else { "" }
    $ubr     = if ($null -ne $ntCur -and $null -ne $ntCur.UBR) { ".$($ntCur.UBR)" } else { "" }
    $osStr   = "$prodName $(if($dispVer){"$dispVer "})(Build $buildNum$ubr)"

    # 2. Motherboard model from BIOS registry (<0.05ms)
    $biosProps = Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\BIOS" -Name "BaseBoardProduct" -ErrorAction SilentlyContinue
    $boardStr  = if ($null -ne $biosProps -and -not [string]::IsNullOrWhiteSpace($biosProps.BaseBoardProduct)) { " | Board: $($biosProps.BaseBoardProduct.Trim())" } else { "" }

    # 3. CPU Model, Core/Thread count, Topology & L3 Cache (<0.25ms)
    $cpuName = (Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\CentralProcessor\0" -Name "ProcessorNameString" -ErrorAction SilentlyContinue).ProcessorNameString
    if ([string]::IsNullOrWhiteSpace($cpuName)) { $cpuName = "Unknown CPU" } else { $cpuName = $cpuName.Trim() }

    $coreMasks = @(Get-UltixPhysicalCoreMasks)
    $physCores = if ($coreMasks.Count -gt 0) { $coreMasks.Count } else { [Environment]::ProcessorCount }
    $logCores  = [Environment]::ProcessorCount
    $topoProf  = Get-CPUTopologyProfile
    $topoLabel = if ($null -ne $topoProf -and -not [string]::IsNullOrWhiteSpace($topoProf.Label)) { $topoProf.Label } else { "Standard" }

    $l3Str  = ""
    $l3List = @([WinUltix.CpuTopology]::GetL3Caches())
    if ($l3List.Count -gt 0) {
        [uint64]$totalL3Bytes = 0
        foreach ($c in $l3List) { $totalL3Bytes += [uint64]$c.SizeBytes }
        $totalL3MB = [math]::Round($totalL3Bytes / 1MB, 0)
        if ($l3List.Count -gt 1) {
            $domParts = @($l3List | Sort-Object SizeBytes -Descending | ForEach-Object { "$([math]::Round($_.SizeBytes / 1MB, 0))" }) -join "+"
            $l3Str = " | L3: $totalL3MB MB ($domParts MB)"
        } elseif ($totalL3MB -gt 0) {
            $l3Str = " | L3: $totalL3MB MB"
        }
    }

    # 4. Physical RAM + Universal Multi-Vendor SPD PartNumber Decoder (G.Skill, Corsair, Kingston, TeamGroup, Crucial, Patriot, GoodRAM) (<0.1ms)
    $rawRamKB = [uint64][WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()
    $ramStr   = [WinUltix.SmbiosRamInfo]::GetRamSummary($rawRamKB)
    $activeMt = if ($ramStr -match '@\s*(\d+)\s*MT/s') { [int]$matches[1] } else { 0 }

    $specMt = 0
    $specCl = 0
    # Pattern A: Full 4-digit MT/s + C/J/Z/CL/L + 2-digit CAS (G.Skill F4-3600C16 / F5-6000J30, Corsair 6000C30 / 6000Z30, TeamGroup 6000HC30, GoodRAM 6000D564L30)
    if ($ramStr -match '(?i)(?:^|[^0-9])([2-9]\d00)[A-Z0-9]{0,5}?(?:CL|[CJZL])(\d{2})(?:[^0-9]|$)') {
        $specMt = [int]$matches[1]
        $specCl = [int]$matches[2]
    }
    # Pattern B: Kingston Fury / Crucial / Patriot 2- or 3-digit shorthand (KF560C30 -> 6000 CL30, KF436C16 -> 3600 CL16, BL2K16G36C16 -> 3600 CL16, PVV532G600C30 -> 6000 CL30)
    elseif ($ramStr -match '(?i)(?:KF[45]|G)(\d{2,3})C(\d{2})\b') {
        $rawSpd = [int]$matches[1]
        $specMt = if ($rawSpd -lt 100) { $rawSpd * 100 } else { $rawSpd * 10 }
        $specCl = [int]$matches[2]
    }
    # Pattern C: Standalone CLxx token in PartNumber
    elseif ($ramStr -match '(?i)\bCL(\d{2})\b') {
        $specCl = [int]$matches[1]
    }

    if ($specMt -gt 0 -and $specCl -gt 0) {
        if ($activeMt -gt 0 -and [math]::Abs($activeMt - $specMt) -le 200) {
            $ramStr = $ramStr -replace ' MT/s ', " MT/s CL$specCl "
        } elseif ($activeMt -gt 0 -and $activeMt -lt ($specMt - 200)) {
            $ramStr = $ramStr -replace ' MT/s ', " MT/s [XMP/EXPO Off - Spec: $specMt CL$specCl] "
        }
    } elseif ($specCl -gt 0) {
        $ramStr = $ramStr -replace ' MT/s ', " MT/s CL$specCl "
    }

    # 5. Active PCI GPU(s), 64-Bit VRAM, Negotiated PCIe Bus Link & Decoded Driver Version (<0.3ms)
    $gpuEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
    $pciRoot    = $null
    $classRoot  = $null
    try {
        $pciRoot   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
        $classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class", $false)
        if ($null -ne $pciRoot -and $null -ne $classRoot) {
            foreach ($venName in $pciRoot.GetSubKeyNames()) {
                $venKey = $pciRoot.OpenSubKey($venName, $false)
                if ($null -eq $venKey) { continue }
                try {
                    foreach ($instName in $venKey.GetSubKeyNames()) {
                        $instKey = $venKey.OpenSubKey($instName, $false)
                        if ($null -eq $instKey) { continue }
                        try {
                            $clsName = [string]$instKey.GetValue("Class", "")
                            $clsGuid = [string]$instKey.GetValue("ClassGUID", "")
                            $drvRel  = [string]$instKey.GetValue("Driver", "")
                            $svcName = [string]$instKey.GetValue("Service", "")

                            $isDisplay = (
                                $clsName -match '^(?i)Display$' -or
                                $clsGuid -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or
                                $drvRel  -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or
                                $svcName -match '^(?i)(nvlddmkm|amdkmdag|amdwddmg|igfx|igfxn)$'
                            )
                            if (-not $isDisplay) { continue }

                            $instanceId = "PCI\$venName\$instName"
                            if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }

                            $rawGpuName = [string]$instKey.GetValue("FriendlyName", "")
                            if ([string]::IsNullOrWhiteSpace($rawGpuName)) { $rawGpuName = [string]$instKey.GetValue("DeviceDesc", "") }
                            $gpuName = Format-UltixDeviceName -RawName $rawGpuName

                            [uint64]$vramBytes = 0
                            $drvVer = ""

                            if (-not [string]::IsNullOrWhiteSpace($drvRel)) {
                                $drvKey = $classRoot.OpenSubKey($drvRel, $false)
                                if ($null -ne $drvKey) {
                                    try {
                                        $descVal = [string]$drvKey.GetValue("DriverDesc", "")
                                        if (-not [string]::IsNullOrWhiteSpace($descVal)) { $gpuName = $descVal.Trim() }
                                        $drvVer  = [string]$drvKey.GetValue("DriverVersion", "")

                                        foreach ($qwProp in @("HardwareInformation.qwMemorySize", "Settings\HardwareInformation.qwMemorySize")) {
                                            $rawQw = $drvKey.GetValue($qwProp, $null)
                                            if ($null -ne $rawQw) {
                                                if ($rawQw -is [long] -or $rawQw -is [uint64] -or $rawQw -is [int]) {
                                                    if ([int64]$rawQw -gt 0) { $vramBytes = [uint64]$rawQw; break }
                                                } elseif ($rawQw -is [byte[]] -and $rawQw.Length -ge 8) {
                                                    $vramBytes = [BitConverter]::ToUInt64($rawQw, 0)
                                                    if ($vramBytes -gt 0) { break }
                                                }
                                            }
                                        }
                                        if ($vramBytes -eq 0) {
                                            $rawMem = $drvKey.GetValue("HardwareInformation.MemorySize", $null)
                                            if ($null -ne $rawMem) {
                                                if ($rawMem -is [int] -or $rawMem -is [long]) {
                                                    $vramBytes = [uint64][BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$rawMem), 0)
                                                } elseif ($rawMem -is [byte[]] -and $rawMem.Length -ge 4) {
                                                    $vramBytes = [uint64][BitConverter]::ToUInt32($rawMem, 0)
                                                }
                                            }
                                        }
                                    } finally {
                                        $drvKey.Dispose()
                                    }
                                }
                            }

                            if ([string]::IsNullOrWhiteSpace($gpuName)) { $gpuName = "PCI Display Adapter" }
                            $vramStr = if ($vramBytes -ge 1073741824) {
                                "$([math]::Round($vramBytes / 1GB, 1)) GB VRAM"
                            } elseif ($vramBytes -gt 0) {
                                "$([math]::Round($vramBytes / 1MB, 0)) MB VRAM"
                            } else {
                                "Shared VRAM"
                            }

                            # Translate WDDM INF version (e.g. 32.0.15.8157 -> 581.57) for NVIDIA GPUs
                            $drvFormatted = $drvVer
                            if (($svcName -eq "nvlddmkm" -or $gpuName -match '(?i)(NVIDIA|GeForce|RTX|GTX|Quadro)') -and $drvVer -match '^\d+\.\d+\.\d*(\d)\.(\d{2})(\d{2})$') {
                                $drvFormatted = "$($matches[1])$($matches[2]).$($matches[3])"
                            }

                            $pcieLink = [WinUltix.PnpTree]::GetPcieLinkInfo($instanceId)
                            $pcieStr  = if (-not [string]::IsNullOrWhiteSpace($pcieLink))      { " | $pcieLink" } else { "" }
                            $verStr   = if (-not [string]::IsNullOrWhiteSpace($drvFormatted))  { " | Drv: $drvFormatted" } else { "" }

                            $gpuEntries.Add([PSCustomObject]@{
                                VramBytes = $vramBytes
                                Text      = "$gpuName ($vramStr$pcieStr$verStr)"
                            })
                        } finally {
                            $instKey.Dispose()
                        }
                    }
                } finally {
                    $venKey.Dispose()
                }
            }
        }
    } finally {
        if ($null -ne $pciRoot)   { $pciRoot.Dispose() }
        if ($null -ne $classRoot) { $classRoot.Dispose() }
    }
    $gpuStr = if ($gpuEntries.Count -gt 0) {
        @($gpuEntries | Sort-Object VramBytes -Descending | Select-Object -ExpandProperty Text) -join " + "
    } else {
        "Standard Display Adapter"
    }

    $global:infoBox.SelectionColor = [System.Drawing.Color]::Cyan
    $global:infoBox.AppendText("--- WINULTIX $Global:AppVersion ---`r`n")

    $global:infoBox.SelectionColor = [System.Drawing.Color]::FromArgb(255, 165, 175, 185)
    $global:infoBox.AppendText("[SYS] OS  : $osStr$boardStr`r`n")
    $global:infoBox.AppendText("[CPU] PRC : $cpuName ($($physCores)C/$($logCores)T | $topoLabel$l3Str)`r`n")
    $global:infoBox.AppendText("[RAM] MEM : $ramStr`r`n")
    $global:infoBox.AppendText("[GPU] GFX : $gpuStr`r`n`r`n")

    if (-not [string]::IsNullOrWhiteSpace($StatusMessage)) {
        $global:infoBox.SelectionColor = [System.Drawing.Color]::LightGreen
        $global:infoBox.AppendText("$StatusMessage`r`n")
    }

    if ($null -ne $global:UltixRebootReasons -and $global:UltixRebootReasons.Count -gt 0) {
        $global:infoBox.SelectionColor = [System.Drawing.Color]::Orange
        $global:infoBox.AppendText("[*] Reboot Recommended to finalize: $(@($global:UltixRebootReasons) -join ', ')`r`n")
    }

    if ($ShowQuickGuide.IsPresent) {
        $cHead = [System.Drawing.Color]::Cyan
        $cKey  = [System.Drawing.Color]::LightSkyBlue
        $cText = [System.Drawing.Color]::FromArgb(255, 195, 200, 208)

        $appendSeg = {
            param([string]$Text, [System.Drawing.Color]$Color)
            $global:infoBox.SelectionStart  = $global:infoBox.TextLength
            $global:infoBox.SelectionLength = 0
            $global:infoBox.SelectionColor  = $Color
            $global:infoBox.AppendText($Text)
        }

        & $appendSeg "`r`n--- QUICK START (ZERO BLACK BOXES) ---`r`n" $cHead

        & $appendSeg "  * Checklists     : " $cKey
        & $appendSeg "Cleanup, Debloat, Tweaks, Services & Security ask before changing.`r`n" $cText

        & $appendSeg "  * [ ? ] Buttons  : " $cKey
        & $appendSeg "Read-only audit printed directly into this log (zero OS changes).`r`n" $cText

        & $appendSeg "  * [ ... | OPT ]  : " ([System.Drawing.Color]::Gold)
        & $appendSeg "Opt-In items stay unchecked (Camera, Mic, Printer, Xbox, VBS, USB).`r`n" $cText

        & $appendSeg "  * 1-Click Revert : " ([System.Drawing.Color]::LightGreen)
        & $appendSeg "Tweaks, Services, Security & Hardware support symmetric rollback.`r`n" $cText

        & $appendSeg "  * [ Expert: ON ] : " ([System.Drawing.Color]::Orange)
        & $appendSeg "Live Win32 console showing exact commands, reg writes & exit codes.`r`n`r`n" $cText

        & $appendSeg "  Button Colors    : " $cKey
        & $appendSeg "Slate" ([System.Drawing.Color]::Silver)
        & $appendSeg " = Standard | " $cText
        & $appendSeg "Blue" ([System.Drawing.Color]::LightSkyBlue)
        & $appendSeg " = Inspector / Read-Only | " $cText
        & $appendSeg "Red" ([System.Drawing.Color]::IndianRed)
        & $appendSeg " = Aggressive`r`n" $cText

        & $appendSeg "  Typical Order    : " $cKey
        & $appendSeg "Debloat -> Tweaks -> Services -> Security -> Hardware (Scan First)`r`n" $cText

        $global:infoBox.SelectionStart  = $global:infoBox.TextLength
        $global:infoBox.SelectionLength = 0
        $global:infoBox.SelectionColor  = [System.Drawing.Color]::LightGray
    }
}

function Show-Description { 
    param([string]$Desc)
    if ($null -ne $global:descBox -and -not $global:descBox.IsDisposed) {
        $global:descBox.Text = $Desc -replace "(?<!`r)`n", "`r`n" 
    }
}

$global:UltixTabDescriptions = @{
    "Cleanup"   = "[CLEANUP] Disk, cache & orphan hygiene (WU, Temp, Browsers, Shaders, DriverStore, MSI).`r`nEvery tool scans first and opens a checklist or grid so you review items before removal.`r`nHover any button for details, or click [?] for a read-only audit into the log below."
    "Debloat"   = "[DEBLOAT] OneDrive removal, 68 UWP/AI targets (Recall/Copilot), FOD & Appx GC.`r`nCore OS/Store/Xbox runtimes are protected; daily apps (Photos/Camera/Xbox) are Opt-In.`r`nBottom grids are manual inspectors for targeted review only (do not Select All)."
    "Tweaks"    = "[TWEAKS] Taskbar, Start Menu, Explorer, Power/Display, Raw Mouse & Gaming Registry.`r`nEvery category supports read-only [?] audits and 1-click Symmetric Revert to defaults.`r`nHover any button for details before opening its interactive checklist."
    "Services"  = "[SERVICES] Reversible Office (12) & Gaming (60) profiles, Telemetry Tasks & 3 managers.`r`nCritical OS services are locked in Red; Printer, Camera, RDP & Xbox are Opt-In.`r`nUse the bottom grids for targeted manual control of services, tasks & startup items."
    "Security"  = "[SECURITY] Privacy/AppPrivacy, UEFI WPBT block, 4-Layer USB Guard, SRP+IFEO & DoH DNS.`r`nAll policy locks support 1-click Revert; restrictive USB & device locks are Opt-In.`r`nBottom buttons launch classic Win32 Control Panel & MMC tools directly."
    "Integrity" = "[INTEGRITY] OS recovery (ChkDisk/DISM/SFC, WinSxS, WMI, WU, Network, Spooler, Store).`r`nRun [?] health audits first (read-only); heavy/disruptive repairs prompt before running.`r`nHover any button to inspect exact recovery actions before launching."
    "Hardware"  = "[HARDWARE] Low-level latency cockpit. Read-only diagnostics: USB Map, WHEA & Live DPC.`r`nTuners (Affinity, CPPC, Quantum, MSI/IRQ, Timer, NVMe, NDIS) include backup & restore.`r`nHover any button to check whether changes apply live or require a reboot."
}

function Restore-Log { 
    if ($null -ne $global:descBox -and -not $global:descBox.IsDisposed) {
        $tabKey = if ($null -ne $global:tabControl -and -not $global:tabControl.IsDisposed -and $null -ne $global:tabControl.SelectedTab) {
            [string]$global:tabControl.SelectedTab.Text
        } else {
            ""
        }
        if (-not [string]::IsNullOrWhiteSpace($tabKey) -and $global:UltixTabDescriptions.ContainsKey($tabKey)) {
            $global:descBox.Text = $global:UltixTabDescriptions[$tabKey]
        } else {
            $global:descBox.Text = "Hover over any button to see operation details."
        }
    }
}

function Update-Progress { 
    param([int]$Percent)
    if ($null -ne $global:progBar -and -not $global:progBar.IsDisposed) {
        $clamped = [math]::Max(0, [math]::Min(100, $Percent))
        $global:progBar.Value = $clamped
        $global:progBar.Invalidate()
        $global:progBar.Update()
    }
}

$global:UltixRebootReasons = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

function Set-UltixRebootRequired {
    param([string]$Reason = "Pending Changes")

    if ($null -eq $global:UltixRebootReasons) {
        $global:UltixRebootReasons = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    }

    $cleanReason = if ([string]::IsNullOrWhiteSpace($Reason)) { "Pending Changes" } else { $Reason.Trim() }
    [void]$global:UltixRebootReasons.Add($cleanReason)

    if ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired) {
        $baseTitle = "WinUltix - Ultimate System Toolkit $Global:AppVersion"
        $tag = if ($global:UltixRebootReasons.Count -le 3) {
            "  [Reboot Recommended: $(@($global:UltixRebootReasons) -join ', ')]"
        } else {
            "  [Reboot Recommended ($($global:UltixRebootReasons.Count) subsystems)]"
        }
        $global:form.Text = "$baseTitle$tag"
    }
}

$global:UltixDnsLabel = $null

function Register-UltixDnsLabel {
    param([Parameter(Mandatory=$true)][System.Windows.Forms.Label]$Label)
    $global:UltixDnsLabel = $Label
}

function Update-DNSLabel {
    param([System.Windows.Forms.Label]$TargetLabel = $null)

    $lbl = if ($null -ne $TargetLabel) {
        $TargetLabel
    } elseif ($null -ne $global:UltixDnsLabel) {
        $global:UltixDnsLabel
    } elseif (Test-Path -LiteralPath "Variable:\global:lblCurrentDNS") {
        $global:lblCurrentDNS
    } else {
        $null
    }
    if ($null -eq $lbl -or $lbl.IsDisposed) { return }

    try {
        $activeNic = @(Get-UltixActiveNetworkAdapters) | Select-Object -First 1
        if ($null -eq $activeNic) {
            $lbl.Text = "Current DNS: No active internet route"
            $lbl.AccessibleDescription = "No active network adapter with a default gateway was detected."
            $lbl.ForeColor = [System.Drawing.Color]::DarkGray
            return
        }

        if ([string]::IsNullOrWhiteSpace($activeNic.StaticNameServer)) {
            $dhcpIp = if (-not [string]::IsNullOrWhiteSpace($activeNic.PrimaryV4)) { $activeNic.PrimaryV4 } else { "Auto" }
            $lbl.Text = "Current DNS: Default (DHCP)`r`nActive IP  : $dhcpIp [$($activeNic.InterfaceAlias)]"
            $lbl.AccessibleDescription = "[ACTIVE DNS] Adapter: $($activeNic.InterfaceName) ($($activeNic.InterfaceAlias))`r`nMode: Automatic DHCP | IPv4: $(($activeNic.DnsV4 -join ', '))`r`nIPv6: $(if($activeNic.DnsV6.Count -gt 0){ $activeNic.DnsV6 -join ', ' }else{ 'None' })"
            $lbl.ForeColor = [System.Drawing.Color]::LightSkyBlue
            return
        }

        $shortProv  = ($activeNic.ProviderName -replace '\s*\([^)]*\)$', '')
        $stackBadge = if (-not [string]::IsNullOrWhiteSpace($activeNic.StaticNameServerV6)) { "IPv4+v6" } else { "IPv4" }
        $dohShort   = if ($activeNic.IsDohActive) { "[DoH]" } else { "[Plain]" }
        $dohFull    = if ($activeNic.IsDohActive) { "Native DoH Encrypted" } else { "Plaintext UDP/53" }

        $lbl.Text = "Current DNS: $shortProv $dohShort`r`nActive IP  : $($activeNic.PrimaryV4) ($stackBadge)"
        $lbl.AccessibleDescription = "[ACTIVE DNS] $($activeNic.ProviderName) | $dohFull`r`nAdapter: $($activeNic.InterfaceName) ($($activeNic.InterfaceAlias))`r`nIPv4: $(($activeNic.DnsV4 -join ', ')) | IPv6: $(if($activeNic.DnsV6.Count -gt 0){ $activeNic.DnsV6 -join ', ' }else{ 'None' })"
        $lbl.ForeColor = if ($activeNic.IsDohActive) { [System.Drawing.Color]::LightGreen } else { [System.Drawing.Color]::LightSkyBlue }
    } catch {
        $lbl.Text = "Current DNS: Unknown"
    }
}

function Format-UltixDnsDescription {
    param([AllowEmptyString()][string]$Provider)
    $catalog = Get-UltixDnsCatalog
    if ([string]::IsNullOrWhiteSpace($Provider) -or -not $catalog.Contains($Provider)) {
        return "Select a hardened or parental-control DNS profile, then click Apply DNS."
    }

    $cfg = $catalog[$Provider]
    if ($cfg.Category -eq "Dhcp") {
        return "[DNS] $Provider $($cfg.Badge)`r`n$($cfg.Summary)`r`nClears static IPv4/IPv6 NameServer entries & Dnscache DoH policies on all active NICs."
    }

    $v4Text = ($cfg.IPv4 -join ", ")
    $v6Text = if (@($cfg.IPv6).Count -gt 0) { ($cfg.IPv6 -join ", ") } else { "Not offered (IPv4-only; disable DHCPv6 if needed)" }
    return "[DNS] $Provider $($cfg.Badge) - $($cfg.Summary)`r`nIPv4: $v4Text | IPv6: $v6Text`r`nDoH : $($cfg.Template)"
}

# ------------------------------------------
# 2. 4-COLOR PALETTE, TYPOGRAPHY ENGINE & CONTROL FACTORIES
# ------------------------------------------
$global:UltixColors = @{
    Standard  = @(55, 58, 64)    # Matte Slate: Standard OS tweaks, cleaners, and repairs
    Inspector = @(45, 85, 125)   # Steel Blue: Interactive grid inspectors, analyzers, and safe profiles
    Danger    = @(135, 50, 50)   # Deep Crimson: Aggressive/destructive actions and hard kernel locks
    Audit     = @(72, 76, 82)    # Neutral Gray: All [?] audit buttons
    Add       = @(45, 95, 60)    # Muted Green: [+] add target buttons
    TabBg     = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)
}

$global:UltixTypography = @{
    UiFamily        = "Segoe UI Semibold"
    TextFamily      = "Segoe UI"
    MonoFamily      = "Consolas"
    ScaleOffset     = 0.0
    TabHeaderSize   = 9.0     # Fixed for 57px tab headers so they never clip
    FooterBtnSize   = 9.25    # Optimal fit for 28px global footer buttons
    MainBtnSize     = 9.75    # Full-width tab buttons (320px / 370px)
    CompactBtnSize  = 9.25    # Half-width 2-column buttons (180px / 240px)
    ToolbarBtnSize  = 9.5     # Modal top toolbar buttons (Select All, Select Visible, Refresh)
    ModalActionSize = 9.75    # Modal bottom execution buttons (Start, Stop, Execute, Cancel)
    SectionHdrSize  = 9.5     # Section headers above button groups
    ModalDescSize   = 10.5    # Top description text in modals
    GridTextSize    = 10.25   # ListView & CheckedListBox rows
}

$global:UltixFontCache = @{}

try {
    $savedScale = (Get-ItemProperty -LiteralPath "HKCU:\Software\WinUltix" -Name "FontScaleOffset" -ErrorAction SilentlyContinue).FontScaleOffset
    if ($null -ne $savedScale) {
        $parsedScale = [double]::Parse([string]$savedScale, [System.Globalization.CultureInfo]::InvariantCulture)
        $global:UltixTypography.ScaleOffset = [math]::Max(-1.0, [math]::Min(1.5, [math]::Round($parsedScale * 2.0) / 2.0))
    }
} catch { }

function Get-UltixFont {
    param(
        [ValidateSet("TabHeader", "MainButton", "CompactButton", "IconButton", "FooterButton", "ToolbarButton", "ModalAction", "SectionHeader", "ModalDesc", "ModalLabel", "ModalInput", "ModalNote", "ModalMono", "ModalMonoBold", "GridText", "GridMono")]
        [string]$Role = "MainButton",
        [double]$CustomSize = 0.0
    )
    $t = $global:UltixTypography
    $offset     = [double]$t.ScaleOffset
    $halfOffset = [math]::Round(($offset * 0.5) * 4.0) / 4.0

    $family = $t.UiFamily
    $size   = 9.5
    $style  = [System.Drawing.FontStyle]::Regular

    switch ($Role) {
        "TabHeader"     { $family = $t.UiFamily;   $size = $t.TabHeaderSize;                                     $style = [System.Drawing.FontStyle]::Regular }
        "FooterButton"  { $family = $t.UiFamily;   $size = $t.FooterBtnSize;                                     $style = [System.Drawing.FontStyle]::Regular }
        "MainButton"    { $family = $t.UiFamily;   $size = $t.MainBtnSize + $offset;                             $style = [System.Drawing.FontStyle]::Regular }
        "CompactButton" { $family = $t.UiFamily;   $size = [math]::Min(9.75, $t.CompactBtnSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Regular }
        "IconButton"    { $family = $t.TextFamily; $size = 10.0 + $halfOffset;                                   $style = [System.Drawing.FontStyle]::Bold    }
        "ToolbarButton" { $family = $t.UiFamily;   $size = [math]::Min(10.0, $t.ToolbarBtnSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Regular }
        "ModalAction"   { $family = $t.TextFamily; $size = [math]::Min(10.25, $t.ModalActionSize + $halfOffset); $style = [System.Drawing.FontStyle]::Bold    }
        "SectionHeader" { $family = $t.TextFamily; $size = [math]::Min(10.0, $t.SectionHdrSize + $halfOffset);   $style = [System.Drawing.FontStyle]::Bold    }
        "ModalDesc"     { $family = $t.TextFamily; $size = [math]::Min(11.0, $t.ModalDescSize + $halfOffset);    $style = [System.Drawing.FontStyle]::Regular }
        "ModalLabel"    { $family = $t.TextFamily; $size = [math]::Min(10.25, 9.5 + $halfOffset);                $style = [System.Drawing.FontStyle]::Bold    }
        "ModalInput"    { $family = $t.TextFamily; $size = [math]::Min(10.75, 10.0 + $halfOffset);               $style = [System.Drawing.FontStyle]::Regular }
        "ModalNote"     { $family = $t.TextFamily; $size = [math]::Min(9.5, 8.75 + $halfOffset);                 $style = [System.Drawing.FontStyle]::Regular }
        "ModalMono"     { $family = $t.MonoFamily; $size = [math]::Min(9.75, 9.0 + $halfOffset);                 $style = [System.Drawing.FontStyle]::Regular }
        "ModalMonoBold" { $family = $t.MonoFamily; $size = [math]::Min(10.25, 9.5 + $halfOffset);                $style = [System.Drawing.FontStyle]::Bold    }
        "GridText"      { $family = $t.TextFamily; $size = $t.GridTextSize + $offset;                            $style = [System.Drawing.FontStyle]::Regular }
        "GridMono"      { $family = $t.MonoFamily; $size = $t.GridTextSize + $offset;                            $style = [System.Drawing.FontStyle]::Regular }
    }

    if ($CustomSize -gt 0.0) {
        $size = [math]::Round($CustomSize * 4.0) / 4.0
    }

    $cacheKey = "$family|$([int]$style)|$size"
    if ($global:UltixFontCache.ContainsKey($cacheKey)) {
        return $global:UltixFontCache[$cacheKey]
    }

    if ($family -eq "Segoe UI Semibold" -and $style -eq [System.Drawing.FontStyle]::Regular) {
        try {
            $fontObj = New-Object System.Drawing.Font("Segoe UI Semibold", [float]$size, [System.Drawing.FontStyle]::Regular)
        } catch {
            $fontObj = New-Object System.Drawing.Font("Segoe UI", [float]$size, [System.Drawing.FontStyle]::Bold)
        }
    } else {
        $fontObj = New-Object System.Drawing.Font($family, [float]$size, $style)
    }

    $global:UltixFontCache[$cacheKey] = $fontObj
    return $fontObj
}

function Get-UltixFittedFont {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Forms.Control]$Control,
        [string]$Role = ""
    )
    if ([string]::IsNullOrWhiteSpace($Role)) {
        $Role = if (-not [string]::IsNullOrWhiteSpace($Control.AccessibleName)) { $Control.AccessibleName } else { "MainButton" }
    }

    $baseFont = Get-UltixFont -Role $Role
    if (-not ($Control -is [System.Windows.Forms.Button]) -or [string]::IsNullOrWhiteSpace($Control.Text) -or $Role -eq "IconButton" -or $Control.Width -le 45) {
        return $baseFont
    }

    # WinForms FlatButtonAdapter subtracts ~22px horizontally (border + adapter padding + GDI overhang)
    # and ~8..12px vertically before passing DT_EDITCONTROL to user32!DrawTextExW.
    $maxWidth  = [math]::Max(20, $Control.Width - 22)
    $maxHeight = [math]::Max(12, $Control.Height - 8)
    $isTallMultiLine = ($Control.Height -ge 55)

    $curSize           = [double]$baseFont.SizeInPoints
    $minSingleLineSize = 8.0
    $minFallbackSize   = 7.25

    if ($isTallMultiLine) {
        while ($curSize -ge $minFallbackSize) {
            $candFont = Get-UltixFont -Role $Role -CustomSize $curSize
            $wordsFit = $true
            foreach ($word in ($Control.Text -split '\s+')) {
                if ([string]::IsNullOrEmpty($word)) { continue }
                $wSz = [System.Windows.Forms.TextRenderer]::MeasureText($word, $candFont, [System.Drawing.Size]::new(2000, 2000), [System.Windows.Forms.TextFormatFlags]::SingleLine)
                if ($wSz.Width -gt $maxWidth) {
                    $wordsFit = $false
                    break
                }
            }
            if ($wordsFit) {
                $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak -bor [System.Windows.Forms.TextFormatFlags]::TextBoxControl
                $wrapSz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new($maxWidth, 2000), $wrapFlags)
                if ($wrapSz.Height -le ($Control.Height - 12)) {
                    return $candFont
                }
            }
            $curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
        }
        return (Get-UltixFont -Role $Role -CustomSize $minFallbackSize)
    }

    # Stage 1: Single-line fit for standard buttons (Height < 55) so WinForms never wraps
    # the trailing word onto a hidden 2nd line suppressed by DT_EDITCONTROL.
    while ($curSize -ge $minSingleLineSize) {
        $candFont = Get-UltixFont -Role $Role -CustomSize $curSize
        $sz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new(2000, 2000), [System.Windows.Forms.TextFormatFlags]::SingleLine)
        if ($sz.Width -le $maxWidth -and $sz.Height -le $maxHeight) {
            return $candFont
        }
        $curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
    }

    # Stage 2: Multi-line fallback if text is still wider than 1 line at 8.0pt
    while ($curSize -ge $minFallbackSize) {
        $candFont = Get-UltixFont -Role $Role -CustomSize $curSize
        $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak -bor [System.Windows.Forms.TextFormatFlags]::TextBoxControl
        $wrapSz = [System.Windows.Forms.TextRenderer]::MeasureText($Control.Text, $candFont, [System.Drawing.Size]::new($maxWidth, 2000), $wrapFlags)
        if ($wrapSz.Height -le ($Control.Height - 10)) {
            return $candFont
        }
        $curSize = [math]::Round(($curSize - 0.25) * 4.0) / 4.0
    }

    return (Get-UltixFont -Role $Role -CustomSize $minFallbackSize)
}

function Set-UltixFontScale {
    param([double]$Delta = 0.0)

    $cur = [double]$global:UltixTypography.ScaleOffset
    $newOffset = [math]::Max(-1.0, [math]::Min(1.5, [math]::Round(($cur + $Delta) * 2.0) / 2.0))
    $global:UltixTypography.ScaleOffset = $newOffset

    try {
        if (-not (Test-Path -LiteralPath "HKCU:\Software\WinUltix")) {
            New-Item -Path "HKCU:\Software\WinUltix" -Force -ErrorAction Stop | Out-Null
        }
        Set-ItemProperty -LiteralPath "HKCU:\Software\WinUltix" -Name "FontScaleOffset" -Value ($newOffset.ToString([System.Globalization.CultureInfo]::InvariantCulture)) -Type String -Force -ErrorAction Stop
    } catch {
        Write-GUI "  [!] Failed to persist UI font scale (HKCU:\Software\WinUltix\FontScaleOffset): $($_.Exception.Message)"
    }

    if ($null -ne $global:form -and -not $global:form.IsDisposed) {
        $global:form.SuspendLayout()
        try {
            if ($null -ne $global:tabControl -and -not $global:tabControl.IsDisposed) {
                foreach ($tab in $global:tabControl.TabPages) {
                    foreach ($c in $tab.Controls) {
                        if (-not [string]::IsNullOrWhiteSpace($c.AccessibleName)) {
                            $c.Font = Get-UltixFittedFont -Control $c -Role $c.AccessibleName
                        }
                    }
                }
            }
            if ($null -ne $global:btnFontDec -and -not $global:btnFontDec.IsDisposed) {
                $global:btnFontDec.Enabled = ($newOffset -gt -1.0)
            }
            if ($null -ne $global:btnFontInc -and -not $global:btnFontInc.IsDisposed) {
                $global:btnFontInc.Enabled = ($newOffset -lt 1.5)
            }
        } finally {
            $global:form.ResumeLayout($true)
        }
    }

    $sign = if ($newOffset -gt 0) { "+$newOffset" } else { "$newOffset" }
    Show-Description "UI Font Scale: $sign pt (Bounds: -1.0 pt Min to +1.5 pt Max | Main Buttons: $($global:UltixTypography.MainBtnSize + $newOffset) pt)."
}

function New-UltixButton {
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [Parameter(Mandatory=$true)][int]$X,
        [Parameter(Mandatory=$true)][int]$Y,
        [int]$Width = 370,
        [int]$Height = 40,
        [int[]]$RGB = @(55, 58, 64),
        [System.Drawing.Color]$ForeColor = [System.Drawing.Color]::White,
        [System.Drawing.Font]$Font = $null,
        [string]$Role = "",
        [System.Windows.Forms.AnchorStyles]$Anchor = ([System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left),
        [string]$Description = "",
        [scriptblock]$OnClick = $null,
        [System.Windows.Forms.Control]$Parent = $null
    )
    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = $Text
    $btn.Location = New-Object System.Drawing.Point($X, $Y)
    $btn.Size = New-Object System.Drawing.Size($Width, $Height)
    $btn.BackColor = [System.Drawing.Color]::FromArgb(255, $RGB[0], $RGB[1], $RGB[2])
    $btn.ForeColor = $ForeColor
    $btn.FlatStyle = "Flat"
    $btn.UseMnemonic = $false
    if ($PSBoundParameters.ContainsKey("Anchor")) {
        $btn.Anchor = $Anchor
    }

    if ($null -ne $Font) {
        if (-not [string]::IsNullOrWhiteSpace($Role)) {
            $btn.AccessibleName = $Role
        }
        $btn.Font = $Font
    } else {
        if (-not [string]::IsNullOrWhiteSpace($Role)) {
            $btn.AccessibleName = $Role
        } elseif ($Parent -is [System.Windows.Forms.Form]) {
            if ($Height -le 30) {
                $btn.AccessibleName = "ToolbarButton"
            } else {
                $btn.AccessibleName = "ModalAction"
            }
        } elseif ($Width -le 45) {
            $btn.AccessibleName = "IconButton"
        } elseif ($Width -le 245) {
            $btn.AccessibleName = "CompactButton"
        } else {
            $btn.AccessibleName = "MainButton"
        }
        $btn.Font = Get-UltixFittedFont -Control $btn -Role $btn.AccessibleName
        if ($btn.AccessibleName -ne "FooterButton") {
            $btn.Add_TextChanged({
                if (-not [string]::IsNullOrWhiteSpace($this.AccessibleName)) {
                    $this.Font = Get-UltixFittedFont -Control $this -Role $this.AccessibleName
                }
            })
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Description)) {
        $btn.AccessibleDescription = $Description
        $btn.Add_MouseEnter({ Show-Description $this.AccessibleDescription })
        $btn.Add_MouseLeave({ Restore-Log })
    }
    if ($null -ne $OnClick) {
        $btn.Add_Click($OnClick)
    }
    if ($null -ne $Parent) {
        $Parent.Controls.Add($btn)
    }
    return $btn
}

function New-UltixActionRow {
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [Parameter(Mandatory=$true)][int]$Y,
        [int[]]$MainRGB = @(55, 58, 64),
        [int[]]$AuditRGB = @(72, 76, 82),
        [string]$Description = "",
        [string]$AuditDescription = "",
        [scriptblock]$OnClick = $null,
        [scriptblock]$OnAudit = $null,
        [System.Windows.Forms.Control]$Parent = $null
    )
    $btnMain = New-UltixButton -Text $Text -X 15 -Y $Y -Width 320 -Height 40 -RGB $MainRGB -Description $Description -OnClick $OnClick -Parent $Parent
    $btnAudit = New-UltixButton -Text "?" -X 345 -Y $Y -Width 40 -Height 40 -RGB $AuditRGB -Description $AuditDescription -OnClick $OnAudit -Parent $Parent

    return [PSCustomObject]@{
        MainButton  = $btnMain
        AuditButton = $btnAudit
        Controls    = [System.Windows.Forms.Control[]]@($btnMain, $btnAudit)
    }
}

# ------------------------------------------
# 3. INTERACTIVE MODALS (FACTORIES, SORTER, ACTION MODAL & SORTABLE GRID MODAL)
# ------------------------------------------
function Test-UltixItemOptIn {
    param([AllowNull()][object]$Item)

    if ($null -eq $Item) { return $false }
    if ($Item.PSObject.Properties.Match("OptIn").Count -gt 0 -and [bool]$Item.OptIn) {
        return $true
    }
    if ($Item.PSObject.Properties.Match("ActionData").Count -gt 0 -and $null -ne $Item.ActionData) {
        if ($Item.ActionData -is [hashtable] -and $Item.ActionData.ContainsKey("OptIn") -and [bool]$Item.ActionData["OptIn"]) {
            return $true
        }
        if ($Item.ActionData.PSObject.Properties.Match("OptIn").Count -gt 0 -and [bool]$Item.ActionData.OptIn) {
            return $true
        }
    }
    return $false
}

function Register-UltixListViewSorter {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Forms.ListView]$ListView,
        [scriptblock]$AfterSort = $null
    )

    $sorter = New-Object WinUltix.ListViewColumnSorter
    $ListView.ListViewItemSorter = $sorter

    $lvRef    = $ListView
    $postSort = $AfterSort
    $lvRef.Add_ColumnClick({
        param($src, $e)
        $lvRef.BeginUpdate()
        try {
            if ($e.Column -eq $sorter.ColumnToSort) {
                $sorter.OrderOfSort = if ($sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending) {
                    [System.Windows.Forms.SortOrder]::Descending
                } else {
                    [System.Windows.Forms.SortOrder]::Ascending
                }
            } else {
                $sorter.ColumnToSort = $e.Column
                $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
            }
            $lvRef.Sort()
            if ($null -ne $postSort) {
                & $postSort
            }
        } finally {
            $lvRef.EndUpdate()
        }
    }.GetNewClosure())

    return $sorter
}

function Show-UltixModalDialog {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Form,
        [System.Windows.Forms.IWin32Window]$Owner = $null
    )

    $targetOwner = if ($null -ne $Owner) { $Owner } else { $global:form }
    $useOwner = (
        $null -ne $targetOwner -and
        (($targetOwner -isnot [System.Windows.Forms.Control]) -or (-not $targetOwner.IsDisposed -and -not $targetOwner.InvokeRequired))
    )
    if ($useOwner) {
        return $Form.ShowDialog($targetOwner)
    }
    return $Form.ShowDialog()
}

function New-UltixModalDialog {
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [int]$Width = 840,
        [int]$Height = 695,
        [int]$MinWidth = 0,
        [int]$MinHeight = 0,
        [ValidateSet("Sizable", "FixedDialog")][string]$BorderStyle = "Sizable",
        [bool]$CloseOnEscape = $true,
        [string]$EngineeringNote = "",
        [string]$EngineeringNoteTitle = "ENGINEERING NOTE",
        [ValidateSet("Top", "Bottom")][string]$EngineeringNotePosition = "Bottom",
        [int]$EngineeringNoteHeight = 62,
        [int]$EngineeringNoteY = -1
    )

    $modal = New-Object System.Windows.Forms.Form
    $modal.Text = $Title
    $modal.Size = New-Object System.Drawing.Size($Width, $Height)
    if ($MinWidth -gt 0 -or $MinHeight -gt 0) {
        $mw = if ($MinWidth -gt 0) { $MinWidth } else { $Width }
        $mh = if ($MinHeight -gt 0) { $MinHeight } else { $Height }
        $modal.MinimumSize = New-Object System.Drawing.Size($mw, $mh)
    }
    $modal.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $modal.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::$BorderStyle
    if ($BorderStyle -eq "FixedDialog") {
        $modal.MaximizeBox = $false
        $modal.MinimizeBox = $false
    }
    $modal.KeyPreview = $true
    $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
    $modal.ForeColor = [System.Drawing.Color]::White
    $modal.Font = Get-UltixFont -Role "ModalDesc"
    $modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })
    Enable-UltixDoubleBuffer -Control $modal

    if ($CloseOnEscape) {
        $modal.Add_KeyDown({
            param($src, $e)
            if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and -not $e.Handled -and -not $e.SuppressKeyPress) {
                if ($null -eq $src.CancelButton) {
                    $e.SuppressKeyPress = $true
                    $src.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
                    $src.Close()
                }
            }
        })
    }

    $notePanel = $null
    if (-not [string]::IsNullOrWhiteSpace($EngineeringNote)) {
        $noteW = [math]::Max(200, $modal.ClientSize.Width - 30)
        $noteH = [math]::Max(40, $EngineeringNoteHeight)
        $noteY = if ($EngineeringNoteY -ge 0) {
            $EngineeringNoteY
        } elseif ($EngineeringNotePosition -eq "Top") {
            10
        } else {
            [math]::Max(10, $modal.ClientSize.Height - $noteH - 12)
        }

        $notePanel = New-Object System.Windows.Forms.Panel
        $notePanel.Location = New-Object System.Drawing.Point(15, $noteY)
        $notePanel.Size = New-Object System.Drawing.Size($noteW, $noteH)
        $notePanel.BackColor = [System.Drawing.Color]::FromArgb(255, 22, 24, 28)
        $notePanel.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $notePanel.Anchor = if ($EngineeringNotePosition -eq "Top") { 'Top, Left, Right' } else { 'Bottom, Left, Right' }

        $bodyTop = 6
        if (-not [string]::IsNullOrWhiteSpace($EngineeringNoteTitle)) {
            $lblNoteTitle = New-Object System.Windows.Forms.Label
            $lblNoteTitle.Text = $EngineeringNoteTitle
            $lblNoteTitle.UseMnemonic = $false
            $lblNoteTitle.Location = New-Object System.Drawing.Point(8, 4)
            $lblNoteTitle.Size = New-Object System.Drawing.Size(($noteW - 18), 20)
            $lblNoteTitle.ForeColor = [System.Drawing.Color]::Gold
            $lblNoteTitle.Font = Get-UltixFont -Role "ModalLabel"
            $lblNoteTitle.Anchor = 'Top, Left, Right'
            $notePanel.Controls.Add($lblNoteTitle)
            $bodyTop = 24
        }

        $lblNoteBody = New-Object System.Windows.Forms.Label
        $lblNoteBody.Text = $EngineeringNote
        $lblNoteBody.UseMnemonic = $false
        $lblNoteBody.Location = New-Object System.Drawing.Point(8, $bodyTop)
        $lblNoteBody.Size = New-Object System.Drawing.Size(($noteW - 18), [math]::Max(16, $noteH - $bodyTop - 4))
        $lblNoteBody.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 202, 212)
        $lblNoteBody.Font = Get-UltixFont -Role "ModalNote"
        $lblNoteBody.Anchor = 'Top, Bottom, Left, Right'
        $notePanel.Controls.Add($lblNoteBody)

        $modal.Controls.Add($notePanel)
    }

    Add-Member -InputObject $modal -MemberType NoteProperty -Name "UltixNotePanel" -Value $notePanel -Force
    Add-Member -InputObject $modal -MemberType ScriptMethod -Name "ShowOwnedDialog" -Value {
        param([System.Windows.Forms.IWin32Window]$Owner = $null)
        return (Show-UltixModalDialog -Form $this -Owner $Owner)
    } -Force

    return $modal
}

function Show-ActionModal {
    param (
        [Parameter(Mandatory=$true)][string]$Title,
        [Parameter(Mandatory=$true)][string]$Description,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$AuditResults,
        [switch]$EnableRevert
    )
    $modal = New-UltixModalDialog -Title $Title -Width 840 -Height 695 -MinWidth 840 -MinHeight 540

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 10)
    $lblDesc.Size = New-Object System.Drawing.Size(795, 38)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $hasValidItems = ($null -ne $AuditResults -and $AuditResults.Count -gt 0)

    # Row 1: Filter Bar + Counter
    $lblSearch = New-Object System.Windows.Forms.Label
    $lblSearch.Text = "Filter:"
    $lblSearch.UseMnemonic = $false
    $lblSearch.Location = New-Object System.Drawing.Point(15, 54)
    $lblSearch.Size = New-Object System.Drawing.Size(48, 22)
    $lblSearch.Font = Get-UltixFont -Role "ModalLabel"
    $lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue

    $txtSearch = New-Object System.Windows.Forms.TextBox
    $txtSearch.Location = New-Object System.Drawing.Point(65, 51)
    $txtSearch.Size = New-Object System.Drawing.Size(270, 26)
    $txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
    $txtSearch.ForeColor = [System.Drawing.Color]::White
    $txtSearch.BorderStyle = "FixedSingle"
    $txtSearch.Font = Get-UltixFont -Role "ModalInput"
    $txtSearch.Enabled = $hasValidItems

    $btnClearFilter = New-Object System.Windows.Forms.Button
    $btnClearFilter.Text = "X"
    $btnClearFilter.UseMnemonic = $false
    $btnClearFilter.Location = New-Object System.Drawing.Point(340, 51)
    $btnClearFilter.Size = New-Object System.Drawing.Size(28, 25)
    $btnClearFilter.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
    $btnClearFilter.ForeColor = [System.Drawing.Color]::LightGray
    $btnClearFilter.FlatStyle = "Flat"
    $btnClearFilter.Font = Get-UltixFont -Role "IconButton" -CustomSize 8.5
    $btnClearFilter.Enabled = $hasValidItems

    $lblCount = New-Object System.Windows.Forms.Label
    $lblCount.Location = New-Object System.Drawing.Point(380, 54)
    $lblCount.Size = New-Object System.Drawing.Size(430, 22)
    $lblCount.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblCount.ForeColor = [System.Drawing.Color]::LightGray
    $lblCount.TextAlign = "MiddleRight"
    $lblCount.Anchor = 'Top, Right'

    # Row 2: Quick Selection Toolbar
    $btnSelDet = New-Object System.Windows.Forms.Button
    $btnSelDet.Text = "Select Detected"
    $btnSelDet.UseMnemonic = $false
    $btnSelDet.Location = New-Object System.Drawing.Point(15, 85)
    $btnSelDet.Size = New-Object System.Drawing.Size(142, 28)
    $btnSelDet.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
    $btnSelDet.ForeColor = [System.Drawing.Color]::White
    $btnSelDet.FlatStyle = "Flat"
    $btnSelDet.Font = Get-UltixFittedFont -Control $btnSelDet -Role "ToolbarButton"
    $btnSelDet.Enabled = $hasValidItems

    $nextX = 164
    $btnSelOpt = $null
    if ($EnableRevert) {
        $btnSelOpt = New-Object System.Windows.Forms.Button
        $btnSelOpt.Text = "Select Optimized"
        $btnSelOpt.UseMnemonic = $false
        $btnSelOpt.Location = New-Object System.Drawing.Point($nextX, 85)
        $btnSelOpt.Size = New-Object System.Drawing.Size(148, 28)
        $btnSelOpt.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
        $btnSelOpt.ForeColor = [System.Drawing.Color]::White
        $btnSelOpt.FlatStyle = "Flat"
        $btnSelOpt.Font = Get-UltixFittedFont -Control $btnSelOpt -Role "ToolbarButton"
        $btnSelOpt.Enabled = $hasValidItems
        $nextX += 155
    }

    $btnSelAll = New-Object System.Windows.Forms.Button
    $btnSelAll.Text = "Select All"
    $btnSelAll.UseMnemonic = $false
    $btnSelAll.Location = New-Object System.Drawing.Point($nextX, 85)
    $btnSelAll.Size = New-Object System.Drawing.Size(124, 28)
    $btnSelAll.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelAll.ForeColor = [System.Drawing.Color]::White
    $btnSelAll.FlatStyle = "Flat"
    $btnSelAll.Font = Get-UltixFittedFont -Control $btnSelAll -Role "ToolbarButton"
    $btnSelAll.Enabled = $hasValidItems
    $nextX += 131

    $btnSelNone = New-Object System.Windows.Forms.Button
    $btnSelNone.Text = "Deselect All"
    $btnSelNone.UseMnemonic = $false
    $btnSelNone.Location = New-Object System.Drawing.Point($nextX, 85)
    $btnSelNone.Size = New-Object System.Drawing.Size(118, 28)
    $btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelNone.ForeColor = [System.Drawing.Color]::White
    $btnSelNone.FlatStyle = "Flat"
    $btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
    $btnSelNone.Enabled = $hasValidItems

    # Color-Coded 2-Column ListView
    $listView = New-Object System.Windows.Forms.ListView
    $listView.Location = New-Object System.Drawing.Point(15, 120)
    $listView.Size = New-Object System.Drawing.Size(795, 452)
    $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $listView.BorderStyle = "FixedSingle"
    $listView.Font = Get-UltixFont -Role "GridText"
    $listView.View = [System.Windows.Forms.View]::Details
    $listView.CheckBoxes = $true
    $listView.FullRowSelect = $true
    $listView.GridLines = $false
    $listView.ShowItemToolTips = $true
    $listView.Anchor = 'Top, Bottom, Left, Right'
    Enable-UltixDoubleBuffer -Control $listView

    $hasAnyOptIn = $false
    if ($hasValidItems) {
        foreach ($probeItem in $AuditResults) {
            if (Test-UltixItemOptIn -Item $probeItem) {
                $hasAnyOptIn = $true
                break
            }
        }
    }
    $sampleStatusBadge = if ($hasAnyOptIn) { "[ OPTIMIZED | OPT ]" } else { "[ OPTIMIZED ]" }
    $measuredStatusW   = [System.Windows.Forms.TextRenderer]::MeasureText(
        $sampleStatusBadge,
        $listView.Font,
        [System.Drawing.Size]::new(1000, 100),
        [System.Windows.Forms.TextFormatFlags]::SingleLine
    ).Width + 34
    $statusColW = [math]::Max(136, $measuredStatusW)
    $targetColW = [math]::Max(260, 768 - $statusColW)

    [void]$listView.Columns.Add("Status", $statusColW)
    [void]$listView.Columns.Add("Setting / Target", $targetColW)

    $listView.Add_Resize({
        if ($listView.Columns.Count -ge 2) {
            $listView.Columns[1].Width = [math]::Max(260, $listView.ClientSize.Width - $listView.Columns[0].Width - 4)
        }
    }.GetNewClosure())

    $txtDetail = New-Object System.Windows.Forms.TextBox
    $txtDetail.Location = New-Object System.Drawing.Point(15, 578)
    $txtDetail.Size = New-Object System.Drawing.Size(795, 24)
    $txtDetail.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
    $txtDetail.ForeColor = [System.Drawing.Color]::FromArgb(255, 185, 205, 225)
    $txtDetail.BorderStyle = "FixedSingle"
    $txtDetail.ReadOnly = $true
    $txtDetail.Font = Get-UltixFont -Role "ModalMono"
    $txtDetail.Text = "Tip: Ctrl+F to filter, click column headers to sort, Ctrl+C to copy selected item."
    $txtDetail.Anchor = 'Bottom, Left, Right'

    $bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
    $bgOpt  = [System.Drawing.Color]::FromArgb(255, 44, 39, 25)

    $fgBadgeDet = [System.Drawing.Color]::LightSkyBlue
    $fgBadgeOpt = [System.Drawing.Color]::Gold
    $fgBadgeOk  = [System.Drawing.Color]::LightGreen

    $fgTextDet = [System.Drawing.Color]::FromArgb(255, 238, 242, 248)
    $fgTextOpt = [System.Drawing.Color]::FromArgb(255, 252, 232, 175)
    $fgTextOk  = [System.Drawing.Color]::FromArgb(255, 158, 170, 182)

    $indexedData = [System.Collections.Generic.List[PSCustomObject]]::new()
    $checkedIds  = [System.Collections.Generic.HashSet[int]]::new()
    $syncGuard   = @{ SuppressEvents = $false }

    if ($hasValidItems) {
        for ($i = 0; $i -lt $AuditResults.Count; $i++) {
            $item = $AuditResults[$i]
            $isOptIn = Test-UltixItemOptIn -Item $item
            $statusKind = if ($item.IsDetected) {
                if ($isOptIn) { "DetectedOptIn" } else { "Detected" }
            } else {
                if ($isOptIn) { "OptimizedOptIn" } else { "Optimized" }
            }
            $statusText = switch ($statusKind) {
                "Detected"       { "[ DETECTED ]" }
                "DetectedOptIn"  { "[ DETECTED | OPT ]" }
                "OptimizedOptIn" { "[ OPTIMIZED | OPT ]" }
                default          { "[ OPTIMIZED ]" }
            }
            $indexedData.Add([PSCustomObject]@{
                RowId      = $i
                Item       = $item
                StatusKind = $statusKind
                StatusText = $statusText
                Label      = [string]$item.UIDisplayName
            })
            if ($statusKind -eq "Detected") {
                [void]$checkedIds.Add($i)
            }
        }
    }

    $updateCounter = ({
        $lblCount.Text = "Selected: $($checkedIds.Count) / $($indexedData.Count) (Showing: $($listView.Items.Count))"
    }.GetNewClosure())

    $applyRowShading = ({
        for ($r = 0; $r -lt $listView.Items.Count; $r++) {
            $it = $listView.Items[$r]
            if ($null -eq $it.Tag) { continue }
            $entry = $indexedData[[int]$it.Tag]
            $rowBg = if ($entry.StatusKind -eq "DetectedOptIn") {
                $bgOpt
            } elseif (($r % 2) -eq 0) {
                $bgEven
            } else {
                $bgOdd
            }
            $it.BackColor = $rowBg
            foreach ($sub in $it.SubItems) { $sub.BackColor = $rowBg }
        }
    }.GetNewClosure())

    $sorter = Register-UltixListViewSorter -ListView $listView -AfterSort $applyRowShading

    $populateList = ({
        param([string]$FilterText = "")
        $syncGuard.SuppressEvents = $true
        $listView.BeginUpdate()
        $listView.ListViewItemSorter = $null
        $listView.Items.Clear()

        if (-not $hasValidItems) {
            $emptyItem = New-Object System.Windows.Forms.ListViewItem("[ INFO ]")
            [void]$emptyItem.SubItems.Add("No actionable items returned from audit scanner.")
            $emptyItem.ForeColor = [System.Drawing.Color]::DarkGray
            [void]$listView.Items.Add($emptyItem)
            $listView.Enabled = $false
            $listView.EndUpdate()
            $syncGuard.SuppressEvents = $false
            $lblCount.Text = "Selected: 0 / 0"
            return
        }

        $cleanFilter = $FilterText.Trim()
        $btnSelAll.Text = if ($cleanFilter.Length -gt 0) { "Select Visible" } else { "Select All" }

        $visIdx = 0
        foreach ($entry in $indexedData) {
            if ($cleanFilter.Length -gt 0) {
                $hitLabel  = ($entry.Label.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
                $hitStatus = ($entry.StatusText.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
                if (-not $hitLabel -and -not $hitStatus) { continue }
            }

            $lvItem = New-Object System.Windows.Forms.ListViewItem($entry.StatusText)
            $lvItem.UseItemStyleForSubItems = $false
            $subLabel = $lvItem.SubItems.Add($entry.Label)
            $lvItem.Tag = $entry.RowId
            $lvItem.ToolTipText = "$($entry.StatusText) $($entry.Label)"
            $lvItem.Checked = $checkedIds.Contains($entry.RowId)

            $rowBg = if ($entry.StatusKind -eq "DetectedOptIn") {
                $bgOpt
            } elseif (($visIdx % 2) -eq 0) {
                $bgEven
            } else {
                $bgOdd
            }

            $lvItem.BackColor   = $rowBg
            $subLabel.BackColor = $rowBg
            switch ($entry.StatusKind) {
                "Detected"       { $lvItem.ForeColor = $fgBadgeDet; $subLabel.ForeColor = $fgTextDet }
                "DetectedOptIn"  { $lvItem.ForeColor = $fgBadgeOpt; $subLabel.ForeColor = $fgTextOpt }
                default          { $lvItem.ForeColor = $fgBadgeOk;  $subLabel.ForeColor = $fgTextOk  }
            }

            [void]$listView.Items.Add($lvItem)
            $visIdx++
        }

        $listView.ListViewItemSorter = $sorter
        if ($sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
            & $applyRowShading
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    $listView.Add_ItemChecked({
        param($src, $e)
        if ($syncGuard.SuppressEvents -or $null -eq $e.Item.Tag) { return }
        $rowId = [int]$e.Item.Tag
        if ($e.Item.Checked) {
            [void]$checkedIds.Add($rowId)
        } else {
            [void]$checkedIds.Remove($rowId)
        }
        & $updateCounter
    }.GetNewClosure())

    $listView.Add_SelectedIndexChanged({
        if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
            $entry = $indexedData[[int]$listView.SelectedItems[0].Tag]
            $txtDetail.Text = "$($entry.StatusText) $($entry.Label)"
        }
    }.GetNewClosure())

    $txtSearch.Add_TextChanged({ & $populateList $txtSearch.Text }.GetNewClosure())
    $txtSearch.Add_KeyDown({
        param($src, $e)
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $e.SuppressKeyPress = $true
            [void]$listView.Focus()
        }
    }.GetNewClosure())

    $btnClearFilter.Add_Click({
        $txtSearch.Text = ""
        [void]$txtSearch.Focus()
    }.GetNewClosure())

    $btnSelAll.Add_Click({
        $syncGuard.SuppressEvents = $true
        $listView.BeginUpdate()
        foreach ($lvItem in $listView.Items) {
            if ($null -eq $lvItem.Tag) { continue }
            $lvItem.Checked = $true
            [void]$checkedIds.Add([int]$lvItem.Tag)
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    $btnSelNone.Add_Click({
        $syncGuard.SuppressEvents = $true
        $checkedIds.Clear()
        $listView.BeginUpdate()
        foreach ($lvItem in $listView.Items) { $lvItem.Checked = $false }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    $btnSelDet.Add_Click({
        $syncGuard.SuppressEvents = $true
        $checkedIds.Clear()
        $listView.BeginUpdate()
        foreach ($lvItem in $listView.Items) {
            if ($null -eq $lvItem.Tag) { continue }
            $rowId = [int]$lvItem.Tag
            $isDet = ($indexedData[$rowId].StatusKind -eq "Detected")
            $lvItem.Checked = $isDet
            if ($isDet) { [void]$checkedIds.Add($rowId) }
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    if ($null -ne $btnSelOpt) {
        $btnSelOpt.Add_Click({
            $syncGuard.SuppressEvents = $true
            $checkedIds.Clear()
            $listView.BeginUpdate()
            foreach ($lvItem in $listView.Items) {
                if ($null -eq $lvItem.Tag) { continue }
                $rowId = [int]$lvItem.Tag
                $sk    = $indexedData[$rowId].StatusKind
                $isOpt = ($sk -eq "Optimized" -or $sk -eq "OptimizedOptIn")
                $lvItem.Checked = $isOpt
                if ($isOpt) { [void]$checkedIds.Add($rowId) }
            }
            $listView.EndUpdate()
            $syncGuard.SuppressEvents = $false
            & $updateCounter
        }.GetNewClosure())
    }

    $modal.Add_KeyDown({
        param($src, $e)
        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
            if ($txtSearch.Enabled) {
                [void]$txtSearch.Focus()
                $txtSearch.SelectAll()
            }
            $e.SuppressKeyPress = $true
        } elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
            if ($listView.Focused -and $listView.SelectedItems.Count -gt 0) {
                $lines = [System.Collections.Generic.List[string]]::new()
                foreach ($sel in $listView.SelectedItems) {
                    if ($null -ne $sel.Tag) {
                        $en = $indexedData[[int]$sel.Tag]
                        $lines.Add("$($en.StatusText) $($en.Label)")
                    }
                }
                if ($lines.Count -gt 0) {
                    try { [System.Windows.Forms.Clipboard]::SetText($lines -join "`r`n") } catch { }
                    $e.SuppressKeyPress = $true
                }
            }
        }
    }.GetNewClosure())

    & $populateList ""

    $btnApply = New-Object System.Windows.Forms.Button
    $btnApply.Text = "Execute Selected"
    $btnApply.UseMnemonic = $false
    $btnApply.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
    $btnApply.ForeColor = [System.Drawing.Color]::White
    $btnApply.FlatStyle = "Flat"
    $btnApply.DialogResult = "OK"
    $btnApply.Enabled = $hasValidItems
    $btnApply.Anchor = 'Bottom, Left'

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "Cancel"
    $btnCancel.UseMnemonic = $false
    $btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
    $btnCancel.ForeColor = [System.Drawing.Color]::White
    $btnCancel.FlatStyle = "Flat"
    $btnCancel.DialogResult = "Cancel"
    $btnCancel.Anchor = 'Bottom, Right'

    $baseControls = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()
    foreach ($c in @($lblDesc, $lblSearch, $txtSearch, $btnClearFilter, $lblCount, $btnSelDet, $btnSelAll, $btnSelNone, $listView, $txtDetail)) {
        $baseControls.Add($c)
    }
    if ($null -ne $btnSelOpt) { $baseControls.Add($btnSelOpt) }

    if ($EnableRevert) {
        $btnApply.Location = New-Object System.Drawing.Point(15, 610)
        $btnApply.Size = New-Object System.Drawing.Size(256, 36)
        $btnApply.Font = Get-UltixFittedFont -Control $btnApply -Role "ModalAction"

        $btnRevert = New-Object System.Windows.Forms.Button
        $btnRevert.Text = "Revert Selected"
        $btnRevert.UseMnemonic = $false
        $btnRevert.Location = New-Object System.Drawing.Point(284, 610)
        $btnRevert.Size = New-Object System.Drawing.Size(256, 36)
        $btnRevert.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        $btnRevert.ForeColor = [System.Drawing.Color]::White
        $btnRevert.FlatStyle = "Flat"
        $btnRevert.Font = Get-UltixFittedFont -Control $btnRevert -Role "ModalAction"
        $btnRevert.DialogResult = "Yes"
        $btnRevert.Enabled = $hasValidItems
        $btnRevert.Anchor = 'Bottom, Left'

        $btnCancel.Location = New-Object System.Drawing.Point(554, 610)
        $btnCancel.Size = New-Object System.Drawing.Size(256, 36)
        $btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"

        $baseControls.Add($btnApply)
        $baseControls.Add($btnRevert)
        $baseControls.Add($btnCancel)
    } else {
        $btnApply.Location = New-Object System.Drawing.Point(15, 610)
        $btnApply.Size = New-Object System.Drawing.Size(388, 36)
        $btnApply.Font = Get-UltixFittedFont -Control $btnApply -Role "ModalAction"

        $btnCancel.Location = New-Object System.Drawing.Point(422, 610)
        $btnCancel.Size = New-Object System.Drawing.Size(388, 36)
        $btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"

        $baseControls.Add($btnApply)
        $baseControls.Add($btnCancel)
    }

    $modal.Controls.AddRange($baseControls.ToArray())
    $modal.CancelButton = $btnCancel

    try {
        $result = Show-UltixModalDialog -Form $modal
        if ($hasValidItems -and ($result -eq "OK" -or $result -eq "Yes")) {
            $selectedItems = [System.Collections.Generic.List[object]]::new()
            foreach ($entry in $indexedData) {
                if ($checkedIds.Contains($entry.RowId)) {
                    $selectedItems.Add($entry.Item)
                }
            }
            # Convenience for single-item modals (e.g. Clean Start Menu Compiler): auto-select the sole item if clicked directly
            if ($selectedItems.Count -eq 0 -and $AuditResults.Count -eq 1) {
                $selectedItems.Add($AuditResults[0])
            }
            $actionData = if ($result -eq "OK") { "Apply" } else { "Revert" }
            return [PSCustomObject]@{ Action = $actionData; Items = @($selectedItems) }
        }
        return $null
    } finally {
        $modal.Dispose()
    }
}

function Show-UltixGridModal {
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [Parameter(Mandatory=$true)][string]$Description,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$Data,
        [Parameter(Mandatory=$true)][array]$Columns,
        [string]$PrimaryButtonText = "Remove Selected",
        [string]$SecondaryButtonText = "",
        [switch]$SecondaryAlwaysEnabled
    )

    $modal = New-UltixModalDialog -Title $Title -Width 980 -Height 715 -MinWidth 980 -MinHeight 590

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 10)
    $lblDesc.Size = New-Object System.Drawing.Size(935, 38)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $lblSearch = New-Object System.Windows.Forms.Label
    $lblSearch.Text = "Filter:"
    $lblSearch.UseMnemonic = $false
    $lblSearch.Location = New-Object System.Drawing.Point(15, 55)
    $lblSearch.Size = New-Object System.Drawing.Size(52, 22)
    $lblSearch.Font = Get-UltixFont -Role "ModalLabel"
    $lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue

    $txtSearch = New-Object System.Windows.Forms.TextBox
    $txtSearch.Location = New-Object System.Drawing.Point(68, 52)
    $txtSearch.Size = New-Object System.Drawing.Size(265, 26)
    $txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
    $txtSearch.ForeColor = [System.Drawing.Color]::White
    $txtSearch.BorderStyle = "FixedSingle"
    $txtSearch.Font = Get-UltixFont -Role "ModalInput"

    $btnSelVis = New-Object System.Windows.Forms.Button
    $btnSelVis.Text = "Select Visible"
    $btnSelVis.UseMnemonic = $false
    $btnSelVis.Location = New-Object System.Drawing.Point(343, 50)
    $btnSelVis.Size = New-Object System.Drawing.Size(124, 30)
    $btnSelVis.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelVis.ForeColor = [System.Drawing.Color]::White
    $btnSelVis.FlatStyle = "Flat"
    $btnSelVis.Font = Get-UltixFittedFont -Control $btnSelVis -Role "ToolbarButton"

    $btnSelNone = New-Object System.Windows.Forms.Button
    $btnSelNone.Text = "Deselect All"
    $btnSelNone.UseMnemonic = $false
    $btnSelNone.Location = New-Object System.Drawing.Point(475, 50)
    $btnSelNone.Size = New-Object System.Drawing.Size(124, 30)
    $btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelNone.ForeColor = [System.Drawing.Color]::White
    $btnSelNone.FlatStyle = "Flat"
    $btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"

    $lblCount = New-Object System.Windows.Forms.Label
    $lblCount.Location = New-Object System.Drawing.Point(605, 55)
    $lblCount.Size = New-Object System.Drawing.Size(340, 22)
    $lblCount.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblCount.ForeColor = [System.Drawing.Color]::LightGray
    $lblCount.TextAlign = "MiddleRight"
    $lblCount.Anchor = 'Top, Right'

    $listView = New-Object System.Windows.Forms.ListView
    $listView.Location = New-Object System.Drawing.Point(15, 88)
    $listView.Size = New-Object System.Drawing.Size(935, 440)
    $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $listView.BorderStyle = "FixedSingle"
    $listView.Font = Get-UltixFont -Role "GridText"
    $listView.View = [System.Windows.Forms.View]::Details
    $listView.CheckBoxes = $true
    $listView.FullRowSelect = $true
    # Disable harsh white Win32 gridlines; use alternating dark row shading instead
    $listView.GridLines = $false
    $listView.Anchor = 'Top, Bottom, Left, Right'

    Enable-UltixDoubleBuffer -Control $listView

    $totalColWidth = 0
    for ($cIdx = 0; $cIdx -lt $Columns.Count; $cIdx++) {
        $colW = [int]$Columns[$cIdx].Width
        if ($cIdx -eq ($Columns.Count - 1) -and ($totalColWidth + $colW) -lt 905) {
            $colW = 905 - $totalColWidth
        }
        $totalColWidth += $colW
        [void]$listView.Columns.Add($Columns[$cIdx].Header, $colW)
    }

    # High-contrast, zero-glare dark theme palette for grid rows
    $bgEven    = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $bgOdd     = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
    $bgLocked  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)
    $bgGhost   = [System.Drawing.Color]::FromArgb(255, 48, 38, 20)

    $fgNormal  = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $fgLocked  = [System.Drawing.Color]::FromArgb(255, 255, 155, 155)
    $fgGhost   = [System.Drawing.Color]::FromArgb(255, 255, 210, 90)
    $fgStopped = [System.Drawing.Color]::FromArgb(255, 170, 188, 208)
    $fgMuted   = [System.Drawing.Color]::FromArgb(255, 125, 134, 145)

    $indexedData = [System.Collections.Generic.List[PSCustomObject]]::new()
    for ($i = 0; $i -lt $Data.Count; $i++) {
        $indexedData.Add([PSCustomObject]@{
            RowId = $i
            Item  = $Data[$i]
        })
    }
    $checkedIds = [System.Collections.Generic.HashSet[int]]::new()
    $syncGuard  = @{ SuppressEvents = $false }

    $updateCounter = ({
        $lblCount.Text = "Selected: $($checkedIds.Count) / $($indexedData.Count) (Showing: $($listView.Items.Count))"
    }.GetNewClosure())

    $applyRowShading = ({
        for ($r = 0; $r -lt $listView.Items.Count; $r++) {
            $it = $listView.Items[$r]
            $rowObj = $indexedData[[int]$it.Tag].Item
            $isLockedRow = ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked)
            $isGhostRow  = ($rowObj.PSObject.Properties.Match("Category").Count -gt 0 -and [string]$rowObj.Category -match "GHOST")

            if ($isLockedRow) {
                $it.BackColor = $bgLocked
            } elseif ($isGhostRow) {
                $it.BackColor = $bgGhost
            } else {
                $it.BackColor = if (($r % 2) -eq 0) { $bgEven } else { $bgOdd }
            }
        }
    }.GetNewClosure())

    $sorter = Register-UltixListViewSorter -ListView $listView -AfterSort $applyRowShading

    $populateList = ({
        param([string]$FilterText = "")
        $syncGuard.SuppressEvents = $true
        $listView.BeginUpdate()
        $listView.ListViewItemSorter = $null
        $listView.Items.Clear()

        $cleanFilter = $FilterText.Trim()
        $visIdx = 0
        foreach ($entry in $indexedData) {
            $obj = $entry.Item
            if ($cleanFilter.Length -gt 0) {
                $matched = $false
                foreach ($col in $Columns) {
                    $val = [string]$obj.($col.Property)
                    if ($val.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $matched = $true
                        break
                    }
                }
                if (-not $matched) { continue }
            }

            $isLockedRow = ($obj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$obj.IsLocked)
            $isGhostRow  = ($obj.PSObject.Properties.Match("Category").Count -gt 0 -and [string]$obj.Category -match "GHOST")

            $firstVal = [string]$obj.($Columns[0].Property)
            $lvItem = New-Object System.Windows.Forms.ListViewItem($firstVal)
            for ($c = 1; $c -lt $Columns.Count; $c++) {
                $subVal = [string]$obj.($Columns[$c].Property)
                [void]$lvItem.SubItems.Add($subVal)
            }
            $lvItem.Tag = $entry.RowId
            $lvItem.Checked = (-not $isLockedRow) -and $checkedIds.Contains($entry.RowId)

            if ($isLockedRow) {
                $lvItem.BackColor = $bgLocked
                $lvItem.ForeColor = $fgLocked
            } elseif ($isGhostRow) {
                $lvItem.BackColor = $bgGhost
                $lvItem.ForeColor = $fgGhost
            } else {
                $lvItem.BackColor = if (($visIdx % 2) -eq 0) { $bgEven } else { $bgOdd }
                if ($obj.PSObject.Properties.Match("State").Count -gt 0 -and [string]$obj.State -match "^Disabled") {
                    $lvItem.ForeColor = $fgMuted
                } elseif ($obj.PSObject.Properties.Match("Status").Count -gt 0 -and [string]$obj.Status -eq "Stopped") {
                    $lvItem.ForeColor = $fgStopped
                } else {
                    $lvItem.ForeColor = $fgNormal
                }
            }

            [void]$listView.Items.Add($lvItem)
            $visIdx++
        }

        $listView.ListViewItemSorter = $sorter
        if ($sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
            & $applyRowShading
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    $listView.Add_ItemCheck({
        param($src, $e)
        if ($syncGuard.SuppressEvents) { return }
        $lvItem = $src.Items[$e.Index]
        if ($null -ne $lvItem -and $null -ne $lvItem.Tag) {
            $rowObj = $indexedData[[int]$lvItem.Tag].Item
            if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
                $e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
            }
        }
    }.GetNewClosure())

    $listView.Add_ItemChecked({
        param($src, $e)
        if ($syncGuard.SuppressEvents) { return }
        $rowId  = [int]$e.Item.Tag
        $rowObj = $indexedData[$rowId].Item
        if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
            if ($e.Item.Checked) {
                $syncGuard.SuppressEvents = $true
                $e.Item.Checked = $false
                $syncGuard.SuppressEvents = $false
            }
            [void]$checkedIds.Remove($rowId)
            return
        }
        if ($e.Item.Checked) {
            [void]$checkedIds.Add($rowId)
        } else {
            [void]$checkedIds.Remove($rowId)
        }
        & $updateCounter
    }.GetNewClosure())

    $txtSearch.Add_TextChanged({
        & $populateList $txtSearch.Text
    }.GetNewClosure())

    $btnSelVis.Add_Click({
        $syncGuard.SuppressEvents = $true
        $listView.BeginUpdate()
        foreach ($lvItem in $listView.Items) {
            $rowId  = [int]$lvItem.Tag
            $rowObj = $indexedData[$rowId].Item
            if ($rowObj.PSObject.Properties.Match("IsLocked").Count -gt 0 -and [bool]$rowObj.IsLocked) {
                $lvItem.Checked = $false
                continue
            }
            $lvItem.Checked = $true
            [void]$checkedIds.Add($rowId)
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    $btnSelNone.Add_Click({
        $syncGuard.SuppressEvents = $true
        $checkedIds.Clear()
        $listView.BeginUpdate()
        foreach ($lvItem in $listView.Items) {
            $lvItem.Checked = $false
        }
        $listView.EndUpdate()
        $syncGuard.SuppressEvents = $false
        & $updateCounter
    }.GetNewClosure())

    & $populateList ""

    $txtRowDetail = New-Object System.Windows.Forms.TextBox
    $txtRowDetail.Location = New-Object System.Drawing.Point(15, 534)
    $txtRowDetail.Size = New-Object System.Drawing.Size(935, 68)
    $txtRowDetail.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
    $txtRowDetail.ForeColor = [System.Drawing.Color]::FromArgb(255, 205, 220, 235)
    $txtRowDetail.BorderStyle = "FixedSingle"
    $txtRowDetail.Multiline = $true
    $txtRowDetail.ReadOnly = $true
    $txtRowDetail.WordWrap = $true
    $txtRowDetail.ScrollBars = "Vertical"
    $txtRowDetail.Font = Get-UltixFont -Role "ModalMono"
    $txtRowDetail.Text = "Click any row to inspect full untruncated values. Use Ctrl+C (or Right-Click) to copy, Ctrl+F to filter."
    $txtRowDetail.Anchor = 'Bottom, Left, Right'

    $formatRowSummary = ({
        param([object]$RowObj)
        $shortParts = [System.Collections.Generic.List[string]]::new()
        $longLines  = [System.Collections.Generic.List[string]]::new()

        foreach ($col in $Columns) {
            $hdr = [string]$col.Header
            $val = [string]$RowObj.($col.Property)
            if ([string]::IsNullOrWhiteSpace($val)) { continue }
            if ($val.Length -gt 44 -or $hdr -match '(?i)(Path|Command|Target|Key|Package|Details|Description|Location|File|Args|Publisher|Image)') {
                $longLines.Add("${hdr}: $val")
            } else {
                $shortParts.Add("${hdr}: $val")
            }
        }

        $outLines = [System.Collections.Generic.List[string]]::new()
        if ($shortParts.Count -gt 0) { $outLines.Add($shortParts -join " | ") }
        foreach ($ll in $longLines) { $outLines.Add($ll) }
        return ($outLines -join "`r`n")
    }.GetNewClosure())

    $listView.Add_SelectedIndexChanged({
        if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
            $rowObj = $indexedData[[int]$listView.SelectedItems[0].Tag].Item
            $txtRowDetail.Text = & $formatRowSummary $rowObj
        }
    }.GetNewClosure())

    $copySelectedRows = ({
        if ($listView.SelectedItems.Count -eq 0) { return }
        $buf = [System.Collections.Generic.List[string]]::new()
        foreach ($sel in $listView.SelectedItems) {
            if ($null -eq $sel.Tag) { continue }
            $rowObj = $indexedData[[int]$sel.Tag].Item
            $cells = foreach ($col in $Columns) { "$($col.Header): $([string]$rowObj.($col.Property))" }
            $buf.Add($cells -join " | ")
        }
        if ($buf.Count -gt 0) {
            try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
        }
    }.GetNewClosure())

    $ctxMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $miCopyRow = $ctxMenu.Items.Add("Copy Selected Row (All Fields)   [Ctrl+C]")
    $miCopyRow.Add_Click({ & $copySelectedRows }.GetNewClosure())

    $firstHdr = [string]$Columns[0].Header
    $firstProp = [string]$Columns[0].Property
    $miCopyFirst = $ctxMenu.Items.Add("Copy '$firstHdr'")
    $miCopyFirst.Add_Click({
        if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
            $val = [string]$indexedData[[int]$listView.SelectedItems[0].Tag].Item.($firstProp)
            if (-not [string]::IsNullOrEmpty($val)) {
                try { [System.Windows.Forms.Clipboard]::SetText($val) } catch { }
            }
        }
    }.GetNewClosure())

    $miCopyLast = $null
    if ($Columns.Count -gt 1) {
        $lastCol  = $Columns[$Columns.Count - 1]
        $lastHdr  = [string]$lastCol.Header
        $lastProp = [string]$lastCol.Property
        $miCopyLast = $ctxMenu.Items.Add("Copy '$lastHdr'")
        $miCopyLast.Add_Click({
            if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
                $val = [string]$indexedData[[int]$listView.SelectedItems[0].Tag].Item.($lastProp)
                if (-not [string]::IsNullOrEmpty($val)) {
                    try { [System.Windows.Forms.Clipboard]::SetText($val) } catch { }
                }
            }
        }.GetNewClosure())
    }

    [void]$ctxMenu.Items.Add("-")
    $miCopyChecked = $ctxMenu.Items.Add("Copy All Checked Rows")
    $miCopyChecked.Add_Click({
        if ($checkedIds.Count -eq 0) { return }
        $buf = [System.Collections.Generic.List[string]]::new()
        foreach ($entry in $indexedData) {
            if ($checkedIds.Contains($entry.RowId)) {
                $cells = foreach ($col in $Columns) { "$($col.Header): $([string]$entry.Item.($col.Property))" }
                $buf.Add($cells -join " | ")
            }
        }
        if ($buf.Count -gt 0) {
            try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
        }
    }.GetNewClosure())

    $ctxMenu.Add_Opening({
        param($src, $e)
        $hasSel = ($listView.SelectedItems.Count -gt 0)
        $miCopyRow.Enabled   = $hasSel
        $miCopyFirst.Enabled = $hasSel
        if ($null -ne $miCopyLast) { $miCopyLast.Enabled = $hasSel }
        $miCopyChecked.Enabled = ($checkedIds.Count -gt 0)
    }.GetNewClosure())
    $listView.ContextMenuStrip = $ctxMenu

    $modal.Add_KeyDown({
        param($src, $e)
        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
            [void]$txtSearch.Focus()
            $txtSearch.SelectAll()
            $e.SuppressKeyPress = $true
        } elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
            if ($listView.Focused -and $listView.SelectedItems.Count -gt 0) {
                & $copySelectedRows
                $e.SuppressKeyPress = $true
            }
        }
    }.GetNewClosure())

    $btnPrimary = New-Object System.Windows.Forms.Button
    $btnPrimary.Text = $PrimaryButtonText
    $btnPrimary.UseMnemonic = $false
    $btnPrimary.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
    $btnPrimary.ForeColor = [System.Drawing.Color]::White
    $btnPrimary.FlatStyle = "Flat"
    $btnPrimary.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnPrimary.Enabled = ($indexedData.Count -gt 0)
    $btnPrimary.Anchor = 'Bottom, Left'

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "Cancel"
    $btnCancel.UseMnemonic = $false
    $btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
    $btnCancel.ForeColor = [System.Drawing.Color]::White
    $btnCancel.FlatStyle = "Flat"
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnCancel.Anchor = 'Bottom, Right'

    $controlsToAdd = @($lblDesc, $lblSearch, $txtSearch, $btnSelVis, $btnSelNone, $lblCount, $listView, $txtRowDetail, $btnPrimary, $btnCancel)

    if (-not [string]::IsNullOrWhiteSpace($SecondaryButtonText)) {
        $btnPrimary.Location = New-Object System.Drawing.Point(15, 612)
        $btnPrimary.Size = New-Object System.Drawing.Size(295, 38)
        $btnPrimary.Font = Get-UltixFittedFont -Control $btnPrimary -Role "ModalAction"

        $btnSecondary = New-Object System.Windows.Forms.Button
        $btnSecondary.Text = $SecondaryButtonText
        $btnSecondary.UseMnemonic = $false
        $btnSecondary.Location = New-Object System.Drawing.Point(322, 612)
        $btnSecondary.Size = New-Object System.Drawing.Size(295, 38)
        $btnSecondary.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        $btnSecondary.ForeColor = [System.Drawing.Color]::White
        $btnSecondary.FlatStyle = "Flat"
        $btnSecondary.Font = Get-UltixFittedFont -Control $btnSecondary -Role "ModalAction"
        $btnSecondary.DialogResult = [System.Windows.Forms.DialogResult]::Yes
        $btnSecondary.Enabled = ($SecondaryAlwaysEnabled.IsPresent -or $indexedData.Count -gt 0)
        $btnSecondary.Anchor = 'Bottom, Left'

        $btnCancel.Location = New-Object System.Drawing.Point(630, 612)
        $btnCancel.Size = New-Object System.Drawing.Size(320, 38)
        $btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
        $controlsToAdd += $btnSecondary
    } else {
        $btnPrimary.Location = New-Object System.Drawing.Point(15, 612)
        $btnPrimary.Size = New-Object System.Drawing.Size(455, 38)
        $btnPrimary.Font = Get-UltixFittedFont -Control $btnPrimary -Role "ModalAction"

        $btnCancel.Location = New-Object System.Drawing.Point(495, 612)
        $btnCancel.Size = New-Object System.Drawing.Size(455, 38)
        $btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
    }

    $modal.Controls.AddRange($controlsToAdd)
    $modal.CancelButton = $btnCancel

    try {
        $dlgRes = Show-UltixModalDialog -Form $modal
        if ($dlgRes -eq [System.Windows.Forms.DialogResult]::Yes -and $SecondaryAlwaysEnabled.IsPresent) {
            $selectedList = [System.Collections.Generic.List[object]]::new()
            foreach ($entry in $indexedData) {
                if ($checkedIds.Contains($entry.RowId)) {
                    $selectedList.Add($entry.Item)
                }
            }
            return [PSCustomObject]@{
                Action = "Secondary"
                Items  = @($selectedList)
            }
        }
        if ($checkedIds.Count -gt 0 -and ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK -or $dlgRes -eq [System.Windows.Forms.DialogResult]::Yes)) {
            $selectedList = [System.Collections.Generic.List[object]]::new()
            foreach ($entry in $indexedData) {
                if ($checkedIds.Contains($entry.RowId)) {
                    $selectedList.Add($entry.Item)
                }
            }
            $actionName = if ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK) { "Primary" } else { "Secondary" }
            return [PSCustomObject]@{
                Action = $actionName
                Items  = @($selectedList)
            }
        }
        return $null
    } finally {
        $ctxMenu.Dispose()
        $modal.Dispose()
    }
}

# ------------------------------------------
# 4. INTERACTIVE AUDIT FLOW DISPATCHER
# ------------------------------------------
function Invoke-UltixAuditFlow {
    param(
        [Parameter(Mandatory=$true)][string]$ScannerFunction,
        [array]$ScannerArguments = @(),
        [Parameter(Mandatory=$true)][string]$AuditLabel,
        [string]$ModalTitle = "",
        [string]$ModalDescription = "",
        [string]$ExecutorFunction = "",
        [hashtable]$ExecutorExtraParams = @{},
        [scriptblock]$PostExecuteScript = $null,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [switch]$AuditOnly,
        [switch]$EnableRevert,
        [switch]$SkipModalIfClean,
        [string]$AuditPrefix = "Detected"
    )

    if ($AuditOnly) {
        Write-GUI "--- AUDIT: $AuditLabel (Background Thread) ---"
    } else {
        Write-GUI " -> Scanning $AuditLabel (Background Thread)..."
    }
    Update-Progress 5

    $sb          = (Get-Command -Name $ScannerFunction).ScriptBlock
    $isAuditOnly = $AuditOnly.IsPresent
    $skipClean   = $SkipModalIfClean.IsPresent
    $useRevert   = $EnableRevert.IsPresent

    Invoke-AsyncTask -ScriptBlock $sb -Arguments $ScannerArguments -ControlsToDisable $ControlsToDisable -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$auditData = @($output | Where-Object { $null -ne $_ })
        $detected = @($auditData | Where-Object { $_.IsDetected })

        if ($isAuditOnly) {
            if ($detected.Count -gt 0) {
                $recCount = 0
                $optCount = 0
                foreach ($d in $detected) {
                    $isOpt = Test-UltixItemOptIn -Item $d
                    if ($isOpt) {
                        $optCount++
                        Write-GUI "  [*] Optional (${AuditPrefix}): $($d.UIDisplayName)"
                    } else {
                        $recCount++
                        Write-GUI "  [!] ${AuditPrefix}: $($d.UIDisplayName)"
                    }
                }
                if ($optCount -gt 0) {
                    Write-GUI "-> STATUS: $recCount recommended, $optCount optional item(s) flagged.`n"
                } else {
                    Write-GUI "-> STATUS: $($detected.Count) item(s) flagged.`n"
                }
            } else {
                Write-GUI "  [OK] Optimized / Clean.`n"
            }
            return
        }

        if ($skipClean -and $detected.Count -eq 0) {
            Write-GUI "  [OK] System is completely clean. Nothing to process.`n"
            return
        }

        $modalRes = Show-ActionModal -Title $ModalTitle -Description $ModalDescription -AuditResults $auditData -EnableRevert:$useRevert
        if ($null -ne $modalRes -and $null -ne $modalRes.Items -and $modalRes.Items.Count -gt 0) {
            if (-not [string]::IsNullOrWhiteSpace($ExecutorFunction)) {
                $execCmd = Get-Command -Name $ExecutorFunction -ErrorAction SilentlyContinue
                if ($null -ne $execCmd) {
                    $invokeParams = @{ SelectedItems = $modalRes.Items }
                    if ($execCmd.Parameters.ContainsKey("Operation")) {
                        $invokeParams["Operation"] = $modalRes.Action
                    }
                    if ($execCmd.Parameters.ContainsKey("ControlsToDisable")) {
                        $invokeParams["ControlsToDisable"] = $ControlsToDisable
                    }
                    foreach ($kvp in $ExecutorExtraParams.GetEnumerator()) {
                        $invokeParams[$kvp.Key] = $kvp.Value
                    }
                    & $ExecutorFunction @invokeParams
                } else {
                    Write-GUI "  [ERROR] Executor function '$ExecutorFunction' was not found. Selected action ($($modalRes.Action)) could not be dispatched.`n"
                }
            }
            if ($null -ne $PostExecuteScript) {
                & $PostExecuteScript $modalRes.Items $modalRes.Action
            }
        } else {
            Write-GUI " -> Operation cancelled.`n"
        }
    }.GetNewClosure())
}
