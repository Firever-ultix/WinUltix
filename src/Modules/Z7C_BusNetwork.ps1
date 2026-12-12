# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z7C_BUSNETWORK.PS1 - PCI MSI/IRQ & NETWORK NDIS TUNER MODULE
# Z7C_BusNetwork: PCI MSI & Core 0 IRQ Affinity Enforcer with live Kernel ETW .sys DPC profiling, PCI endpoint inspector, and NDIS/TCP low-latency network tuner.
# ==========================================

# ------------------------------------------
# Z7C: PCI MSI & IRQ AFFINITY ENFORCER + KERNEL ETW PROFILER
# ------------------------------------------
function Get-UltixStorageControllerDrives {
    param(
        [Parameter(Mandatory=$true)][string]$InstanceId,
        [Parameter(Mandatory=$true)][Microsoft.Win32.RegistryKey]$EnumRoot
    )

    $models  = [System.Collections.Generic.List[string]]::new()
    $seenIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($descEntry in ([WinUltix.PnpTree]::GetDescendants($InstanceId))) {
        $childId = ($descEntry -split '\|', 2)[1]
        if ([string]::IsNullOrWhiteSpace($childId) -or -not $seenIds.Add($childId)) { continue }
        if ([WinUltix.PnpTree]::GetDeviceConfigStatus($childId) -ne 0) { continue }

        $childKey = $EnumRoot.OpenSubKey($childId, $false)
        if ($null -eq $childKey) { continue }
        try {
            $cClass = [string]$childKey.GetValue("Class", "")
            $cGuid  = [string]$childKey.GetValue("ClassGUID", "")
            $cSvc   = [string]$childKey.GetValue("Service", "")

            $isDiskNode = (
                $cClass  -match '^(?i)(DiskDrive|StorageDisks|NvmeDisk)$' -or
                $cGuid   -match '(?i)(4d36e967-e325-11ce-bfc1-08002be10318|75416e63-5912-4dfa-ae8f-3efaccaffb14)' -or
                $cSvc    -match '^(?i)(disk|nvmedisk)$' -or
                $childId -match '^(?i)(SCSI|IDE|NVME)\\DISK'
            )
            if (-not $isDiskNode) { continue }

            # 4-tier zero-WMI drive model resolution (FriendlyName -> BusReportedDesc -> DeviceDesc -> PnP VEN_/PROD_)
            $cName = [string]$childKey.GetValue("FriendlyName", "")
            if ([string]::IsNullOrWhiteSpace($cName)) {
                $cName = [WinUltix.UsbProberV2]::GetBusReportedDesc($childId)
            }
            if ([string]::IsNullOrWhiteSpace($cName)) {
                $cRawDesc = [string]$childKey.GetValue("DeviceDesc", "")
                if ($cRawDesc -notmatch '^(?i)@(disk|nvmedisk)\.inf,') {
                    $cName = Format-UltixDeviceName -RawName $cRawDesc
                }
            }
            if ([string]::IsNullOrWhiteSpace($cName) -and $childId -match '(?i)(?:VEN_([^&\\]+)&)?PROD_([^&\\]+)') {
                $vPart = if ($matches[1]) { ($matches[1] -replace '_', ' ').Trim() } else { "" }
                $pPart = ($matches[2] -replace '_', ' ').Trim()
                if (-not [string]::IsNullOrWhiteSpace($vPart) -and $vPart -notmatch '^(?i)(NVME|ATA|SCSI)$' -and $pPart -notmatch [regex]::Escape($vPart)) {
                    $cName = "$vPart $pPart"
                } else {
                    $cName = $pPart
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($cName)) {
                $models.Add($cName.Trim())
            }
        } finally {
            $childKey.Dispose()
        }
    }

    return @($models)
}

function Get-HardwareState_IRQ {
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    [int64[]]$coreMasks     = @(Get-UltixPhysicalCoreMasks)
    [uint64[]]$coreMasksU64 = @($coreMasks | ForEach-Object { ConvertTo-UltixCoreMaskUInt64 -Mask $_ })
    [uint64]$core0Mask      = if ($coreMasksU64.Count -ge 1) { $coreMasksU64[0] } else { [uint64]3 }

    $pciRoot   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
    $enumRoot  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
    $svcRoot   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
    $classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class", $false)
    if ($null -eq $pciRoot) {
        if ($null -ne $enumRoot)  { $enumRoot.Dispose() }
        if ($null -ne $svcRoot)   { $svcRoot.Dispose() }
        if ($null -ne $classRoot) { $classRoot.Dispose() }
        return @()
    }

    $svcBinaryCache = @{}

    try {
        foreach ($venName in $pciRoot.GetSubKeyNames()) {
            $venKey = $pciRoot.OpenSubKey($venName, $false)
            if ($null -eq $venKey) { continue }
            try {
                foreach ($instName in $venKey.GetSubKeyNames()) {
                    $instanceId = "PCI\$venName\$instName"
                    # Skip phantom/disconnected historical PCI devices
                    if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }

                    $instKey = $venKey.OpenSubKey($instName, $false)
                    if ($null -eq $instKey) { continue }
                    try {
                        $msiKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\MessageSignaledInterruptProperties", $false)
                        if ($null -eq $msiKey) { continue }

                        $msiVal = $null
                        try {
                            $msiVal = $msiKey.GetValue("MSISupported", $null)
                        } finally {
                            $msiKey.Dispose()
                        }

                        $rawDescAttr = [string]$instKey.GetValue("DeviceDesc", "")
                        $rawFriendly = [string]$instKey.GetValue("FriendlyName", "")
                        $rawDevName  = if ($rawDescAttr -match '^@(usbxhci|hdaudbus|hdaudio|stornvme|mshdc)\.inf,') { $rawDescAttr } elseif (-not [string]::IsNullOrWhiteSpace($rawFriendly)) { $rawFriendly } else { $rawDescAttr }
                        $devName = Format-UltixDeviceName -RawName $rawDevName

                        $svcName  = [string]$instKey.GetValue("Service", "")
                        $devClass = [string]$instKey.GetValue("Class", "")
                        $clsGuid  = [string]$instKey.GetValue("ClassGUID", "")
                        $locInfo  = [string]$instKey.GetValue("LocationInformation", "")
                        $isMsiEnabled = ($msiVal -eq 1)

                        # Extract compact PCI Bus:Device.Function tag (e.g. B0E:00.3) from LocationInformation
                        $bdfTag = ""
                        if ($locInfo -match '\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)\)\s*$' -or $locInfo -match '(?<![%\d])(\d+)\D+(?<![%\d])(\d+)\D+(?<![%\d])(\d+)\s*$') {
                            $bdfTag = ("B{0:X2}:{1:X2}.{2}" -f [int]$matches[1], [int]$matches[2], [int]$matches[3])
                        }

                        # Resolve actual kernel driver binary name from Services\<svcName>\ImagePath (e.g. igfx/igfxn -> igdkmd64.sys/igdkmdn64.sys)
                        $etwModuleKey = ""
                        $drvTag       = "N/A (Bus)"

                        if (-not [string]::IsNullOrWhiteSpace($svcName)) {
                            $etwModuleKey = $svcName.ToLowerInvariant()
                            $drvTag       = "$etwModuleKey.sys"
                            if ($null -ne $svcRoot) {
                                if (-not $svcBinaryCache.ContainsKey($svcName)) {
                                    $resolvedMod = $svcName.ToLowerInvariant()
                                    $sKey = $svcRoot.OpenSubKey($svcName, $false)
                                    if ($null -ne $sKey) {
                                        try {
                                            $imgPath = [string]$sKey.GetValue("ImagePath", "")
                                            if ($imgPath -match '(?i)([^\\]+\.sys)\b') {
                                                $resolvedMod = [System.IO.Path]::GetFileNameWithoutExtension($matches[1]).ToLowerInvariant()
                                            }
                                        } finally {
                                            $sKey.Dispose()
                                        }
                                    }
                                    $svcBinaryCache[$svcName] = $resolvedMod
                                }
                                $etwModuleKey = $svcBinaryCache[$svcName]
                                $drvTag       = "$etwModuleKey.sys"
                            }
                        }

                        $prioVal   = $null
                        $policyVal = $null
                        $rawMask   = $null

                        $affKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\Affinity Policy", $false)
                        if ($null -ne $affKey) {
                            try {
                                $prioVal   = $affKey.GetValue("InterruptPriority", $null)
                                $policyVal = $affKey.GetValue("DevicePolicy", $null)
                                $rawMask   = $affKey.GetValue("AssignmentSetOverride", $null)
                            } finally {
                                $affKey.Dispose()
                            }
                        }

                        $prioLabel = switch ($prioVal) {
                            1 { "Low" }
                            2 { "Normal" }
                            3 { "High" }
                            default { "Default" }
                        }

                        $affLabel = "Default"
                        [uint64]$maskInt = 0
                        if ($policyVal -eq 4 -and $null -ne $rawMask) {
                            $maskInt = Get-UltixAffinityOverrideMask -RawValue $rawMask
                        }

                        if ($policyVal -eq 4 -and $maskInt -gt 0) {
                            $coreHint = ""
                            for ($cIdx = 0; $cIdx -lt $coreMasksU64.Count; $cIdx++) {
                                [uint64]$cm = $coreMasksU64[$cIdx]
                                if (($maskInt -band $cm) -eq $maskInt) {
                                    $coreHint = " (C$cIdx)"
                                    break
                                }
                            }
                            if ([string]::IsNullOrEmpty($coreHint) -and ($maskInt -band $core0Mask) -ne 0) {
                                $coreHint = " (C0+)"
                            }
                            $affLabel = "0x$($maskInt.ToString('X'))$coreHint"
                        } elseif ($policyVal -eq 5) {
                            $affLabel = "Spread"
                        }

                        $isOnCore0 = ($policyVal -ne 5) -and (($policyVal -ne 4) -or ($maskInt -eq 0) -or (($maskInt -band $core0Mask) -ne 0))
                        $isGpu     = ($devClass -match '^(?i)Display$' -or $clsGuid -match '(?i)4d36e968-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(nvlddmkm|amdkmdag|amdwddmg|igfx|igfxn)$' -or $devName -match '(?i)(GeForce|Radeon|Arc |HD Graphics|UHD Graphics|Iris)')
                        $isNic     = ($devClass -match '^(?i)Net$' -or $clsGuid -match '(?i)4d36e972-e325-11ce-bfc1-08002be10318' -or $devName -match '(?i)(Ethernet|GbE|Network|Wi-Fi|WiFi|Wireless|802\.11|I219|I225|I226|Killer|Realtek PCI|AQtion|ConnectX)')
                        $isUsb     = ($devClass -match '^(?i)USB$' -or $clsGuid -match '(?i)36fc9e60-c465-11cf-8056-444553540000' -or $svcName -match '^(?i)(USBXHCI|USB4|usbuhci|usbehci)$' -or $devName -match '(?i)(eXtensible Host|Enhanced Host|USB4)')
                        $isStorage = ($clsGuid -match '(?i)(4d36e96a|4d36e97b)-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(stornvme|secnvme|storahci|iaStor)' -or $devName -match '(?i)(NVM Express|SATA AHCI)')
                        $isAudio   = ($devClass -match '^(?i)(MEDIA|Sound)$' -or $clsGuid -match '(?i)4d36e96c-e325-11ce-bfc1-08002be10318' -or $svcName -match '^(?i)(HDAudBus|IntcAzAudAddService|IntcOED)$' -or $devName -match '(?i)High Definition Audio')

                        # Disambiguate generic NVMe/SATA controllers by attached physical drive, USB by PCI B:D.F, and Audio controllers by child HDAUDIO/MEDIA codec
                        if ($isStorage -and -not ($isGpu -or $isNic -or $isUsb -or $isAudio) -and $null -ne $enumRoot) {
                            $diskNames = [System.Collections.Generic.List[string]]::new()
                            foreach ($cName in @(Get-UltixStorageControllerDrives -InstanceId $instanceId -EnumRoot $enumRoot)) {
                                $shortDisk = ($cName -replace '(?i)\s*(SCSI Disk Device|NVMe Disk Device|ATA Device|Disk Device)\s*$', '' -replace '\s+', ' ').Trim()
                                if ($shortDisk.Length -gt 22) { $shortDisk = $shortDisk.Substring(0, 22).Trim() }
                                if (-not [string]::IsNullOrWhiteSpace($shortDisk) -and -not $diskNames.Contains($shortDisk)) {
                                    $diskNames.Add($shortDisk)
                                }
                            }
                            $shortCtrl = if ($svcName -match '^(?i)(stornvme|secnvme)$' -or $rawDescAttr -match '^(?i)@stornvme\.inf,') {
                                "NVMe Controller"
                            } elseif ($svcName -match '^(?i)(storahci|iaStor)' -or $rawDescAttr -match '^(?i)@mshdc\.inf,') {
                                "SATA AHCI Controller"
                            } else {
                                ($devName -replace '^(?i)Standard\s+', '').Trim()
                            }
                            if ($diskNames.Count -gt 0) {
                                $devName = "$shortCtrl [$($diskNames -join ', ')]"
                            } elseif (-not [string]::IsNullOrEmpty($bdfTag)) {
                                $devName = "$shortCtrl [Empty $bdfTag]"
                            } else {
                                $devName = $shortCtrl
                            }
                        } elseif ($isUsb -and -not [string]::IsNullOrEmpty($bdfTag)) {
                            $shortUsb = ($devName `
                                -replace '\s*-\s*\d+[\.,]\d+\s*\(Microsoft\)', '' `
                                -replace '\s*\(Microsoft\)', '' `
                                -replace '(?i)\(TM\)|\(R\)', '' `
                                -replace '(?i)xHCI Compliant Host Controller', 'xHCI' `
                                -replace '(?i)eXtensible Host Controller', 'xHCI' `
                                -replace '\s+', ' ').Trim()
                            if ($shortUsb -notmatch '(?i)(xHCI|USB4)' -and $svcName -match '^(?i)USBXHCI$') {
                                $shortUsb = "$shortUsb xHCI"
                            }

                            if ($svcName -match '^(?i)USB4' -or $shortUsb -match '(?i)Host Router') {
                                $devName = "$shortUsb [$bdfTag]"
                            } else {
                                $usbParents = @([WinUltix.PnpTree]::GetParentChain($instanceId))
                                $usbHops    = @($usbParents | Where-Object { $_ -like "PCI\*" }).Count
                                $routeTag   = if ($venName -match 'DEV_43[A-F0-9]{2}' -or $devName -match '(?i)Chipset') {
                                    "PCH"
                                } elseif ($venName -match 'VEN_8086' -and $usbHops -eq 0 -and $devName -notmatch '(?i)(USB4|Thunderbolt)') {
                                    "DMI"
                                } elseif ($usbHops -le 1) {
                                    "SoC"
                                } elseif ($venName -match 'DEV_2426' -or $devName -match '(?i)USB4') {
                                    "USB4"
                                } else {
                                    "Bridge"
                                }
                                $devName = "$shortUsb [$bdfTag | $routeTag]"
                            }
                        } elseif ($isAudio) {
                            $codecNames = [System.Collections.Generic.List[string]]::new()
                            if ($null -ne $enumRoot) {
                                foreach ($descEntry in ([WinUltix.PnpTree]::GetDescendants($instanceId))) {
                                    $childId = ($descEntry -split '\|', 2)[1]
                                    if ([string]::IsNullOrWhiteSpace($childId)) { continue }
                                    $childKey = $enumRoot.OpenSubKey($childId, $false)
                                    if ($null -ne $childKey) {
                                        try {
                                            $cClass   = [string]$childKey.GetValue("Class", "")
                                            $cDrvRel  = [string]$childKey.GetValue("Driver", "")
                                            $cRawDesc = [string]$childKey.GetValue("DeviceDesc", "")
                                            if ($cClass -notmatch '^(?i)(MEDIA|Sound)$' -and $childId -notmatch '^(?i)(HDAUDIO|INTELAUDIO|ACP)\\') { continue }

                                            $cInfPath  = ""
                                            $cResolved = [string]$childKey.GetValue("FriendlyName", "")
                                            if ($null -ne $classRoot -and -not [string]::IsNullOrWhiteSpace($cDrvRel)) {
                                                $cDrvKey = $classRoot.OpenSubKey($cDrvRel, $false)
                                                if ($null -ne $cDrvKey) {
                                                    try {
                                                        $cInfPath = [string]$cDrvKey.GetValue("InfPath", "")
                                                        if ([string]::IsNullOrWhiteSpace($cResolved)) {
                                                            $cResolved = [string]$cDrvKey.GetValue("DriverDesc", "")
                                                        }
                                                    } finally {
                                                        $cDrvKey.Dispose()
                                                    }
                                                }
                                            }
                                            if ($cRawDesc -match '^@hdaudio\.inf,' -or [string]::IsNullOrWhiteSpace($cResolved)) {
                                                $cResolved = Format-UltixDeviceName -RawName $cRawDesc
                                            }

                                            $isGenericInbox = ($cRawDesc -match '^(?i)@hdaudio\.inf,' -or $cInfPath -match '^(?i)hdaudio\.inf$')
                                            $cClean = ($cResolved -replace '(?i)\(R\)|\(TM\)', '' -replace '(?i)\s*High Definition Audio(\s+Device|\s+Controller)?', ' HD Audio' -replace '(?i)\s*Audio Device\s*$', ' Audio' -replace '\s+', ' ').Trim()

                                            # 100% locale-independent hardware VEN_XXXX lookup when Microsoft's generic hdaudio.inf driver is bound
                                            if ($isGenericInbox -or [string]::IsNullOrWhiteSpace($cClean) -or $cClean -match '^(?i)(HD Audio|Microsoft.*)$') {
                                                $cClean = if ($childId -match 'VEN_10DE')     { "NVIDIA HD Audio" }
                                                elseif ($childId -match 'VEN_10EC')           { "Realtek HD Audio" }
                                                elseif ($childId -match 'VEN_1002')           { "AMD HDMI Audio" }
                                                elseif ($childId -match 'VEN_8086')           { "Intel Display Audio" }
                                                elseif ($childId -match 'VEN_1102')           { "Creative Audio" }
                                                elseif ($childId -match 'VEN_13F6')           { "C-Media Audio" }
                                                elseif ($childId -match 'VEN_14F1')           { "Conexant Audio" }
                                                elseif ($childId -match 'VEN_1106')           { "VIA HD Audio" }
                                                else { "" }
                                            }

                                            if (-not [string]::IsNullOrWhiteSpace($cClean) -and -not $codecNames.Contains($cClean)) {
                                                $codecNames.Add($cClean)
                                            }
                                        } finally {
                                            $childKey.Dispose()
                                        }
                                    }
                                }
                            }

                            # Fallback to PCI Controller Vendor/Device ID if HDAUDIO bus has no active/bound child codec (e.g. unused AM5 Azalia SoC when board uses USB ALC4080)
                            if ($codecNames.Count -eq 0) {
                                $pciAudioVendor = if ($venName -match 'VEN_10DE')                        { "NVIDIA GPU Audio" }
                                elseif ($venName -match 'VEN_1002')                                      { "AMD HDMI Audio" }
                                elseif ($venName -match 'VEN_1022&DEV_(1640|1637|15DE)')                 { "AMD Display Audio" }
                                elseif ($venName -match 'VEN_1022')                                      { "AMD SoC Audio" }
                                elseif ($venName -match 'VEN_8086')                                      { "Intel PCH Audio" }
                                elseif ($venName -match 'VEN_1102')                                      { "Creative Audio" }
                                else                                                                     { "PCI Audio" }

                                $fallbackLabel = if (-not [string]::IsNullOrEmpty($bdfTag)) { "$pciAudioVendor $bdfTag" } else { $pciAudioVendor }
                                $codecNames.Add($fallbackLabel)
                            }

                            # Force compact 'HD Audio' prefix across all OS locales
                            $shortAudio = if ($svcName -match '^(?i)HDAudBus$' -or $rawDevName -match '^(?i)@hdaudbus\.inf,' -or $devName -match '(?i)High Definition Audio') {
                                "HD Audio"
                            } else {
                                $devName.Trim()
                            }
                            $joinedCodecs = ($codecNames -join ', ')
                            if ($shortAudio -notmatch [regex]::Escape($joinedCodecs)) {
                                $devName = "$shortAudio [$joinedCodecs]"
                            }
                        }

                        $deviceRole    = "Other"
                        $sortRank      = 50
                        $adviceText    = "Standard PCI Bus"
                        $isRecommended = $false

                        # Keep GPU and NIC at the top of the table (SortRank 1..4) even after being offloaded to C1
                        if ($isGpu) {
                            $deviceRole = "GPU"
                            if ($isOnCore0) {
                                $sortRank      = 1
                                $isRecommended = $true
                                $adviceText    = "$([char]0x2605) OFFLOAD TO C1 (Heavy GPU DPC)"
                            } else {
                                $sortRank   = 3
                                $adviceText = "$([char]0x2713) Offloaded (Drives dxgkrnl)"
                            }
                        } elseif ($isNic) {
                            $deviceRole = "NIC"
                            if ($isOnCore0) {
                                $sortRank      = 2
                                $isRecommended = $true
                                $adviceText    = "$([char]0x2605) OFFLOAD TO C1 (Drives tcpip/ndis)"
                            } else {
                                $sortRank   = 4
                                $adviceText = "$([char]0x2713) Offloaded (Drives tcpip/ndis)"
                            }
                        } elseif ($isUsb) {
                            $deviceRole = "USB"
                            if ($isOnCore0) {
                                $sortRank   = 10
                                $adviceText = "Optional C2 (HID via Wdf01000)"
                            } else {
                                $sortRank   = 11
                                $adviceText = "$([char]0x2713) Offloaded (HID via Wdf01000)"
                            }
                        } elseif ($isStorage) {
                            $deviceRole = "Storage"
                            $sortRank   = 20
                            $adviceText = "Keep Spread (Multi-Queue I/O)"
                        } elseif ($isAudio) {
                            $deviceRole = "Audio"
                            $sortRank   = 30
                            $adviceText = "Audio Bus (Keep Default MSI)"
                        }

                        $msiBadge     = if ($isMsiEnabled) { "ON" } else { "OFF" }
                        $instFullPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$instanceId"
                        $irqMgmtPath  = "$instFullPath\Device Parameters\Interrupt Management"

                        $results.Add([PSCustomObject]@{
                            UIDisplayName        = "$devName [MSI: $msiBadge | Prio: $prioLabel | Mask: $affLabel | $adviceText]"
                            MsiStatus            = $msiBadge
                            RawDeviceName        = $devName
                            BdfTag               = $bdfTag
                            DeviceRole           = $deviceRole
                            ServiceName          = $etwModuleKey
                            DriverTag            = $drvTag
                            PrioLabel            = $prioLabel
                            AffinityLabel        = $affLabel
                            AdviceText           = $adviceText
                            IsDetected           = $isMsiEnabled
                            IsRecommendedOffload = $isRecommended
                            SortRank             = $sortRank
                            Priority             = $prioVal
                            DevicePolicy         = $policyVal
                            ActionData           = @{
                                IrqMgmtPath  = $irqMgmtPath
                                Path         = "$irqMgmtPath\MessageSignaledInterruptProperties"
                                AffinityPath = "$irqMgmtPath\Affinity Policy"
                                DevicePath   = $instFullPath
                            }
                        })
                    } finally {
                        $instKey.Dispose()
                    }
                }
            } finally {
                $venKey.Dispose()
            }
        }
    } finally {
        $pciRoot.Dispose()
        if ($null -ne $enumRoot)  { $enumRoot.Dispose() }
        if ($null -ne $svcRoot)   { $svcRoot.Dispose() }
        if ($null -ne $classRoot) { $classRoot.Dispose() }
    }

    # Final pass: if any two PCI controllers share the exact same RawDeviceName, append their PCI B:D.F tag
    $nameCounts = @{}
    foreach ($r in $results) {
        $n = $r.RawDeviceName
        $nameCounts[$n] = if ($nameCounts.ContainsKey($n)) { $nameCounts[$n] + 1 } else { 1 }
    }
    foreach ($r in $results) {
        if ($nameCounts[$r.RawDeviceName] -gt 1 -and -not [string]::IsNullOrEmpty($r.BdfTag) -and $r.RawDeviceName -notmatch [regex]::Escape($r.BdfTag)) {
            $r.RawDeviceName = "$($r.RawDeviceName) ($($r.BdfTag))"
            $r.UIDisplayName = "$($r.RawDeviceName) [MSI: $($r.MsiStatus) | Prio: $($r.PrioLabel) | Mask: $($r.AffinityLabel) | $($r.AdviceText)]"
        }
    }

    return @($results | Sort-Object SortRank, RawDeviceName)
}

function Get-UltixPciEndpointSummary {
    param(
        [Parameter(Mandatory=$true)][string]$InstanceId,
        [string]$DeviceRole = "Other"
    )

    $enumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
    if ($null -eq $enumRoot) {
        return [PSCustomObject]@{ Text = "ATTACHED : Enum registry unavailable."; IsAlert = $false }
    }

    try {
        if ($DeviceRole -eq "USB") {
            $usbTree     = Get-UltixUsbPhysicalDevices -InstanceId $InstanceId -EnumRoot $enumRoot
            $physDevices = $usbTree.Devices

            $labels      = [System.Collections.Generic.List[string]]::new()
            $seen        = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            $hubCount    = 0
            $hasMouse    = $false
            $hasHeavy    = $false

            foreach ($phys in $physDevices) {
                $epInfo = Resolve-UltixUsbEndpointInfo -PhysDevice $phys
                if ($epInfo.IsHub)   { $hubCount++; continue }
                if ($epInfo.IsMouse) { $hasMouse = $true }
                if ($epInfo.IsHeavy) { $hasHeavy = $true }

                $entryText = "$($epInfo.ShortTag) $($epInfo.BestName)"
                if ($seen.Add($entryText)) { $labels.Add($entryText) }
            }

            if ($labels.Count -gt 0) {
                $joined = $labels -join "  |  "
                $isContention = ($hasMouse -and $hasHeavy)
                $prefix = if ($isContention) { "ATTACHED [!] CONTENTION : " } else { "ATTACHED : " }
                $full = "$prefix$joined"
                if ($full.Length -gt 162) { $full = $full.Substring(0, 159).TrimEnd() + "..." }
                return [PSCustomObject]@{ Text = $full; IsAlert = $isContention }
            }
            if ($InstanceId -match 'DEV_15B8') {
                return [PSCustomObject]@{ Text = "ATTACHED : Internal SoC USB 2.0 node (unrouted on desktop PCB)"; IsAlert = $false }
            }
            $hubNote = if ($hubCount -gt 0) { " ($hubCount passive onboard hub(s))" } else { "" }
            return [PSCustomObject]@{ Text = "ATTACHED : Idle Root Hub - no active external USB devices$hubNote"; IsAlert = $false }
        }

        if ($DeviceRole -eq "Storage") {
            $driveCounts = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($name in @(Get-UltixStorageControllerDrives -InstanceId $InstanceId -EnumRoot $enumRoot)) {
                $driveCounts[$name] = if ($driveCounts.Contains($name)) { $driveCounts[$name] + 1 } else { 1 }
            }
            $driveLabels = [System.Collections.Generic.List[string]]::new()
            foreach ($k in $driveCounts.Keys) {
                $cnt = $driveCounts[$k]
                $driveLabels.Add($(if ($cnt -gt 1) { "${cnt}x $k" } else { $k }))
            }
            $txt = if ($driveLabels.Count -gt 0) { "DRIVES   : $($driveLabels -join '  |  ')" } else { "DRIVES   : Empty storage controller (no active drives attached)" }
            return [PSCustomObject]@{ Text = $txt; IsAlert = $false }
        }

        if ($DeviceRole -eq "Audio") {
            $codecs = [System.Collections.Generic.List[string]]::new()
            foreach ($entry in ([WinUltix.PnpTree]::GetDescendants($InstanceId))) {
                $childId = ($entry -split '\|', 2)[1]
                if ([string]::IsNullOrWhiteSpace($childId)) { continue }
                if ([WinUltix.PnpTree]::GetDeviceConfigStatus($childId) -ne 0) { continue }
                if ($childId -notmatch '^(?i)(HDAUDIO|INTELAUDIO|ACP)\\') { continue }
                $cKey = $enumRoot.OpenSubKey($childId, $false)
                if ($null -eq $cKey) { continue }
                try {
                    $fn = [string]$cKey.GetValue("FriendlyName", "")
                    if ([string]::IsNullOrWhiteSpace($fn)) { $fn = Format-UltixDeviceName -RawName ([string]$cKey.GetValue("DeviceDesc", "")) }
                    if (-not [string]::IsNullOrWhiteSpace($fn) -and -not $codecs.Contains($fn)) { $codecs.Add($fn) }
                } finally {
                    $cKey.Dispose()
                }
            }
            $txt = if ($codecs.Count -gt 0) { "CODECS   : $($codecs -join '  |  ')" } else { "CODECS   : No active HDAUDIO child codec endpoints" }
            return [PSCustomObject]@{ Text = $txt; IsAlert = $false }
        }

        return [PSCustomObject]@{ Text = "PCI PATH : $InstanceId"; IsAlert = $false }
    } finally {
        $enumRoot.Dispose()
    }
}

function Show-MsiModal {
    param ([string]$Title, [string]$Description)

    $msiEngNote = "Original MSI, InterruptPriority, and Affinity Policy keys are backed up to HKLM:\SOFTWARE\WinUltix\MSI_Backup before modification. Multi-queue NVMe/SATA controllers preserve Spread (DevicePolicy=5); reboot required to activate new IRQ vectors."
    $modal = New-UltixModalDialog -Title $Title -Width 1280 -Height 816 -MinWidth 1280 -MinHeight 716 -EngineeringNote $msiEngNote -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 62

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 10)
    $lblDesc.Size = New-Object System.Drawing.Size(1235, 24)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $lblWarning = New-Object System.Windows.Forms.Label
    $lblWarning.Text = "[!] System reboot is strictly required to apply new MSI vectors, Interrupt Priority, and Core Affinity."
    $lblWarning.UseMnemonic = $false
    $lblWarning.Location = New-Object System.Drawing.Point(15, 35)
    $lblWarning.Size = New-Object System.Drawing.Size(1235, 20)
    $lblWarning.Font = Get-UltixFont -Role "ModalLabel"
    $lblWarning.ForeColor = [System.Drawing.Color]::Orange
    $lblWarning.Anchor = 'Top, Left, Right'

    $lblDpcMonitor = New-Object System.Windows.Forms.Label
    $lblDpcMonitor.UseMnemonic = $false
    $lblDpcMonitor.Location = New-Object System.Drawing.Point(15, 58)
    $lblDpcMonitor.Size = New-Object System.Drawing.Size(1235, 86)
    $lblDpcMonitor.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
    $lblDpcMonitor.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblDpcMonitor.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblDpcMonitor.TextAlign = "TopLeft"
    $lblDpcMonitor.Padding = New-Object System.Windows.Forms.Padding(6, 5, 6, 4)
    $lblDpcMonitor.BorderStyle = "FixedSingle"
    $lblDpcMonitor.Anchor = 'Top, Left, Right'

    $lblDpcLegend = New-Object System.Windows.Forms.Label
    $lblDpcLegend.UseMnemonic = $false
    $lblDpcLegend.Text = "METRICS: Avg Load = Session average ($([char]0x00B5)s/s) | Max = Worst single-call spike ($([char]0x00B5)s) | 1s = Last second load ($([char]0x00B5)s/s) | Alerts: Orange (>=350 $([char]0x00B5)s) | Red (>=1000 $([char]0x00B5)s)"
    $lblDpcLegend.Location = New-Object System.Drawing.Point(15, 146)
    $lblDpcLegend.Size = New-Object System.Drawing.Size(1235, 19)
    $lblDpcLegend.Font = Get-UltixFont -Role "ModalMono"
    $lblDpcLegend.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 220, 232)
    $lblDpcLegend.Anchor = 'Top, Left, Right'

    $lblPrio = New-Object System.Windows.Forms.Label
    $lblPrio.Text = "Priority:"
    $lblPrio.UseMnemonic = $false
    $lblPrio.Location = New-Object System.Drawing.Point(15, 171)
    $lblPrio.Size = New-Object System.Drawing.Size(56, 22)
    $lblPrio.Font = Get-UltixFont -Role "ModalLabel"
    $lblPrio.ForeColor = [System.Drawing.Color]::LightSkyBlue

    $comboPrio = New-Object System.Windows.Forms.ComboBox
    $comboPrio.Location = New-Object System.Drawing.Point(72, 168)
    $comboPrio.Size = New-Object System.Drawing.Size(132, 25)
    $comboPrio.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
    $comboPrio.ForeColor = [System.Drawing.Color]::White
    $comboPrio.DropDownStyle = "DropDownList"
    $comboPrio.Font = Get-UltixFont -Role "ModalInput"
    [void]$comboPrio.Items.AddRange(@("Keep Current", "High (3)", "Normal (2)", "Low (1)", "Undefined (Default)"))
    $comboPrio.SelectedIndex = 0

    $lblTargetCore = New-Object System.Windows.Forms.Label
    $lblTargetCore.Text = "IRQ Core:"
    $lblTargetCore.UseMnemonic = $false
    $lblTargetCore.Location = New-Object System.Drawing.Point(210, 171)
    $lblTargetCore.Size = New-Object System.Drawing.Size(68, 22)
    $lblTargetCore.Font = Get-UltixFont -Role "ModalLabel"
    $lblTargetCore.ForeColor = [System.Drawing.Color]::LightSkyBlue

    $targetCoreChoices = [System.Collections.Generic.List[PSCustomObject]]::new()
    $targetCoreChoices.Add([PSCustomObject]@{ Label = "Keep Current"; Mode = "Keep"; CoreIndex = -1; Mask = [uint64]0 })
    [int64[]]$physCoreMasks = Get-UltixPhysicalCoreMasks
    for ($cIdx = 1; $cIdx -lt $physCoreMasks.Count; $cIdx++) {
        [uint64]$cMaskU64 = ConvertTo-UltixCoreMaskUInt64 -Mask $physCoreMasks[$cIdx]
        $targetCoreChoices.Add([PSCustomObject]@{
            Label     = "Offload -> C$cIdx (0x$($cMaskU64.ToString('X')))"
            Mode      = "Pin"
            CoreIndex = $cIdx
            Mask      = $cMaskU64
        })
    }
    $targetCoreChoices.Add([PSCustomObject]@{ Label = "Default (Core 0 / Auto)"; Mode = "Default"; CoreIndex = 0; Mask = [uint64]0 })

    $comboTargetCore = New-Object System.Windows.Forms.ComboBox
    $comboTargetCore.Location = New-Object System.Drawing.Point(280, 168)
    $comboTargetCore.Size = New-Object System.Drawing.Size(178, 25)
    $comboTargetCore.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
    $comboTargetCore.ForeColor = [System.Drawing.Color]::White
    $comboTargetCore.DropDownStyle = "DropDownList"
    $comboTargetCore.Font = Get-UltixFont -Role "ModalInput"
    foreach ($choice in $targetCoreChoices) {
        [void]$comboTargetCore.Items.Add($choice.Label)
    }
    $comboTargetCore.SelectedIndex = 0

    $chkShowKernel = New-Object System.Windows.Forms.CheckBox
    $chkShowKernel.Text = "Show OS Kernel .sys"
    $chkShowKernel.UseMnemonic = $false
    $chkShowKernel.Location = New-Object System.Drawing.Point(464, 170)
    $chkShowKernel.Size = New-Object System.Drawing.Size(152, 24)
    $chkShowKernel.Font = Get-UltixFont -Role "ModalInput"
    $chkShowKernel.ForeColor = [System.Drawing.Color]::Cyan
    $chkShowKernel.Checked = $true

    $lblSort = New-Object System.Windows.Forms.Label
    $lblSort.Text = "Sort By:"
    $lblSort.UseMnemonic = $false
    $lblSort.Location = New-Object System.Drawing.Point(620, 171)
    $lblSort.Size = New-Object System.Drawing.Size(54, 22)
    $lblSort.Font = Get-UltixFont -Role "ModalLabel"
    $lblSort.ForeColor = [System.Drawing.Color]::LightSkyBlue

    $comboSort = New-Object System.Windows.Forms.ComboBox
    $comboSort.Location = New-Object System.Drawing.Point(676, 168)
    $comboSort.Size = New-Object System.Drawing.Size(238, 25)
    $comboSort.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 45, 45)
    $comboSort.ForeColor = [System.Drawing.Color]::White
    $comboSort.DropDownStyle = "DropDownList"
    $comboSort.Font = Get-UltixFont -Role "ModalInput"
    [void]$comboSort.Items.AddRange(@(
        "Default (Offload Advice $([char]0x2605))",
        "Avg Driver Load ($([char]0x00B5)s/s) [Reliable]",
        "Peak Driver Spike (Max $([char]0x00B5)s)",
        "Live 1s Driver Load ($([char]0x00B5)s/s)",
        "Device / Subsystem Name (A-Z)",
        "Driver Name (.sys)"
    ))
    $comboSort.SelectedIndex = 0

    $btnResetStats = New-UltixButton -Parent $modal -Text "Reset Stats" -X 925 -Y 166 -Width 120 -Height 29 -RGB @(65, 70, 78)
    $btnResetStats.Anchor = 'Top, Right'

    $btnSelRec = New-UltixButton -Parent $modal -Text "Select $([char]0x2605) GPU/NIC" -X 1055 -Y 166 -Width 195 -Height 29 -RGB @(50, 85, 120)
    $btnSelRec.Anchor = 'Top, Right'

    $listView = New-Object System.Windows.Forms.ListView
    $listView.Location = New-Object System.Drawing.Point(15, 202)
    $listView.Size = New-Object System.Drawing.Size(1235, 396)
    $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 230, 236, 242)
    $listView.BorderStyle = "FixedSingle"
    $listView.Font = Get-UltixFont -Role "ModalMono"
    $listView.View = [System.Windows.Forms.View]::Details
    $listView.CheckBoxes = $true
    $listView.FullRowSelect = $true
    $listView.GridLines = $false
    $listView.Anchor = 'Top, Bottom, Left, Right'
    Enable-UltixDoubleBuffer -Control $listView

    $lblDeviceDetails = New-Object System.Windows.Forms.Label
    $lblDeviceDetails.UseMnemonic = $false
    $lblDeviceDetails.Location = New-Object System.Drawing.Point(15, 604)
    $lblDeviceDetails.Size = New-Object System.Drawing.Size(1235, 44)
    $lblDeviceDetails.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 26)
    $lblDeviceDetails.ForeColor = [System.Drawing.Color]::FromArgb(255, 185, 215, 238)
    $lblDeviceDetails.Font = Get-UltixFont -Role "ModalMonoBold"
    $lblDeviceDetails.BorderStyle = "FixedSingle"
    $lblDeviceDetails.Padding = New-Object System.Windows.Forms.Padding(8, 4, 8, 2)
    $lblDeviceDetails.Anchor = 'Bottom, Left, Right'
    $lblDeviceDetails.Text = "SELECTED : Click any PCI device or USB xHCI controller above to inspect connected hardware.`r`nATTACHED : Shows active USB endpoints (Mouse/DAC/KBD/Storage), attached NVMe/SATA drives, and PCI ID."

    $scanState = @{ IsBusy = $false }
    $msiActionControls = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    $endpointDetailCache = @{}

    $listView.Add_SelectedIndexChanged({
        if ($listView.SelectedItems.Count -eq 0) { return }
        $selItem = $listView.SelectedItems[0]
        $dev = $selItem.Tag
        if ($null -eq $dev) { return }

        if ($dev.IsKernelOnly -eq $true) {
            $kMask   = $selItem.SubItems[6].Text
            $kAdvice = $selItem.SubItems[7].Text
            $lblDeviceDetails.ForeColor = [System.Drawing.Color]::FromArgb(255, 135, 195, 225)
            $lblDeviceDetails.Text = "SELECTED : $($dev.RawDeviceName)  |  Driver: $($dev.DriverTag)  |  Inherited IRQ: $kMask`r`nDETAIL   : $kAdvice"
            return
        }

        $instId = ([string]$dev.ActionData.DevicePath) -replace '^HKLM:\\SYSTEM\\CurrentControlSet\\Enum\\', ''
        if (-not $endpointDetailCache.ContainsKey($instId)) {
            $endpointDetailCache[$instId] = Get-UltixPciEndpointSummary -InstanceId $instId -DeviceRole ([string]$dev.DeviceRole)
        }
        $info = $endpointDetailCache[$instId]

        $hdrLine = "SELECTED : $($dev.RawDeviceName)  |  $instId  |  MSI: $($dev.MsiStatus)  |  IRQ: $($dev.AffinityLabel)"
        if ($hdrLine.Length -gt 162) { $hdrLine = $hdrLine.Substring(0, 159).TrimEnd() + "..." }

        $lblDeviceDetails.ForeColor = if ($info.IsAlert) {
            [System.Drawing.Color]::Gold
        } else {
            [System.Drawing.Color]::FromArgb(255, 185, 220, 240)
        }
        $lblDeviceDetails.Text = "$hdrLine`r`n$($info.Text)"
    }.GetNewClosure())

    # Zero-glare dark engineering palette matching Show-UltixGridModal
    $bgEven   = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $bgOdd    = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
    $bgRec    = [System.Drawing.Color]::FromArgb(255, 44, 38, 22)
    $bgWarn   = [System.Drawing.Color]::FromArgb(255, 48, 36, 20)
    $bgSpike  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)

    $fgPciOk  = [System.Drawing.Color]::FromArgb(255, 225, 232, 240)
    $fgMsiOff = [System.Drawing.Color]::FromArgb(255, 165, 205, 245)
    $fgRec    = [System.Drawing.Color]::FromArgb(255, 255, 215, 105)
    $fgKernel = [System.Drawing.Color]::FromArgb(255, 135, 195, 225)
    $fgWarn   = [System.Drawing.Color]::FromArgb(255, 255, 190, 95)
    $fgSpike  = [System.Drawing.Color]::FromArgb(255, 255, 150, 150)

    $sorter = New-Object WinUltix.ListViewColumnSorter
    $listView.ListViewItemSorter = $sorter

    [void]$listView.Columns.Add("MSI", 78)
    [void]$listView.Columns.Add("PCI Device / OS Subsystem", 265)
    [void]$listView.Columns.Add("Driver", 140)
    [void]$listView.Columns.Add("Avg ($([char]0x00B5)s/s)", 100)
    [void]$listView.Columns.Add("Peak | 1s Load", 220)
    [void]$listView.Columns.Add("Priority", 70)
    [void]$listView.Columns.Add("IRQ Mask", 95)
    [void]$listView.Columns.Add("DPC Assessment", 244)

    $styleMsiRow = ({
        param(
            [System.Windows.Forms.ListViewItem]$LvItem,
            [int]$RowIndex,
            $LoadRecord = $null
        )
        $dev = $LvItem.Tag
        $targetBg = if (($RowIndex % 2) -eq 0) { $bgEven } else { $bgOdd }
        $targetFg = $fgPciOk

        if ($null -ne $LoadRecord -and ($LoadRecord.MaxPeakUs -ge 1000.0 -or $LoadRecord.AvgUsPerSec -ge 50000.0)) {
            $targetBg = $bgSpike
            $targetFg = $fgSpike
        } elseif ($null -ne $LoadRecord -and $LoadRecord.MaxPeakUs -ge 350.0) {
            $targetBg = $bgWarn
            $targetFg = $fgWarn
        } elseif ($null -ne $dev) {
            if ($dev.IsKernelOnly -eq $true) {
                $targetFg = $fgKernel
            } elseif ($dev.IsRecommendedOffload) {
                $targetBg = $bgRec
                $targetFg = $fgRec
            } elseif (-not $dev.IsDetected) {
                $targetFg = $fgMsiOff
            }
        }

        if ($LvItem.BackColor -ne $targetBg) { $LvItem.BackColor = $targetBg }
        if ($LvItem.ForeColor -ne $targetFg) { $LvItem.ForeColor = $targetFg }
    }.GetNewClosure())

    $reapplyAllRowShading = ({
        for ($idx = 0; $idx -lt $listView.Items.Count; $idx++) {
            $it = $listView.Items[$idx]
            $dev = $it.Tag
            $curBg = $it.BackColor
            if ($curBg -ne $bgSpike -and $curBg -ne $bgWarn) {
                $newBg = if ($null -ne $dev -and $dev.IsRecommendedOffload -and $dev.IsKernelOnly -ne $true) {
                    $bgRec
                } elseif (($idx % 2) -eq 0) {
                    $bgEven
                } else {
                    $bgOdd
                }
                if ($it.BackColor -ne $newBg) { $it.BackColor = $newBg }
            }
        }
    }.GetNewClosure())

    $listView.Add_ItemCheck({
        param($src, $e)
        $lvItem = $src.Items[$e.Index]
        if ($scanState.IsBusy -or $null -eq $lvItem -or $null -eq $lvItem.Tag -or $lvItem.Tag.IsKernelOnly -eq $true) {
            $e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
        }
    }.GetNewClosure())

    $sortSyncGuard = @{ SuppressCombo = $false }

    $sortByLive1sLoad = ({
        $listView.ListViewItemSorter = $null
        $sorted1s = @($listView.Items | Sort-Object -Descending {
            $m1s = [regex]::Match($_.SubItems[4].Text, '1s:\s*([0-9]+(?:\.[0-9]+)?)')
            if ($m1s.Success) { [double]$m1s.Groups[1].Value } else { -1.0 }
        }, {
            $mMax = [regex]::Match($_.SubItems[4].Text, 'Max:\s*([0-9]+)')
            if ($mMax.Success) { [double]$mMax.Groups[1].Value } else { 0.0 }
        })

        $orderChanged = ($sorted1s.Count -ne $listView.Items.Count)
        if (-not $orderChanged) {
            for ($idx = 0; $idx -lt $sorted1s.Count; $idx++) {
                if (-not [object]::ReferenceEquals($sorted1s[$idx], $listView.Items[$idx])) {
                    $orderChanged = $true
                    break
                }
            }
        }

        if ($orderChanged) {
            $listView.Items.Clear()
            foreach ($si in $sorted1s) { [void]$listView.Items.Add($si) }
        }
        $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::None
        $listView.ListViewItemSorter = $sorter
    }.GetNewClosure())

    $applySortMode = ({
        $listView.BeginUpdate()
        switch ($comboSort.SelectedIndex) {
            0 {
                $listView.ListViewItemSorter = $null
                $sortedItems = @($listView.Items | Sort-Object { $_.Tag.SortRank }, { $_.Tag.RawDeviceName })
                $listView.Items.Clear()
                foreach ($si in $sortedItems) { [void]$listView.Items.Add($si) }
                $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::None
                $listView.ListViewItemSorter = $sorter
            }
            1 { $sorter.ColumnToSort = 3; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending; $listView.Sort() }
            2 { $sorter.ColumnToSort = 4; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending; $listView.Sort() }
            3 { & $sortByLive1sLoad }
            4 { $sorter.ColumnToSort = 1; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending;  $listView.Sort() }
            5 { $sorter.ColumnToSort = 2; $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending;  $listView.Sort() }
        }
        & $reapplyAllRowShading
        $listView.EndUpdate()
    }.GetNewClosure())

    $comboSort.Add_SelectedIndexChanged({
        if ($sortSyncGuard.SuppressCombo -or $scanState.IsBusy) { return }
        if ($comboSort.SelectedIndex -ge 0) {
            & $applySortMode
        }
    }.GetNewClosure())

    $chkShowKernel.Add_CheckedChanged({
        if ($scanState.IsBusy) { return }
        if (-not $chkShowKernel.Checked) {
            $listView.BeginUpdate()
            for ($i = $listView.Items.Count - 1; $i -ge 0; $i--) {
                $rowTag = $listView.Items[$i].Tag
                if ($null -ne $rowTag -and $rowTag.IsKernelOnly -eq $true) {
                    $listView.Items.RemoveAt($i)
                }
            }
            & $reapplyAllRowShading
            $listView.EndUpdate()
        } else {
            & $applySortMode
        }
    }.GetNewClosure())

    $listView.Add_ColumnClick({
        param($src, $e)
        if ($scanState.IsBusy) { return }
        $listView.BeginUpdate()
        if ($e.Column -eq $sorter.ColumnToSort) {
            if ($sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Descending) {
                $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
            } else {
                $sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending
            }
        } else {
            $sorter.ColumnToSort = $e.Column
            $sorter.OrderOfSort = if ($e.Column -in @(3, 4)) {
                [System.Windows.Forms.SortOrder]::Descending
            } else {
                [System.Windows.Forms.SortOrder]::Ascending
            }
        }
        $listView.Sort()
        & $reapplyAllRowShading
        $listView.EndUpdate()

        # Deselect combo preset (-1) when sorting via column headers so selecting 'Default (Offload Advice *)' always fires SelectedIndexChanged
        $sortSyncGuard.SuppressCombo = $true
        $comboSort.SelectedIndex = -1
        $sortSyncGuard.SuppressCombo = $false
    }.GetNewClosure())

    $etwStarted = $false
    try {
        $etwStarted = [WinUltix.DpcDriverProfiler]::Start()
    } catch {
        $etwStarted = $false
        Write-GUI " -> [!] Kernel ETW DPC profiler could not start (session busy or restricted): $($_.Exception.Message)"
    }

    $btnResetStats.Add_Click({
        if ($scanState.IsBusy) { return }
        if ($etwStarted) {
            [WinUltix.DpcDriverProfiler]::ResetStats()
            $listView.BeginUpdate()
            for ($i = $listView.Items.Count - 1; $i -ge 0; $i--) {
                $lvItem = $listView.Items[$i]
                $dev = $lvItem.Tag
                if ($null -ne $dev -and $dev.IsKernelOnly -eq $true) {
                    $listView.Items.RemoveAt($i)
                    continue
                }
                $lvItem.SubItems[3].Text = "   0.0 $([char]0x00B5)s/s"
                $lvItem.SubItems[4].Text = "Max:    0 $([char]0x00B5)s (1s: 0.0)"
            }
            for ($r = 0; $r -lt $listView.Items.Count; $r++) {
                & $styleMsiRow $listView.Items[$r] $r $null
            }
            $listView.EndUpdate()
        }
    }.GetNewClosure())

    $pciServiceKeys = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $roleMaskMap    = @{
        "GPU"     = "-> Default"
        "NIC"     = "-> Default"
        "USB"     = "-> Default"
        "Storage" = "-> Spread"
        "Audio"   = "-> Default"
        "System"  = "All / C0"
    }

    $kernelRoleCatalog = @{
        "dxgkrnl"   = @{ Name = "[OS] DirectX Graphics Kernel";        Role = "GPU";     Advice = "Follows GPU IRQ (nvlddmkm/amdkmdag)" }
        "dxgmms2"   = @{ Name = "[OS] DirectX Video Memory Manager";   Role = "GPU";     Advice = "Follows GPU VRAM Paging / IRQ" }
        "wdf01000"  = @{ Name = "[OS] KMDF Driver Framework Runtime";  Role = "USB";     Advice = "Aggregates USBXHCI / HID / Audio DPCs" }
        "ndis"      = @{ Name = "[OS] NDIS Network Subsystem";         Role = "NIC";     Advice = "Aggregates NIC IRQ (Offload NIC -> C1)" }
        "tcpip"     = @{ Name = "[OS] Windows TCP/IP Network Stack";   Role = "NIC";     Advice = "Direct RSS / NIC Stack (Offload NIC -> C1)" }
        "usbport"   = @{ Name = "[OS] USB 2.0 EHCI Port Driver";       Role = "USB";     Advice = "Legacy USB 2.0 EHCI Host Wrapper" }
        "usbaudio2" = @{ Name = "[OS] USB Audio 2.0 Class Driver";     Role = "USB";     Advice = "Follows USB XHCI Controller Core" }
        "portcls"   = @{ Name = "[OS] PortCls Audio Class Driver";     Role = "Audio";   Advice = "Follows HD Audio / PCIe Sound Core" }
        "ks"        = @{ Name = "[OS] Kernel Streaming Audio/Video";   Role = "Audio";   Advice = "Audio/Video Kernel Pin Dispatcher" }
        "ntoskrnl"  = @{ Name = "[OS] Windows NT Executive & Timer";   Role = "System";  Advice = "OS Scheduler & Timer (Core 0 / All)" }
        "hal"       = @{ Name = "[OS] Hardware Abstraction Layer";     Role = "System";  Advice = "Hardware Timer & APIC Routing" }
        "acpi"      = @{ Name = "[OS] ACPI Power & Thermal Driver";    Role = "System";  Advice = "BIOS AML / EC Polling (Core 0)" }
        "storport"  = @{ Name = "[OS] Storage Port Miniport Driver";   Role = "Storage"; Advice = "Aggregates NVMe / SATA Multi-Queue" }
        "classpnp"  = @{ Name = "[OS] Storage Class PnP Driver";       Role = "Storage"; Advice = "Follows Disk / Storage I/O Stack" }
        "fltmgr"    = @{ Name = "[OS] Filesystem Filter Manager";      Role = "Storage"; Advice = "Storage I/O Minifilter Stack" }
        "ntfs"      = @{ Name = "[OS] NTFS File System Driver";        Role = "Storage"; Advice = "Volume Metadata & File I/O Stack" }
        "iorate"    = @{ Name = "[OS] Volume I/O Rate Filter Driver";  Role = "Storage"; Advice = "OS Disk QoS & Storage I/O Limiter" }
        "symcryptk" = @{ Name = "[OS] Windows Kernel Crypto Library";  Role = "System";  Advice = "IPsec / SMB / TLS Kernel Crypto" }
        "mouclass"  = @{ Name = "[OS] Mouse Class Driver";             Role = "USB";     Advice = "Follows USB XHCI / HID Core" }
        "kbdclass"  = @{ Name = "[OS] Keyboard Class Driver";          Role = "USB";     Advice = "Follows USB XHCI / HID Core" }
    }

    $refreshData = ({
        $uiModal      = $modal
        $uiListView   = $listView
        $uiDetails    = $lblDeviceDetails
        $uiScanState  = $scanState
        $uiPciKeys    = $pciServiceKeys
        $uiEpCache    = $endpointDetailCache
        $uiRoleMasks  = $roleMaskMap
        $uiEtwStarted = $etwStarted
        $uiStyleRow   = $styleMsiRow
        $uiSorter     = $sorter
        $uiApplySort  = $applySortMode
        $uiBgSpike    = $bgSpike
        $uiFgSpike    = $fgSpike

        if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }

        $previouslyChecked = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($chkIt in $uiListView.CheckedItems) {
            if ($null -ne $chkIt.Tag -and $null -ne $chkIt.Tag.ActionData -and $chkIt.Tag.ActionData.DevicePath) {
                [void]$previouslyChecked.Add([string]$chkIt.Tag.ActionData.DevicePath)
            }
        }

        if ($comboSort.SelectedIndex -lt 0) {
            $sortSyncGuard.SuppressCombo = $true
            $comboSort.SelectedIndex = 0
            $sortSyncGuard.SuppressCombo = $false
        }

        $scanState.IsBusy = $true
        $uiListView.BeginUpdate()
        $uiListView.ListViewItemSorter = $null
        $uiListView.Items.Clear()
        $pciServiceKeys.Clear()
        $endpointDetailCache.Clear()

        $loadItem = New-Object System.Windows.Forms.ListViewItem("...")
        [void]$loadItem.SubItems.Add("Scanning PCI bus, MSI capabilities & IRQ affinity policies in background...")
        [void]$loadItem.SubItems.Add("---")
        [void]$loadItem.SubItems.Add("---")
        [void]$loadItem.SubItems.Add("---")
        [void]$loadItem.SubItems.Add("---")
        [void]$loadItem.SubItems.Add("---")
        [void]$loadItem.SubItems.Add("Background Runspace")
        $loadItem.BackColor = $bgEven
        $loadItem.ForeColor = [System.Drawing.Color]::LightSkyBlue
        [void]$uiListView.Items.Add($loadItem)
        $uiListView.EndUpdate()

        if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
            $uiDetails.ForeColor = [System.Drawing.Color]::LightSkyBlue
            $uiDetails.Text = "SCANNING : Enumerating active PCI devices, MSI vectors, and IRQ affinity policies in background...`r`nATTACHED : Live 1Hz CPU/ETW telemetry remains active while PCI inventory loads."
        }
        Update-Progress 10

        $sbIrq = (Get-Command -Name Get-HardwareState_IRQ).ScriptBlock
        $ctrlArr = [System.Windows.Forms.Control[]]$msiActionControls.ToArray()

        $onIrqError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            Write-GUI " -> [ERROR] PCI MSI/IRQ scan failed: $ErrMsg"
            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }

            $uiListView.BeginUpdate()
            $uiListView.Items.Clear()
            $errItem = New-Object System.Windows.Forms.ListViewItem("ERR")
            [void]$errItem.SubItems.Add("PCI MSI/IRQ hardware scan failed: $ErrMsg")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("Error")
            $errItem.BackColor = $uiBgSpike
            $errItem.ForeColor = $uiFgSpike
            [void]$uiListView.Items.Add($errItem)
            $uiListView.EndUpdate()

            if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
                $uiDetails.ForeColor = $uiFgSpike
                $uiDetails.Text = "ERROR    : PCI MSI/IRQ scan failed: $ErrMsg`r`nATTACHED : Check Main Log / Expert Console for diagnostic details."
            }
        }.GetNewClosure())

        $onIrqComplete = ({
            param($output)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }

            [array]$auditData = @($output | Where-Object { $null -ne $_ })

            $uiListView.BeginUpdate()
            $uiListView.ListViewItemSorter = $null
            $uiListView.Items.Clear()
            $uiPciKeys.Clear()
            $uiEpCache.Clear()

            # Compute inherited IRQ Mask summary per hardware role (GPU, NIC, USB, Storage, Audio) for KERNEL rows
            foreach ($rName in @("GPU", "NIC", "USB", "Storage", "Audio")) {
                $rItems = @($auditData | Where-Object { $_.DeviceRole -eq $rName })
                if ($rItems.Count -eq 0) {
                    $uiRoleMasks[$rName] = if ($rName -eq "Storage") { "-> Spread" } else { "-> Default" }
                    continue
                }
                $uMasks = @($rItems | Select-Object -ExpandProperty AffinityLabel -Unique)
                if ($uMasks.Count -eq 1) {
                    $uiRoleMasks[$rName] = "-> $($uMasks[0])"
                } else {
                    $customMasks = @($uMasks | Where-Object { $_ -ne "Default" -and $_ -ne "Spread" })
                    if ($customMasks.Count -gt 0) {
                        $uiRoleMasks[$rName] = "-> $($customMasks[0])*"
                    } elseif ($uMasks -contains "Spread") {
                        $uiRoleMasks[$rName] = "-> Spread"
                    } else {
                        $uiRoleMasks[$rName] = "-> Default"
                    }
                }
            }

            $rIdx = 0
            foreach ($item in $auditData) {
                if (-not [string]::IsNullOrWhiteSpace($item.ServiceName)) {
                    [void]$uiPciKeys.Add($item.ServiceName.ToLowerInvariant())
                }
                $item | Add-Member -NotePropertyName IsKernelOnly -NotePropertyValue $false -Force
                $lvItem = New-Object System.Windows.Forms.ListViewItem($item.MsiStatus)
                [void]$lvItem.SubItems.Add($item.RawDeviceName)
                [void]$lvItem.SubItems.Add($item.DriverTag)
                $initAvg  = if ($uiEtwStarted) { "   0.0 $([char]0x00B5)s/s" } else { "N/A (ETW Busy)" }
                $initPeak = if ($uiEtwStarted) { "Max:    0 $([char]0x00B5)s (1s: 0.0)" } else { "N/A" }
                [void]$lvItem.SubItems.Add($initAvg)
                [void]$lvItem.SubItems.Add($initPeak)
                [void]$lvItem.SubItems.Add($item.PrioLabel)
                [void]$lvItem.SubItems.Add($item.AffinityLabel)
                [void]$lvItem.SubItems.Add($item.AdviceText)
                $lvItem.Tag = $item
                $lvItem.Checked = $previouslyChecked.Contains([string]$item.ActionData.DevicePath)

                & $uiStyleRow $lvItem $rIdx $null
                [void]$uiListView.Items.Add($lvItem)
                $rIdx++
            }
            $uiListView.ListViewItemSorter = $uiSorter
            $uiListView.EndUpdate()
            & $uiApplySort

            if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
                $uiDetails.ForeColor = [System.Drawing.Color]::FromArgb(255, 185, 215, 238)
                $uiDetails.Text = "SELECTED : Click any PCI device or USB xHCI controller above to inspect connected hardware.`r`nATTACHED : Shows active USB endpoints (Mouse/DAC/KBD/Storage), attached NVMe/SATA drives, and PCI ID."
            }
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $sbIrq -ControlsToDisable $ctrlArr -OnComplete $onIrqComplete -OnError $onIrqError
    }.GetNewClosure())

    $dpcState = @{ PrevCounts = $null; IsRunning = $true; LastSnap = $null }
    Update-UltixDpcMonitorUI -TargetLabel $lblDpcMonitor -State $dpcState
    if ($etwStarted) {
        $lblDpcMonitor.Text += "`r`nTOP .SYS (AVG) | Sampling real-time kernel ETW ISR/DPC driver routines..."
    } else {
        $lblDpcMonitor.Text += "`r`nTOP .SYS (AVG) | [Kernel ETW session occupied by another profiler]"
    }

    $dpcTimer = New-Object System.Windows.Forms.Timer
    $dpcTimer.Interval = 1000
    $dpcTimer.Tag = @{
        Modal          = $modal
        Label          = $lblDpcMonitor
        ListView       = $listView
        Sorter         = $sorter
        ComboSort      = $comboSort
        Sort1s         = $sortByLive1sLoad
        ChkKernel      = $chkShowKernel
        PciKeys        = $pciServiceKeys
        KernelCatalog  = $kernelRoleCatalog
        RoleMasks      = $roleMaskMap
        State          = $dpcState
        ScanState      = $scanState
        EtwEnabled     = $etwStarted
        StyleRow       = $styleMsiRow
    }
    $dpcTimer.Add_Tick({
        $ctx = $this.Tag
        if ($null -eq $ctx -or $ctx.Modal.IsDisposed -or $ctx.Label.IsDisposed) {
            $this.Stop()
            return
        }
        Update-UltixDpcMonitorUI -TargetLabel $ctx.Label -State $ctx.State

        if (-not $ctx.EtwEnabled) {
            $ctx.Label.Text += "`r`nTOP .SYS (AVG) | [Kernel ETW session occupied by another profiler]"
            return
        }

        $drvSamples = @([WinUltix.DpcDriverProfiler]::SampleDriverLoads())
        $drvLookup  = @{}
        $elapsedSec = 1
        foreach ($rec in $drvSamples) {
            $drvLookup[$rec.ServiceKey] = $rec
            if ($rec.ElapsedSec -gt $elapsedSec) { $elapsedSec = $rec.ElapsedSec }
        }

        $topDrivers = @($drvSamples | Sort-Object @{Expression="AvgUsPerSec"; Descending=$true}, @{Expression="MaxPeakUs"; Descending=$true} | Select-Object -First 3)
        $timeTag = if ($elapsedSec -ge 600) { "{0}m" -f [int]($elapsedSec / 60) } else { "{0}s" -f $elapsedSec }
        $hdrTag  = ("TOP .SYS ({0,4})" -f $timeTag)

        if ($topDrivers.Count -gt 0) {
            $topParts = [System.Collections.Generic.List[string]]::new()
            $rank = 1
            foreach ($td in $topDrivers) {
                $topParts.Add("$rank. $($td.DriverName) (Avg: $($td.AvgUsPerSec) $([char]0x00B5)s/s | Max: $([math]::Round($td.MaxPeakUs, 0)) $([char]0x00B5)s)")
                $rank++
            }
            $ctx.Label.Text += "`r`n$hdrTag | " + ($topParts -join "   ")
        } else {
            $ctx.Label.Text += "`r`n$hdrTag | Idle (<0.1 $([char]0x00B5)s/s kernel driver ISR/DPC activity)"
        }

        $lv = $ctx.ListView
        $st = $ctx.Sorter
        $cbSort = $ctx.ComboSort
        if (-not $ctx.ScanState.IsBusy -and $null -ne $lv -and -not $lv.IsDisposed) {
            $existingKernelRows = @{}
            $addedKernelRow     = $false
            for ($r = 0; $r -lt $lv.Items.Count; $r++) {
                $lvItem = $lv.Items[$r]
                $dev = $lvItem.Tag
                if ($null -eq $dev) { continue }
                $svcKey = if ($dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
                if ($dev.IsKernelOnly -eq $true) {
                    $existingKernelRows[$svcKey] = $lvItem
                    $kMeta = $ctx.KernelCatalog[$svcKey]
                    $kRole = if ($null -ne $kMeta -and $kMeta.Role) { $kMeta.Role } else { "System" }
                    $inheritedMask = if ($ctx.RoleMasks.ContainsKey($kRole)) { $ctx.RoleMasks[$kRole] } else { "All / C0" }
                    if ($lvItem.SubItems[6].Text -ne $inheritedMask) { $lvItem.SubItems[6].Text = $inheritedMask }
                }

                $rec = $drvLookup[$svcKey]
                if ($null -ne $rec -and ($rec.AvgUsPerSec -gt 0 -or $rec.MaxPeakUs -gt 0)) {
                    $avgText  = ("{0,6:0.0} $([char]0x00B5)s/s" -f $rec.AvgUsPerSec)
                    $peakText = ("Max: {0,4:0} $([char]0x00B5)s (1s: {1:0.0})" -f $rec.MaxPeakUs, $rec.UsPerSec)
                } else {
                    $avgText = "   0.0 $([char]0x00B5)s/s"
                    # Indicate kernel dispatcher wrapper when PCI miniport delegates ISR/DPC to Wdf01000 / tcpip / ndis / storport
                    if ($svcKey -match '^(usbxhci|usb4hostrouter|hdaudbus)$') {
                        $peakText = "Max:    0 $([char]0x00B5)s (via Wdf01000)"
                    } elseif ($dev.SortRank -in @(2, 4)) {
                        $hasTcp = ($drvLookup.ContainsKey("tcpip") -and $drvLookup["tcpip"].AvgUsPerSec -ge 0.5)
                        $hasNds = ($drvLookup.ContainsKey("ndis")  -and $drvLookup["ndis"].AvgUsPerSec  -ge 0.5)
                        $viaNet = if ($hasTcp -and -not $hasNds) { "via tcpip.sys" } elseif ($hasNds -and -not $hasTcp) { "via ndis.sys" } else { "via tcpip/ndis" }
                        $peakText = "Max:    0 $([char]0x00B5)s ($viaNet)"
                    } elseif ($svcKey -match '^(storahci|stornvme|secnvme|iastor)') {
                        $peakText = "Max:    0 $([char]0x00B5)s (via storport)"
                    } else {
                        $peakText = "Max:    0 $([char]0x00B5)s (1s: 0.0)"
                    }
                }

                if ($lvItem.SubItems[3].Text -ne $avgText)  { $lvItem.SubItems[3].Text = $avgText }
                if ($lvItem.SubItems[4].Text -ne $peakText) { $lvItem.SubItems[4].Text = $peakText }

                & $ctx.StyleRow $lvItem $r $rec
            }

            if ($ctx.ChkKernel.Checked) {
                foreach ($rec in $drvSamples) {
                    if ($ctx.PciKeys.Contains($rec.ServiceKey)) { continue }
                    if ($existingKernelRows.ContainsKey($rec.ServiceKey)) { continue }
                    if ($rec.AvgUsPerSec -lt 1.0 -and $rec.MaxPeakUs -lt 15.0) { continue }

                    $meta = $ctx.KernelCatalog[$rec.ServiceKey]
                    $sysTitle  = if ($null -ne $meta) { $meta.Name } else { "[OS] $($rec.DriverName) Subsystem" }
                    $sysAdvice = if ($null -ne $meta) { $meta.Advice } else { "OS Kernel Driver (Non-PCI)" }
                    $sysRole   = if ($null -ne $meta -and $meta.Role) { $meta.Role } else { "System" }
                    $sysMask   = if ($ctx.RoleMasks.ContainsKey($sysRole)) { $ctx.RoleMasks[$sysRole] } else { "All / C0" }

                    $kItemObj = [PSCustomObject]@{
                        RawDeviceName        = $sysTitle
                        ServiceName          = $rec.ServiceKey
                        DriverTag            = $rec.DriverName
                        IsDetected           = $true
                        IsRecommendedOffload = $false
                        IsKernelOnly         = $true
                        SortRank             = 90
                    }

                    $kLv = New-Object System.Windows.Forms.ListViewItem("KERNEL")
                    [void]$kLv.SubItems.Add($sysTitle)
                    [void]$kLv.SubItems.Add($rec.DriverName)
                    [void]$kLv.SubItems.Add(("{0,6:0.0} $([char]0x00B5)s/s" -f $rec.AvgUsPerSec))
                    [void]$kLv.SubItems.Add(("Max: {0,4:0} $([char]0x00B5)s (1s: {1:0.0})" -f $rec.MaxPeakUs, $rec.UsPerSec))
                    [void]$kLv.SubItems.Add("System")
                    [void]$kLv.SubItems.Add($sysMask)
                    [void]$kLv.SubItems.Add($sysAdvice)
                    $kLv.Tag = $kItemObj

                    & $ctx.StyleRow $kLv $lv.Items.Count $rec
                    [void]$lv.Items.Add($kLv)
                    $addedKernelRow = $true
                }
            }

            if ([System.Windows.Forms.Control]::MouseButtons -eq [System.Windows.Forms.MouseButtons]::None) {
                if ($null -ne $cbSort -and $cbSort.SelectedIndex -eq 3 -and $null -ne $ctx.Sort1s) {
                    $lv.BeginUpdate()
                    & $ctx.Sort1s
                    for ($r = 0; $r -lt $lv.Items.Count; $r++) {
                        $it  = $lv.Items[$r]
                        $dev = $it.Tag
                        $svcKey = if ($null -ne $dev -and $dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
                        & $ctx.StyleRow $it $r $drvLookup[$svcKey]
                    }
                    $lv.EndUpdate()
                } elseif ($st.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None -and
                    ($st.ColumnToSort -in @(3, 4) -or $addedKernelRow)) {
                    $needsResort = $addedKernelRow
                    if (-not $needsResort) {
                        for ($i = 0; $i -lt ($lv.Items.Count - 1); $i++) {
                            if ($st.Compare($lv.Items[$i], $lv.Items[$i + 1]) -gt 0) {
                                $needsResort = $true
                                break
                            }
                        }
                    }
                    if ($needsResort) {
                        $lv.BeginUpdate()
                        $lv.Sort()
                        for ($r = 0; $r -lt $lv.Items.Count; $r++) {
                            $it  = $lv.Items[$r]
                            $dev = $it.Tag
                            $svcKey = if ($null -ne $dev -and $dev.ServiceName) { $dev.ServiceName.ToLowerInvariant() } else { "pci" }
                            & $ctx.StyleRow $it $r $drvLookup[$svcKey]
                        }
                        $lv.EndUpdate()
                    }
                }
            }
        }
    })

    $btnSelRec.Tag = @{
        ListView        = $listView
        ComboTargetCore = $comboTargetCore
        ComboPrio       = $comboPrio
    }
    $btnSelRec.Add_Click({
        $ctx = $this.Tag
        $lv  = $ctx.ListView
        $matchedRec = 0
        $lv.BeginUpdate()
        foreach ($lvItem in $lv.Items) {
            $dev = $lvItem.Tag
            $shouldCheck = ($null -ne $dev -and $dev.IsKernelOnly -ne $true -and [bool]$dev.IsRecommendedOffload)
            $lvItem.Checked = $shouldCheck
            if ($shouldCheck) { $matchedRec++ }
        }
        $lv.EndUpdate()
        if ($matchedRec -eq 0) {
            [System.Windows.Forms.MessageBox]::Show("All primary GPU and Network controllers are already offloaded from Core 0.", "WinUltix - MSI & IRQ Enforcer") | Out-Null
            return
        }
        if ($ctx.ComboTargetCore.SelectedIndex -eq 0 -and $ctx.ComboTargetCore.Items.Count -gt 1) {
            $ctx.ComboTargetCore.SelectedIndex = 1
        }
        if ($ctx.ComboPrio.SelectedIndex -eq 0) { $ctx.ComboPrio.SelectedIndex = 1 }
    })

    $getCoreMaskBytes = ({
        param([uint64]$MaskVal)
        $fullBytes = [BitConverter]::GetBytes($MaskVal)
        $len = 8
        while ($len -gt 1 -and $fullBytes[$len - 1] -eq 0) { $len-- }
        [byte[]]$trimmed = New-Object byte[] $len
        [Array]::Copy($fullBytes, 0, $trimmed, 0, $len)
        return ,$trimmed
    }.GetNewClosure())

    $getSafeBackupKeyName = ({
        param([string]$FullMsiPath)
        $relPciPath = $FullMsiPath -replace '^(?i).*?\\Enum\\', '' -replace '(?i)\\Device Parameters\\.*$', ''
        $b64Safe = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($relPciPath)).Replace('/', '_')
        if ($b64Safe.Length -gt 240) {
            $md5 = [System.Security.Cryptography.MD5]::Create()
            try {
                $hash = [System.BitConverter]::ToString($md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($FullMsiPath))).Replace('-', '')
            } finally {
                $md5.Dispose()
            }
            return "PCI_$hash"
        }
        return $b64Safe
    }.GetNewClosure())

    $btnForceMSI = New-UltixButton -Parent $modal -Text "Apply MSI & Policy" -X 15 -Y 654 -Width 185 -Height 40 -RGB @(150, 60, 60)
    $btnForceMSI.Anchor = 'Bottom, Left'
    $btnForceMSI.Add_Click({
        if ($scanState.IsBusy) { return }

        $selectedTargets = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($lvItem in $listView.CheckedItems) {
            $dev = $lvItem.Tag
            if ($null -eq $dev -or $dev.IsKernelOnly -eq $true) { continue }
            $msiPath = [string]$dev.ActionData.Path
            $selectedTargets.Add([PSCustomObject]@{
                RawDeviceName = [string]$dev.RawDeviceName
                DeviceRole    = [string]$dev.DeviceRole
                DevicePolicy  = $dev.DevicePolicy
                MsiPath       = $msiPath
                AffinityPath  = [string]$dev.ActionData.AffinityPath
                SafeKey       = (& $getSafeBackupKeyName $msiPath)
            })
        }

        if ($selectedTargets.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show($modal, "No PCI devices selected. Check the devices you want to configure (or click 'Select $([char]0x2605) GPU/NIC').", "WinUltix - MSI & IRQ Enforcer")
            return
        }

        $prioSelection = [string]$comboPrio.SelectedItem
        $affIdx = $comboTargetCore.SelectedIndex
        $affChoice = if ($affIdx -ge 0 -and $affIdx -lt $targetCoreChoices.Count) { $targetCoreChoices[$affIdx] } else { $targetCoreChoices[0] }
        $affMode = [string]$affChoice.Mode
        [byte[]]$offloadBytes = if ($affMode -eq "Pin" -and $affChoice.Mask -gt 0) { &$getCoreMaskBytes $affChoice.Mask } else { $null }

        $uiModal     = $modal
        $uiListView  = $listView
        $uiDetails   = $lblDeviceDetails
        $uiScanState = $scanState
        $uiRefresh   = $refreshData
        $uiFgSpike   = $fgSpike
        $uiScanState.IsBusy = $true
        if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
            $uiDetails.ForeColor = [System.Drawing.Color]::LightSkyBlue
            $uiDetails.Text = "APPLYING : Writing MSI & IRQ Affinity policy for $($selectedTargets.Count) PCI device(s) in background...`r`nATTACHED : Backing up original keys to HKLM:\SOFTWARE\WinUltix\MSI_Backup."
        }
        Update-Progress 5

        $ctrlArr = [System.Windows.Forms.Control[]]$msiActionControls.ToArray()
        $applyWorker = {
            param(
                [array]$Targets,
                [string]$PrioSelection,
                [string]$AffMode,
                [AllowNull()][byte[]]$OffloadBytes
            )

            $changed = 0
            $failed  = 0
            $total   = [math]::Max(1, $Targets.Count)
            $idx     = 0
            $bRoot   = "HKLM:\SOFTWARE\WinUltix\MSI_Backup"

            foreach ($dev in $Targets) {
                $idx++
                if ($null -ne $UltixSync) {
                    $UltixSync.Progress = [int](($idx / $total) * 100)
                }

                $msiPath = $dev.MsiPath
                $affPath = $dev.AffinityPath
                $devBackupKey = "$bRoot\$($dev.SafeKey)"
                $createdNewBackup = $false
                $isStorageSpread = ($dev.DeviceRole -eq "Storage")

                try {
                    if (-not (Test-Path -LiteralPath $devBackupKey)) {
                        $createdNewBackup = $true
                        Set-UltixRegValue -Path $devBackupKey -Name "DeviceName" -Value ([string]$dev.RawDeviceName) -Type String -Module "Z7C_BusNet"
                        $oldMsi = (Get-ItemProperty -LiteralPath $msiPath -Name "MSISupported" -ErrorAction SilentlyContinue).MSISupported
                        if ($null -eq $oldMsi) { $oldMsi = 255 }
                        Set-UltixRegValue -Path $devBackupKey -Name "MSISupported" -Value $oldMsi -Type DWord -Module "Z7C_BusNet"

                        if (Test-Path -LiteralPath $affPath) {
                            Set-UltixRegValue -Path $devBackupKey -Name "AffinityKeyExisted" -Value 1 -Type DWord -Module "Z7C_BusNet"
                            $affProps = Get-ItemProperty -LiteralPath $affPath -ErrorAction SilentlyContinue
                            $oldPrio  = if ($null -ne $affProps.InterruptPriority) { $affProps.InterruptPriority } else { 255 }
                            $oldPol   = if ($null -ne $affProps.DevicePolicy) { $affProps.DevicePolicy } else { 255 }
                            Set-UltixRegValue -Path $devBackupKey -Name "InterruptPriority" -Value $oldPrio -Type DWord -Module "Z7C_BusNet"
                            Set-UltixRegValue -Path $devBackupKey -Name "DevicePolicy" -Value $oldPol -Type DWord -Module "Z7C_BusNet"
                            if ($null -ne $affProps.AssignmentSetOverride) {
                                Set-UltixRegValue -Path $devBackupKey -Name "AssignmentSetOverride" -Value ([byte[]]$affProps.AssignmentSetOverride) -Type Binary -Module "Z7C_BusNet"
                            }
                        } else {
                            Set-UltixRegValue -Path $devBackupKey -Name "AffinityKeyExisted" -Value 0 -Type DWord -Module "Z7C_BusNet"
                        }
                    }

                    Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value 1 -Type DWord -EscalateAcl -Module "Z7C_BusNet"

                    if ($PrioSelection -ne "Keep Current") {
                        switch ($PrioSelection) {
                            "High (3)"            { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 3 -Type DWord -EscalateAcl -Module "Z7C_BusNet" }
                            "Normal (2)"          { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 2 -Type DWord -EscalateAcl -Module "Z7C_BusNet" }
                            "Low (1)"             { Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value 1 -Type DWord -EscalateAcl -Module "Z7C_BusNet" }
                            "Undefined (Default)" { Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet" }
                        }
                    }

                    # Protect Multi-Queue NVMe/SATA controllers from losing 'Spread' (DevicePolicy = 5)
                    if ($isStorageSpread) {
                        if ($dev.DevicePolicy -ne 5) {
                            Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 5 -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                        }
                        Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                        if ($AffMode -eq "Pin") {
                            Write-GUI "    [*] Enforced/preserved Multi-Queue 'Spread' (DevicePolicy=5) on storage controller: $($dev.RawDeviceName)"
                        }
                    } elseif ($AffMode -eq "Pin" -and $null -ne $OffloadBytes) {
                        Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 4 -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                        Set-UltixRegValue -Path $affPath -Name "AssignmentSetOverride" -Value $OffloadBytes -Type Binary -EscalateAcl -Module "Z7C_BusNet"
                    } elseif ($AffMode -eq "Default") {
                        Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                        Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                    }

                    Write-GUI " -> Configured IRQ/MSI policy: $($dev.RawDeviceName)"
                    $changed++
                } catch {
                    $failed++
                    $applyErr = $_.Exception.Message
                    if ($createdNewBackup -and (Test-Path -LiteralPath $devBackupKey)) {
                        try {
                            Remove-UltixRegItem -Path $devBackupKey -IgnoreMissing -Module "Z7C_BusNet"
                        } catch {
                            Write-GUI "    [!] Failed to roll back orphaned MSI_Backup entry for $($dev.RawDeviceName): $($_.Exception.Message)"
                        }
                    }
                    Write-GUI " -> [!] Failed to modify IRQ/MSI policy for $($dev.RawDeviceName): $applyErr"
                }
            }

            if ($changed -gt 0) {
                Set-UltixRebootRequired -Reason "MSI/IRQ"
            }

            return [PSCustomObject]@{ Changed = $changed; Failed = $failed }
        }

        $onApplyComplete = ({
            param($output)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            $res = @($output | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("Changed").Count -gt 0 }) | Select-Object -Last 1
            $changedCnt = if ($null -ne $res) { [int]$res.Changed } else { 0 }
            $failedCnt  = if ($null -ne $res) { [int]$res.Failed  } else { 0 }

            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }

            & $uiRefresh
            if ($changedCnt -gt 0 -and $failedCnt -eq 0) {
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "Successfully configured MSI & IRQ policy for $changedCnt device(s).`r`nOriginal states backed up.`r`nPlease reboot your PC.", "Reboot Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
            } elseif ($changedCnt -gt 0 -and $failedCnt -gt 0) {
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "Configured MSI & IRQ policy for $changedCnt device(s), with $failedCnt failure(s).`r`nCheck Main Log / Expert Console for details. Please reboot your PC.", "Completed With Warnings", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            } elseif ($failedCnt -gt 0) {
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "Failed to modify MSI & IRQ policy for $failedCnt device(s).`r`nCheck Main Log / Expert Console for details.", "MSI Apply Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            }
        }.GetNewClosure())

        $onApplyError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            Write-GUI " -> [ERROR] MSI/IRQ apply worker failed: $ErrMsg"
            if ($null -eq $uiModal -or $uiModal.IsDisposed) { return }
            if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
                $uiDetails.ForeColor = $uiFgSpike
                $uiDetails.Text = "ERROR    : MSI/IRQ apply worker failed: $ErrMsg`r`nATTACHED : Reloading current PCI registry state..."
            }
            [void][System.Windows.Forms.MessageBox]::Show($uiModal, "MSI & IRQ apply worker failed.`r`n`r`nError: $ErrMsg", "MSI Apply Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            if (-not $uiModal.IsDisposed) { & $uiRefresh }
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $applyWorker -Arguments @([object[]]$selectedTargets.ToArray(), $prioSelection, $affMode, $offloadBytes) -ControlsToDisable $ctrlArr -OnComplete $onApplyComplete -OnError $onApplyError
    }.GetNewClosure())

    $btnRevertMSI = New-UltixButton -Parent $modal -Text "Restore Original State" -X 208 -Y 654 -Width 205 -Height 40 -RGB @(100, 100, 100)
    $btnRevertMSI.Anchor = 'Bottom, Left'
    $btnRevertMSI.Add_Click({
        if ($scanState.IsBusy) { return }

        $selectedTargets = [System.Collections.Generic.List[PSCustomObject]]::new()
        foreach ($lvItem in $listView.CheckedItems) {
            $dev = $lvItem.Tag
            if ($null -eq $dev -or $dev.IsKernelOnly -eq $true) { continue }
            $msiPath = [string]$dev.ActionData.Path
            $selectedTargets.Add([PSCustomObject]@{
                RawDeviceName = [string]$dev.RawDeviceName
                DeviceRole    = [string]$dev.DeviceRole
                MsiPath       = $msiPath
                AffinityPath  = [string]$dev.ActionData.AffinityPath
                SafeKey       = (& $getSafeBackupKeyName $msiPath)
            })
        }

        if ($selectedTargets.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show($modal, "Check the PCI device(s) you want to restore to factory defaults.", "WinUltix - Restore MSI State")
            return
        }

        $uiModal     = $modal
        $uiListView  = $listView
        $uiDetails   = $lblDeviceDetails
        $uiScanState = $scanState
        $uiRefresh   = $refreshData
        $uiFgSpike   = $fgSpike
        $uiScanState.IsBusy = $true
        if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
            $uiDetails.ForeColor = [System.Drawing.Color]::LightSkyBlue
            $uiDetails.Text = "RESTORING : Reverting MSI & IRQ policy for $($selectedTargets.Count) PCI device(s) in background...`r`nATTACHED  : Reading backups from HKLM:\SOFTWARE\WinUltix\MSI_Backup."
        }
        Update-Progress 5

        $ctrlArr = [System.Windows.Forms.Control[]]$msiActionControls.ToArray()
        $revertWorker = {
            param([array]$Targets)

            $reverted    = 0
            $failed      = 0
            $total       = [math]::Max(1, $Targets.Count)
            $idx         = 0
            $bRoot       = "HKLM:\SOFTWARE\WinUltix\MSI_Backup"
            $legacyBRoot = "HKCU:\Software\WinUltix\MSI_Backup"

            foreach ($dev in $Targets) {
                $idx++
                if ($null -ne $UltixSync) {
                    $UltixSync.Progress = [int](($idx / $total) * 100)
                }

                $msiPath = $dev.MsiPath
                $affPath = $dev.AffinityPath
                $safeKey = $dev.SafeKey
                $devBackupKey = if (Test-Path -LiteralPath "$bRoot\$safeKey") { "$bRoot\$safeKey" } elseif (Test-Path -LiteralPath "$legacyBRoot\$safeKey") { "$legacyBRoot\$safeKey" } else { "$bRoot\$safeKey" }

                try {
                    if (Test-Path -LiteralPath $devBackupKey) {
                        $bProps = Get-ItemProperty -LiteralPath $devBackupKey -ErrorAction SilentlyContinue
                        if ($null -ne $bProps.MSISupported) {
                            if ($bProps.MSISupported -eq 255 -or $bProps.MSISupported -eq -1) {
                                Remove-UltixRegItem -Path $msiPath -Name "MSISupported" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            } else {
                                Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value $bProps.MSISupported -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                            }
                        }

                        if ($bProps.AffinityKeyExisted -eq 0) {
                            Remove-UltixRegItem -Path $affPath -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                        } elseif (Test-Path -LiteralPath $affPath) {
                            if ($bProps.InterruptPriority -eq 255 -or $null -eq $bProps.InterruptPriority) {
                                Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            } else {
                                Set-UltixRegValue -Path $affPath -Name "InterruptPriority" -Value $bProps.InterruptPriority -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                            }

                            if ($bProps.DevicePolicy -eq 255 -or $null -eq $bProps.DevicePolicy) {
                                Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            } else {
                                Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value $bProps.DevicePolicy -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                            }

                            if ($null -ne $bProps.AssignmentSetOverride) {
                                Set-UltixRegValue -Path $affPath -Name "AssignmentSetOverride" -Value ([byte[]]$bProps.AssignmentSetOverride) -Type Binary -EscalateAcl -Module "Z7C_BusNet"
                            } else {
                                Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            }
                        }
                        Remove-UltixRegItem -Path $devBackupKey -IgnoreMissing -Module "Z7C_BusNet"
                    } elseif ($dev.DeviceRole -eq "Storage") {
                        # Factory state for modern NVMe/SATA controllers is MSI=1 + DevicePolicy=5 (Spread across all cores)
                        Set-UltixRegValue -Path $msiPath -Name "MSISupported" -Value 1 -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                        Set-UltixRegValue -Path $affPath -Name "DevicePolicy" -Value 5 -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                        Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                        Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                    } else {
                        if (Test-Path -LiteralPath $affPath) {
                            Remove-UltixRegItem -Path $affPath -Name "InterruptPriority" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            Remove-UltixRegItem -Path $affPath -Name "DevicePolicy" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                            Remove-UltixRegItem -Path $affPath -Name "AssignmentSetOverride" -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                        }
                    }
                    Write-GUI " -> Reverted IRQ/MSI state to factory defaults: $($dev.RawDeviceName)"
                    $reverted++
                } catch {
                    $failed++
                    Write-GUI " -> [!] Failed to revert IRQ/MSI state for $($dev.RawDeviceName): $($_.Exception.Message)"
                }
            }

            if ($reverted -gt 0) {
                Set-UltixRebootRequired -Reason "MSI/IRQ"
            }

            return [PSCustomObject]@{ Reverted = $reverted; Failed = $failed }
        }

        $onRevertComplete = ({
            param($output)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            $res = @($output | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("Reverted").Count -gt 0 }) | Select-Object -Last 1
            $failedCnt = if ($null -ne $res) { [int]$res.Failed } else { 0 }

            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }

            & $uiRefresh
            if ($failedCnt -gt 0) {
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "MSI/IRQ restore completed with $failedCnt failure(s).`r`nCheck Main Log / Expert Console for details.", "Restore Completed With Warnings", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            }
        }.GetNewClosure())

        $onRevertError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            $uiScanState.IsBusy = $false
            Write-GUI " -> [ERROR] MSI/IRQ restore worker failed: $ErrMsg"
            if ($null -eq $uiModal -or $uiModal.IsDisposed) { return }
            if ($null -ne $uiDetails -and -not $uiDetails.IsDisposed) {
                $uiDetails.ForeColor = $uiFgSpike
                $uiDetails.Text = "ERROR    : MSI/IRQ restore worker failed: $ErrMsg`r`nATTACHED : Reloading current PCI registry state..."
            }
            [void][System.Windows.Forms.MessageBox]::Show($uiModal, "MSI & IRQ restore worker failed.`r`n`r`nError: $ErrMsg", "MSI Restore Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            if (-not $uiModal.IsDisposed) { & $uiRefresh }
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $revertWorker -Arguments @(, [object[]]$selectedTargets.ToArray()) -ControlsToDisable $ctrlArr -OnComplete $onRevertComplete -OnError $onRevertError
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 421 -Y 654 -Width 95 -Height 40 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $lblIrqLegend = New-Object System.Windows.Forms.Label
    $lblIrqLegend.UseMnemonic = $false
    $lblIrqLegend.Text = "IRQ MASK : Default = Core 0 | 0x.. (C#) = Hex Mask (e.g. 0xC -> Core 1) | Spread = All Cores`r`nKERNEL   : -> Mask = Inherited from PCI device | -> Mask* = Mixed masks | All / C0 = OS Timer"
    $lblIrqLegend.Location = New-Object System.Drawing.Point(524, 654)
    $lblIrqLegend.Size = New-Object System.Drawing.Size(726, 40)
    $lblIrqLegend.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 20, 20)
    $lblIrqLegend.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 220, 232)
    $lblIrqLegend.Font = Get-UltixFont -Role "ModalMono"
    $lblIrqLegend.BorderStyle = "FixedSingle"
    $lblIrqLegend.Padding = New-Object System.Windows.Forms.Padding(8, 4, 4, 2)
    $lblIrqLegend.Anchor = 'Bottom, Left, Right'

    $msiActionControls.AddRange([System.Windows.Forms.Control[]]@($btnForceMSI, $btnRevertMSI, $btnSelRec, $btnResetStats, $comboPrio, $comboTargetCore, $comboSort, $chkShowKernel))

    $modal.Controls.AddRange(@($lblDesc, $lblWarning, $lblDpcMonitor, $lblDpcLegend, $lblPrio, $comboPrio, $lblTargetCore, $comboTargetCore, $chkShowKernel, $lblSort, $comboSort, $listView, $lblDeviceDetails, $lblIrqLegend))

    &$refreshData
    $dpcTimer.Start()
    try {
        [void](Show-UltixModalDialog -Form $modal)
    } finally {
        $dpcTimer.Stop()
        $dpcTimer.Tag = $null
        $dpcTimer.Dispose()
        if ($etwStarted) {
            try {
                [WinUltix.DpcDriverProfiler]::Stop()
            } catch {
                Write-GUI " -> [!] Failed to stop Kernel ETW DPC profiler cleanly: $($_.Exception.Message)"
            }
        }
        $modal.Dispose()
    }
}

# ------------------------------------------
# Z7C: NETWORK NDIS & TCP LATENCY TUNER
# ------------------------------------------
function Get-HardwareState_Network {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    
    # 0. Global TCP/IP Stack Settings
    $globalOffload = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
    if ($globalOffload) {
        $isGlobalRssOpt = ($globalOffload.ReceiveSideScaling -eq 'Enabled')
        $results.Add([PSCustomObject]@{
            UIDisplayName = "[Global] TCP Receive-Side Scaling (RSS)"
            IsOptimized   = $isGlobalRssOpt
            Note          = "[LIVE / NO REBOOT] Enables global TCP Receive-Side Scaling so network DPC processing spreads across multiple CPU cores instead of saturating Core 0."
            ActionData    = @{ Type="GlobalRSS" }
        })
        
        $isGlobalRscOpt = ($globalOffload.ReceiveSegmentCoalescing -eq 'Disabled')
        $results.Add([PSCustomObject]@{
            UIDisplayName = "[Global] TCP Recv Segment Coalescing (RSC)"
            IsOptimized   = $isGlobalRscOpt
            Note          = "[LIVE / NO REBOOT] Disables global TCP Receive Segment Coalescing. Stops Windows from buffering and batching incoming packets, reducing online ping jitter."
            ActionData    = @{ Type="GlobalRSC" }
        })
    }

    $adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
    $totalAdapters = [math]::Max(1, $adapters.Count)
    $adapterIdx = 0

    foreach ($adapter in $adapters) {
        $adapterIdx++
        $baseProg = 15 + [int]((($adapterIdx - 1) / $totalAdapters) * 80)
        if ($null -ne $UltixSync) { $UltixSync.Progress = $baseProg }

        $name = $adapter.Name
        $statusSuffix = if ($adapter.Status -ne 'Up') { " (Offline)" } else { "" }
        $adapterDispName = "$name$statusSuffix"
        
        # 1. TCP NoDelay & AckFrequency
        $tcpPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$($adapter.InterfaceGuid)"
        $tcpNoDelay = (Get-ItemProperty -LiteralPath $tcpPath -Name "TCPNoDelay" -ErrorAction SilentlyContinue).TCPNoDelay
        $tcpAck = (Get-ItemProperty -LiteralPath $tcpPath -Name "TcpAckFrequency" -ErrorAction SilentlyContinue).TcpAckFrequency
        $isTcpOpt = ($tcpNoDelay -eq 1 -and $tcpAck -eq 1)
        $results.Add([PSCustomObject]@{
            UIDisplayName = "[$adapterDispName] TCPNoDelay & AckFrequency"
            IsOptimized   = $isTcpOpt
            Note          = "[ADAPTER RESTART] Sets TCPNoDelay=1 & TcpAckFrequency=1 (disables Nagle's algorithm). Dispatches small TCP packets immediately instead of waiting for ACKs."
            ActionData    = @{ Type="TCP"; AdapterName=$name; InterfaceGuid=$adapter.InterfaceGuid }
        })

        # 2. Power Management (Auto-detect NetAdapterCx/WDF IdleInWorkingState vs legacy NDIS Class PnPCapabilities)
        $enumPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($adapter.PnPDeviceID)"
        $wdfPath  = "$enumPath\Device Parameters\WDF"
        $drvRel   = (Get-ItemProperty -LiteralPath $enumPath -Name "Driver" -ErrorAction SilentlyContinue).Driver
        $clsPath  = if (-not [string]::IsNullOrWhiteSpace($drvRel)) { "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$drvRel" } else { $null }

        if (Test-Path -LiteralPath $wdfPath) {
            $wdfIdle = (Get-ItemProperty -LiteralPath $wdfPath -Name "IdleInWorkingState" -ErrorAction SilentlyContinue).IdleInWorkingState
            $isPowerOpt = ($null -ne $wdfIdle -and [int]$wdfIdle -eq 0)
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Power Management (Sleep)"
                IsOptimized   = $isPowerOpt
                Note          = "[REBOOT / ADAPTER RESTART] Writes WDF IdleInWorkingState=0 (NetAdapterCx) so Windows never powers down the NIC during idle windows (prevents sudden micro-disconnects)."
                ActionData    = @{ Type="Power"; PowerMode="WDF"; AdapterName=$name; RegPath=$wdfPath; InterfaceGuid=$adapter.InterfaceGuid }
            })
        } elseif (-not [string]::IsNullOrWhiteSpace($clsPath) -and (Test-Path -LiteralPath $clsPath)) {
            $caps = (Get-ItemProperty -LiteralPath $clsPath -Name "PnPCapabilities" -ErrorAction SilentlyContinue).PnPCapabilities
            $isPowerOpt = ($null -ne $caps -and (([int]$caps -band 24) -eq 24))
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Power Management (Sleep)"
                IsOptimized   = $isPowerOpt
                Note          = "[REBOOT / ADAPTER RESTART] Writes PnPCapabilities=24 to the NDIS Class key so Windows never powers down the NIC during idle windows (prevents sudden micro-disconnects)."
                ActionData    = @{ Type="Power"; PowerMode="NDIS"; AdapterName=$name; RegPath=$clsPath; InterfaceGuid=$adapter.InterfaceGuid }
            })
        }

        # 3. NDIS Advanced Properties (Single CIM query per adapter + exact -eq match to prevent *EEE wildcard collisions)
        $ndisTweaks = [ordered]@{
            "*InterruptModeration" = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables NIC interrupt coalescing so arriving packets raise IRQs immediately instead of waiting in a driver batching window." }
            "*FlowControl"         = @{ Opt = "0";    Def = "3";    Note = "[ADAPTER RESTART] Disables IEEE 802.3x Pause Frames. Prevents switch/router backpressure stalls during bursty traffic on gaming LANs." }
            "*JumboPacket"         = @{ Opt = "1514"; Def = "1514"; Note = "[ADAPTER RESTART] Locks standard 1514-byte Ethernet MTU. Avoids packet fragmentation overhead with internet routers and game servers." }
            "*EEE"                 = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables Energy-Efficient Ethernet (802.3az). Eliminates multi-millisecond PHY wake-up latency spikes after short idle gaps." }
            "EEELinkAdvertisement" = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Stops the NIC from negotiating Energy-Efficient Ethernet low-power idle states with your router or switch." }
            "AdvancedEEE"          = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables vendor Advanced EEE link power-down transitions that introduce periodic ping spikes." }
            "EnableGreenEthernet"  = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables Realtek Green Ethernet PHY power throttling to maintain constant link responsiveness." }
            "PowerSavingMode"      = @{ Opt = "0";    Def = "1";    Note = "[ADAPTER RESTART] Disables adapter Power Saving Mode so transceiver clocks stay locked at full speed." }
        }
        $allAdvProps = @(Get-NetAdapterAdvancedProperty -Name $name -ErrorAction SilentlyContinue)
        foreach ($key in $ndisTweaks.Keys) {
            $prop = $allAdvProps | Where-Object { $_.RegistryKeyword -eq $key } | Select-Object -First 1
            if ($null -ne $prop) {
                $optVal = $ndisTweaks[$key].Opt
                $defVal = $ndisTweaks[$key].Def
                $validVals = @($prop.ValidRegistryValues | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                if ($validVals.Count -gt 0 -and ($validVals -notcontains $optVal)) { continue }
                if ($validVals.Count -gt 0 -and ($validVals -notcontains $defVal)) {
                    $fallbackDef = $validVals | Where-Object { $_ -ne $optVal } | Select-Object -Last 1
                    if (-not [string]::IsNullOrWhiteSpace($fallbackDef)) { $defVal = $fallbackDef }
                }

                $curVal = [string]($prop.RegistryValue | Select-Object -First 1)
                $isNdisOpt = ($curVal -eq $optVal)
                $propDispName = [string]$prop.DisplayName
                $results.Add([PSCustomObject]@{
                    UIDisplayName = "[$adapterDispName] NDIS: $propDispName"
                    IsOptimized   = $isNdisOpt
                    Note          = $ndisTweaks[$key].Note
                    ActionData    = @{
                        Type          = "NDIS"
                        AdapterName   = $name
                        InterfaceGuid = $adapter.InterfaceGuid
                        Key           = $key
                        Value         = $optVal
                        DefaultValue  = $defVal
                    }
                })
            }
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = [math]::Min(95, $baseProg + 40) }

        # 4. Offloads & RSS
        $rss = Get-NetAdapterRss -Name $name -ErrorAction SilentlyContinue
        if ($rss) { 
            $isRssOpt = ([bool]$rss.Enabled -eq $true)
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Receive Side Scaling (RSS)"
                IsOptimized   = $isRssOpt
                Note          = "[ADAPTER RESTART] Keeps per-adapter Receive Side Scaling enabled so incoming packet queues distribute across multiple CPU cores."
                ActionData    = @{ Type="RSS"; AdapterName=$name }
            }) 
        }

        $rsc = Get-NetAdapterRsc -Name $name -ErrorAction SilentlyContinue
        if ($rsc) { 
            $isRscOpt = ([bool]$rsc.IPv4Enabled -eq $false)
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Recv Segment Coalescing (RSC)"
                IsOptimized   = $isRscOpt
                Note          = "[ADAPTER RESTART] Disables per-adapter IPv4 Receive Segment Coalescing to prevent packet batching delays in real-time games."
                ActionData    = @{ Type="RSC"; AdapterName=$name }
            }) 
        }

        $lso = Get-NetAdapterLso -Name $name -ErrorAction SilentlyContinue
        if ($lso) { 
            $isLsoOpt = ([bool]$lso.IPv4Enabled -eq $false)
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Large Send Offload (LSO)"
                IsOptimized   = $isLsoOpt
                Note          = "[ADAPTER RESTART] Disables IPv4 Large Send Offload so the NIC stops buffering outgoing segments into oversized frames before transmission."
                ActionData    = @{ Type="LSO"; AdapterName=$name }
            }) 
        }

        $cso = Get-NetAdapterChecksumOffload -Name $name -ErrorAction SilentlyContinue
        if ($cso) { 
            $isCsoOpt = (
                [string]$cso.IpIPv4Enabled  -eq 'RxTxEnabled' -and
                [string]$cso.TcpIPv4Enabled -eq 'RxTxEnabled' -and
                [string]$cso.UdpIPv4Enabled -eq 'RxTxEnabled'
            )
            $results.Add([PSCustomObject]@{
                UIDisplayName = "[$adapterDispName] Checksum Offload (CSO)"
                IsOptimized   = $isCsoOpt
                Note          = "[ADAPTER RESTART] Keeps hardware IPv4/TCP/UDP checksum offloading active (RxTxEnabled) on NIC silicon to save CPU cycles without adding latency."
                ActionData    = @{ Type="CSO"; AdapterName=$name }
            }) 
        }
    }
    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

function Update-NetworkModalList {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Modal,
        [Parameter(Mandatory=$true)][System.Windows.Forms.CheckedListBox]$ChkList,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Collections.ArrayList]$LocalData,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable,
        [System.Windows.Forms.Label]$NoteLabel = $null
    )

    if ($Modal.IsDisposed -or $ChkList.IsDisposed) { return }

    $uiModal     = $Modal
    $uiChkList   = $ChkList
    $uiLocalData = $LocalData
    $uiNoteLabel = $NoteLabel

    $uiChkList.Items.Clear()
    $uiLocalData.Clear()
    [void]$uiChkList.Items.Add("Scanning physical adapters & NDIS properties in background...", $false)

    $sb = (Get-Command -Name Get-HardwareState_Network).ScriptBlock
    Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable $ControlsToDisable -OnComplete ({
        param($output)
        Update-Progress 0
        if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiChkList -or $uiChkList.IsDisposed) { return }

        $uiChkList.BeginUpdate()
        $uiChkList.Items.Clear()
        $uiLocalData.Clear()
        [array]$auditData = @($output | Where-Object { $null -ne $_ })

        foreach ($item in $auditData) {
            [void]$uiLocalData.Add($item)
            if ($item.IsOptimized) {
                [void]$uiChkList.Items.Add("[ OPTIMIZED ]   " + $item.UIDisplayName, $false)
            } else {
                [void]$uiChkList.Items.Add("[ UNOPTIMIZED ] " + $item.UIDisplayName, $true)
            }
        }
        $uiChkList.EndUpdate()
        if ($null -ne $uiNoteLabel -and -not $uiNoteLabel.IsDisposed) {
            if ($uiLocalData.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($uiLocalData[0].Note)) {
                $uiChkList.SelectedIndex = 0
                $uiNoteLabel.Text = [string]$uiLocalData[0].Note
            } else {
                $uiNoteLabel.Text = "Select any network parameter above to inspect its kernel/NDIS effect."
            }
        }
    }.GetNewClosure()) -OnError ({
        param($errMsg)
        Update-Progress 0
        $errText = if ($null -ne $errMsg) { [string]$errMsg } else { "Unknown background scan error." }
        Write-GUI " -> [ERROR] Network adapter audit failed: $errText"
        if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiChkList -or $uiChkList.IsDisposed) { return }

        $uiChkList.BeginUpdate()
        $uiChkList.Items.Clear()
        $uiLocalData.Clear()
        [void]$uiChkList.Items.Add("[ERROR] Audit failed: $errText", $false)
        $uiChkList.EndUpdate()

        if ($null -ne $uiNoteLabel -and -not $uiNoteLabel.IsDisposed) {
            $uiNoteLabel.Text = "[ERROR] Network audit failed: $errText`r`nClick 'Refresh Audit' to retry."
        }
    }.GetNewClosure())
}

function Start-NetworkOptimizationAsync {
    param(
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][array]$SelectedItems,
        [ValidateSet('Apply', 'Revert')][string]$Mode = 'Apply',
        [Parameter(Mandatory=$true)][System.Windows.Forms.Form]$Modal,
        [Parameter(Mandatory=$true)][System.Windows.Forms.CheckedListBox]$ChkList,
        [Parameter(Mandatory=$true)][AllowEmptyCollection()][System.Collections.ArrayList]$LocalData,
        [AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [System.Windows.Forms.Label]$NoteLabel = $null
    )

    if ($SelectedItems.Count -eq 0) {
        Write-GUI " -> No network items selected."
        return
    }

    $uiModal     = $Modal
    $uiChkList   = $ChkList
    $uiLocalData = $LocalData
    $uiButtons   = $ControlsToDisable
    $uiNoteLabel = $NoteLabel
    $verb        = if ($Mode -eq 'Apply') { "Optimization" } else { "Revert" }

    Write-GUI " -> Dispatching network adapter $verb worker to background Runspace..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $uiButtons -Arguments @($SelectedItems, $Mode) -ScriptBlock {
        param([array]$Items, [string]$Operation)

        $total = $Items.Count
        $current = 0
        $failedCount = 0
        $backupRoot = "HKLM:\SOFTWARE\WinUltix\Network_Backup"
        $touchedAdapters = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 80)
            }

            $data = $item.ActionData
            $name = if ($data.ContainsKey("AdapterName")) { [string]$data.AdapterName } else { "" }
            $guid = if ($data.ContainsKey("InterfaceGuid")) { [string]$data.InterfaceGuid } else { "Global" }
            $bKey = "$backupRoot\$guid"

            if ($Operation -eq 'Apply') {
                Write-GUI " -> Optimizing: $($item.UIDisplayName)"
                try {
                    switch ($data.Type) {
                        "GlobalRSS" {
                            [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
                                Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
                            } -SuccessOutput "Enabled Global TCP RSS" -Module "Z7C_BusNet")
                        }
                        "GlobalRSC" {
                            [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled" -Action {
                                Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Disabled -ErrorAction Stop
                            } -SuccessOutput "Disabled Global TCP RSC" -Module "Z7C_BusNet")
                        }
                        "TCP" {
                            $path = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
                            $tcpProps = Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
                            if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name "TcpAckFrequency" -ErrorAction SilentlyContinue).TcpAckFrequency) {
                                $oldAck = if ($null -ne $tcpProps -and $null -ne $tcpProps.TcpAckFrequency) { [int]$tcpProps.TcpAckFrequency } else { -1 }
                                Set-UltixRegValue -Path $bKey -Name "TcpAckFrequency" -Value $oldAck -Type DWord -Module "Z7C_BusNet"
                            }
                            if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name "TCPNoDelay" -ErrorAction SilentlyContinue).TCPNoDelay) {
                                $oldNod = if ($null -ne $tcpProps -and $null -ne $tcpProps.TCPNoDelay) { [int]$tcpProps.TCPNoDelay } else { -1 }
                                Set-UltixRegValue -Path $bKey -Name "TCPNoDelay" -Value $oldNod -Type DWord -Module "Z7C_BusNet"
                            }
                            Set-UltixRegValue -Path $path -Name "TcpAckFrequency" -Value 1 -Type DWord -Module "Z7C_BusNet"
                            Set-UltixRegValue -Path $path -Name "TCPNoDelay" -Value 1 -Type DWord -Module "Z7C_BusNet"
                        }
                        "Power" {
                            $pMode      = if ($data.ContainsKey("PowerMode")) { [string]$data.PowerMode } else { "NDIS" }
                            $regValName = if ($pMode -eq "WDF") { "IdleInWorkingState" } else { "PnPCapabilities" }
                            $optVal     = if ($pMode -eq "WDF") { 0 } else { 24 }
                            if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name $regValName -ErrorAction SilentlyContinue).$regValName) {
                                $oldVal = (Get-ItemProperty -LiteralPath $data.RegPath -Name $regValName -ErrorAction SilentlyContinue).$regValName
                                if ($null -eq $oldVal) { $oldVal = -1 }
                                Set-UltixRegValue -Path $bKey -Name $regValName -Value $oldVal -Type DWord -Module "Z7C_BusNet"
                            }
                            Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $optVal -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                            Set-UltixRebootRequired -Reason "NIC Power"
                        }
                        "NDIS" {
                            $targetProp = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction Stop |
                                Where-Object { $_.RegistryKeyword -eq $data.Key } |
                                Select-Object -First 1

                            if ($null -eq $targetProp) {
                                throw "NDIS property '$($data.Key)' not found on adapter [$name]."
                            }

                            $curVal = [string]($targetProp.RegistryValue | Select-Object -First 1)
                            if ($null -eq (Get-ItemProperty -LiteralPath $bKey -Name $data.Key -ErrorAction SilentlyContinue).$($data.Key)) {
                                if (-not [string]::IsNullOrWhiteSpace($curVal)) {
                                    Set-UltixRegValue -Path $bKey -Name $data.Key -Value $curVal -Type String -Module "Z7C_BusNet"
                                }
                            }
                            [void](Invoke-UltixStep -Command "Set-NetAdapterAdvancedProperty -Name '$name' -RegistryKeyword '$($data.Key)' -RegistryValue '$($data.Value)' -NoRestart" -Action {
                                $targetProp | Set-NetAdapterAdvancedProperty -RegistryValue $data.Value -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Enforced $($data.Key)=$($data.Value) on [$name]" -Module "Z7C_BusNet")
                        }
                        "RSS" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterRss -Name '$name' -NoRestart" -Action {
                                Enable-NetAdapterRss -Name $name -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Enabled RSS on [$name]" -Module "Z7C_BusNet")
                        }
                        "RSC" {
                            [void](Invoke-UltixStep -Command "Disable-NetAdapterRsc -Name '$name' -IPv4 -NoRestart" -Action {
                                Disable-NetAdapterRsc -Name $name -IPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Disabled IPv4 RSC on [$name]" -Module "Z7C_BusNet")
                        }
                        "LSO" {
                            [void](Invoke-UltixStep -Command "Disable-NetAdapterLso -Name '$name' -IPv4 -NoRestart" -Action {
                                Disable-NetAdapterLso -Name $name -IPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Disabled IPv4 LSO on [$name]" -Module "Z7C_BusNet")
                        }
                        "CSO" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterChecksumOffload -Name '$name' -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart" -Action {
                                Enable-NetAdapterChecksumOffload -Name $name -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Enabled IPv4 Checksum Offload on [$name]" -Module "Z7C_BusNet")
                        }
                    }
                    if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$touchedAdapters.Add($name) }
                } catch {
                    $failedCount++
                    Write-GUI "    [ERROR] Failed to apply: $($item.UIDisplayName) ($($_.Exception.Message))"
                }
            } else {
                Write-GUI " -> Reverting to Default: $($item.UIDisplayName)"
                try {
                    switch ($data.Type) {
                        "GlobalRSS" {
                            [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled" -Action {
                                Set-NetOffloadGlobalSetting -ReceiveSideScaling Enabled -ErrorAction Stop
                            } -SuccessOutput "Restored Global TCP RSS" -Module "Z7C_BusNet")
                        }
                        "GlobalRSC" {
                            [void](Invoke-UltixStep -Command "Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled" -Action {
                                Set-NetOffloadGlobalSetting -ReceiveSegmentCoalescing Enabled -ErrorAction Stop
                            } -SuccessOutput "Restored Global TCP RSC" -Module "Z7C_BusNet")
                        }
                        "TCP" {
                            $path = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
                            $bTcp = Get-ItemProperty -LiteralPath $bKey -ErrorAction SilentlyContinue
                            if ($null -ne $bTcp -and $null -ne $bTcp.TcpAckFrequency) {
                                if ($bTcp.TcpAckFrequency -eq -1 -or $bTcp.TcpAckFrequency -eq 4294967295) {
                                    Remove-UltixRegItem -Path $path -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7C_BusNet"
                                } else {
                                    Set-UltixRegValue -Path $path -Name "TcpAckFrequency" -Value $bTcp.TcpAckFrequency -Type DWord -Module "Z7C_BusNet"
                                }
                                Remove-UltixRegItem -Path $bKey -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7C_BusNet"
                            } else {
                                Remove-UltixRegItem -Path $path -Name "TcpAckFrequency" -IgnoreMissing -Module "Z7C_BusNet"
                            }

                            if ($null -ne $bTcp -and $null -ne $bTcp.TCPNoDelay) {
                                if ($bTcp.TCPNoDelay -eq -1 -or $bTcp.TCPNoDelay -eq 4294967295) {
                                    Remove-UltixRegItem -Path $path -Name "TCPNoDelay" -IgnoreMissing -Module "Z7C_BusNet"
                                } else {
                                    Set-UltixRegValue -Path $path -Name "TCPNoDelay" -Value $bTcp.TCPNoDelay -Type DWord -Module "Z7C_BusNet"
                                }
                                Remove-UltixRegItem -Path $bKey -Name "TCPNoDelay" -IgnoreMissing -Module "Z7C_BusNet"
                            } else {
                                Remove-UltixRegItem -Path $path -Name "TCPNoDelay" -IgnoreMissing -Module "Z7C_BusNet"
                            }
                        }
                        "Power" {
                            $pMode      = if ($data.ContainsKey("PowerMode")) { [string]$data.PowerMode } else { "NDIS" }
                            $regValName = if ($pMode -eq "WDF") { "IdleInWorkingState" } else { "PnPCapabilities" }
                            $defVal     = if ($pMode -eq "WDF") { 1 } else { 0 }
                            $oldVal     = (Get-ItemProperty -LiteralPath $bKey -Name $regValName -ErrorAction SilentlyContinue).$regValName

                            if ($null -ne $oldVal) {
                                if ($oldVal -eq -1 -or $oldVal -eq 4294967295) {
                                    Remove-UltixRegItem -Path $data.RegPath -Name $regValName -IgnoreMissing -EscalateAcl -Module "Z7C_BusNet"
                                } else {
                                    Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $oldVal -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                                }
                                Remove-UltixRegItem -Path $bKey -Name $regValName -IgnoreMissing -Module "Z7C_BusNet"
                            } else {
                                Set-UltixRegValue -Path $data.RegPath -Name $regValName -Value $defVal -Type DWord -EscalateAcl -Module "Z7C_BusNet"
                            }
                            Set-UltixRebootRequired -Reason "NIC Power"
                        }
                        "NDIS" {
                            $savedVal = (Get-ItemProperty -LiteralPath $bKey -Name $data.Key -ErrorAction SilentlyContinue).$($data.Key)
                            $targetVal = if (-not [string]::IsNullOrWhiteSpace($savedVal)) { $savedVal } else { $data.DefaultValue }
                            $targetProp = Get-NetAdapterAdvancedProperty -Name $name -ErrorAction Stop |
                                Where-Object { $_.RegistryKeyword -eq $data.Key } |
                                Select-Object -First 1

                            if ($null -eq $targetProp) {
                                throw "NDIS property '$($data.Key)' not found on adapter [$name]; backup entry preserved."
                            }

                            [void](Invoke-UltixStep -Command "Set-NetAdapterAdvancedProperty -Name '$name' -RegistryKeyword '$($data.Key)' -RegistryValue '$targetVal' -NoRestart" -Action {
                                $targetProp | Set-NetAdapterAdvancedProperty -RegistryValue $targetVal -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Restored $($data.Key)=$targetVal on [$name]" -Module "Z7C_BusNet")

                            if (Test-Path -LiteralPath $bKey) {
                                Remove-UltixRegItem -Path $bKey -Name $data.Key -IgnoreMissing -Module "Z7C_BusNet"
                            }
                        }
                        "RSS" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterRss -Name '$name' -NoRestart" -Action {
                                Enable-NetAdapterRss -Name $name -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Restored RSS on [$name]" -Module "Z7C_BusNet")
                        }
                        "RSC" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterRsc -Name '$name' -IPv4 -NoRestart" -Action {
                                Enable-NetAdapterRsc -Name $name -IPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Restored IPv4 RSC on [$name]" -Module "Z7C_BusNet")
                        }
                        "LSO" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterLso -Name '$name' -IPv4 -NoRestart" -Action {
                                Enable-NetAdapterLso -Name $name -IPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Restored IPv4 LSO on [$name]" -Module "Z7C_BusNet")
                        }
                        "CSO" {
                            [void](Invoke-UltixStep -Command "Enable-NetAdapterChecksumOffload -Name '$name' -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart" -Action {
                                Enable-NetAdapterChecksumOffload -Name $name -IpIPv4 -TcpIPv4 -UdpIPv4 -NoRestart -ErrorAction Stop
                            } -SuccessOutput "Restored IPv4 Checksum Offload on [$name]" -Module "Z7C_BusNet")
                        }
                    }
                    if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$touchedAdapters.Add($name) }
                } catch {
                    $failedCount++
                    Write-GUI "    [ERROR] Failed to revert: $($item.UIDisplayName) ($($_.Exception.Message))"
                }
            }
        }

        foreach ($aName in @($touchedAdapters)) {
            try {
                [void](Invoke-UltixStep -Command "Restart-NetAdapter -Name '$aName'" -Action {
                    Restart-NetAdapter -Name $aName -ErrorAction Stop
                } -SuccessOutput "Re-initialized adapter [$aName]" -Module "Z7C_BusNet")
            } catch {
                $failedCount++
                Write-GUI "    [ERROR] Failed to restart adapter [$aName]: $($_.Exception.Message)"
            }
        }

        if ($touchedAdapters.Count -gt 0) {
            Write-GUI " -> Waiting for NDIS adapter re-initialization (2s)..."
            if ($null -ne $UltixSync) { $UltixSync.Progress = 95 }
            Start-Sleep -Seconds 2
        }
        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }

        return [PSCustomObject]@{ FailedCount = $failedCount }
    } -OnComplete ({
        param($output)
        Update-Progress 0
        $res = @($output | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("FailedCount").Count -gt 0 }) | Select-Object -Last 1
        $errCnt = if ($null -ne $res) { [int]$res.FailedCount } else { 0 }
        if ($errCnt -gt 0) {
            Write-GUI " -> [!] Network adapter $verb completed with $errCnt error(s).`n"
        } else {
            Write-GUI " -> Network adapter $verb completed.`n"
        }
        Update-NetworkModalList -Modal $uiModal -ChkList $uiChkList -LocalData $uiLocalData -ControlsToDisable $uiButtons -NoteLabel $uiNoteLabel
    }.GetNewClosure()) -OnError ({
        param($errMsg)
        Update-Progress 0
        $errText = if ($null -ne $errMsg) { [string]$errMsg } else { "Unknown background worker error." }
        Write-GUI " -> [ERROR] Network adapter $verb worker failed: $errText`n"
        if ($null -ne $uiNoteLabel -and -not $uiNoteLabel.IsDisposed) {
            $uiNoteLabel.Text = "[ERROR] Network $verb failed: $errText`r`nClick 'Refresh Audit' to reload adapter states."
        }
    }.GetNewClosure())
}

function Show-NetworkModal {
    param ([string]$Title, [string]$Description)

    $netEngNote = "Original TCP, WDF/NDIS Power, and Advanced Property values are backed up to HKLM:\SOFTWARE\WinUltix\Network_Backup before modification. NetAdapterCx/WDF vs legacy NDIS power keys are auto-detected per physical NIC."
    $modal = New-UltixModalDialog -Title $Title -Width 780 -Height 690 -MinWidth 780 -MinHeight 690 -EngineeringNote $netEngNote -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 62

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(730, 38)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $lblWarning = New-Object System.Windows.Forms.Label
    $lblWarning.Text = "[!] Applying or reverting NDIS settings will momentarily re-initialize the network adapter."
    $lblWarning.UseMnemonic = $false
    $lblWarning.Location = New-Object System.Drawing.Point(15, 54)
    $lblWarning.Size = New-Object System.Drawing.Size(495, 20)
    $lblWarning.Font = Get-UltixFont -Role "ModalLabel"
    $lblWarning.ForeColor = [System.Drawing.Color]::Orange
    $lblWarning.Anchor = 'Top, Left, Right'

    $btnSelAllNet  = New-UltixButton -Parent $modal -Text "Select All" -X 515 -Y 49 -Width 110 -Height 28 -RGB @(50, 53, 58)
    $btnSelAllNet.Anchor = 'Top, Right'

    $btnSelNoneNet = New-UltixButton -Parent $modal -Text "Deselect All" -X 635 -Y 49 -Width 110 -Height 28 -RGB @(50, 53, 58)
    $btnSelNoneNet.Anchor = 'Top, Right'

    $chkList = New-Object System.Windows.Forms.CheckedListBox
    $chkList.Location = New-Object System.Drawing.Point(15, 82)
    $chkList.Size = New-Object System.Drawing.Size(730, 358)
    $chkList.BackColor = [System.Drawing.Color]::FromArgb(255, 32, 34, 38)
    $chkList.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $chkList.BorderStyle = "FixedSingle"
    $chkList.Font = Get-UltixFont -Role "GridMono"
    $chkList.CheckOnClick = $false
    $chkList.HorizontalScrollbar = $true
    $chkList.Anchor = 'Top, Bottom, Left, Right'

    $lblItemNote = New-Object System.Windows.Forms.Label
    $lblItemNote.UseMnemonic = $false
    $lblItemNote.Location = New-Object System.Drawing.Point(15, 448)
    $lblItemNote.Size = New-Object System.Drawing.Size(730, 66)
    $lblItemNote.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
    $lblItemNote.ForeColor = [System.Drawing.Color]::FromArgb(255, 195, 215, 235)
    $lblItemNote.Font = Get-UltixFont -Role "ModalNote"
    $lblItemNote.BorderStyle = "FixedSingle"
    $lblItemNote.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 4)
    $lblItemNote.Text = "Scanning physical adapters & NDIS properties..."
    $lblItemNote.Anchor = 'Bottom, Left, Right'

    $btnSelAllNet.Add_Click({
        $chkList.BeginUpdate()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $true) }
        $chkList.EndUpdate()
    }.GetNewClosure())

    $btnSelNoneNet.Add_Click({
        $chkList.BeginUpdate()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) { $chkList.SetItemChecked($i, $false) }
        $chkList.EndUpdate()
    }.GetNewClosure())
    
    $localData = New-Object System.Collections.ArrayList

    $chkList.Add_SelectedIndexChanged({
        if ($chkList.SelectedIndex -ge 0 -and $chkList.SelectedIndex -lt $localData.Count) {
            $lblItemNote.Text = [string]$localData[$chkList.SelectedIndex].Note
        }
    }.GetNewClosure())

    $btnEngage  = New-UltixButton -Parent $modal -Text "Optimize Checked" -X 15 -Y 524 -Width 180 -Height 38 -RGB @(150, 60, 60)
    $btnEngage.Anchor = 'Bottom, Left'

    $btnRevert  = New-UltixButton -Parent $modal -Text "Restore Checked Defaults" -X 203 -Y 524 -Width 225 -Height 38 -RGB @(100, 100, 100)
    $btnRevert.Anchor = 'Bottom, Left'

    $btnRefresh = New-UltixButton -Parent $modal -Text "Refresh Audit" -X 436 -Y 524 -Width 145 -Height 38 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Bottom, Left'

    $btnClose   = New-UltixButton -Parent $modal -Text "Close" -X 589 -Y 524 -Width 156 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Left'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $actionButtons = @($btnEngage, $btnRevert, $btnRefresh, $btnSelAllNet, $btnSelNoneNet)

    $btnRefresh.Add_Click({
        Update-NetworkModalList -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
    }.GetNewClosure())

    $btnEngage.Add_Click({
        $queue = @()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
            if ($chkList.GetItemChecked($i) -and $i -lt $localData.Count) {
                $queue += $localData[$i]
            }
        }
        Start-NetworkOptimizationAsync -SelectedItems $queue -Mode "Apply" -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
    }.GetNewClosure())

    $btnRevert.Add_Click({
        $queue = @()
        for ($i = 0; $i -lt $chkList.Items.Count; $i++) {
            if ($chkList.GetItemChecked($i) -and $i -lt $localData.Count) {
                $queue += $localData[$i]
            }
        }
        Start-NetworkOptimizationAsync -SelectedItems $queue -Mode "Revert" -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote
    }.GetNewClosure())

    $modal.Controls.AddRange(@($lblDesc, $lblWarning, $chkList, $lblItemNote))

    Update-NetworkModalList -Modal $modal -ChkList $chkList -LocalData $localData -ControlsToDisable $actionButtons -NoteLabel $lblItemNote

    try {
        [void](Show-UltixModalDialog -Form $modal)
    } finally {
        $modal.Dispose()
    }
}
