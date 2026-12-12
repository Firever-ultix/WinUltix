# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z7D_USBCLASSIFIER.PS1 - SHARED USB PNP WALKER & ENDPOINT CLASSIFIER
# Z7D_UsbClassifier: Shared USB PnP physical device tree walker and USB/HID role & friendly-name resolver used by Z7B_Diagnostics (USB XHCI Topology Map) and Z7C_BusNetwork (MSI Modal Endpoint Inspector).
# ==========================================

function Get-UltixUsbPhysicalDevices {
    param(
        [Parameter(Mandatory=$true)][string]$InstanceId,
        [Microsoft.Win32.RegistryKey]$EnumRoot = $null,
        [switch]$ProbeHubSpeeds
    )

    $ownsEnumRoot = $false
    if ($null -eq $EnumRoot) {
        $EnumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
        $ownsEnumRoot = ($null -ne $EnumRoot)
    }

    $rootHubInfo = $null
    $hubSpeedMap = @{}
    $physDevices = [System.Collections.Generic.List[PSCustomObject]]::new()
    $currentPhys = $null

    try {
        foreach ($entry in @([WinUltix.PnpTree]::GetDescendants($InstanceId))) {
            $parts = $entry -split '\|', 2
            if ($parts.Count -lt 2) { continue }
            $depth = [int]$parts[0]
            $devId = $parts[1]

            foreach ($staleDepth in @($hubSpeedMap.Keys)) {
                if ($staleDepth -ge $depth) {
                    [void]$hubSpeedMap.Remove($staleDepth)
                }
            }

            if ($devId -match '^(?i)(BTHENUM|BTHLE|SWD|MMDEVAPI)\\') { continue }
            if ([WinUltix.PnpTree]::GetDeviceConfigStatus($devId) -ne 0) { continue }

            if ($devId -match '^USB\\ROOT_HUB') {
                if ($ProbeHubSpeeds.IsPresent) {
                    $rootHubInfo = [WinUltix.UsbProberV2]::ProbeHub($devId)
                    $hubSpeedMap[$depth] = if ($null -ne $rootHubInfo -and $null -ne $rootHubInfo.PortSpeeds) { $rootHubInfo.PortSpeeds } else { @{} }
                } else {
                    $hubSpeedMap[$depth] = $null
                }
                continue
            }

            if ($null -eq $EnumRoot) { continue }
            $dKey = $EnumRoot.OpenSubKey($devId, $false)
            if ($null -eq $dKey) { continue }

            $dRawDesc = ""
            $dFriend  = ""
            $dSvc     = ""
            $dCls     = ""
            $dLoc     = ""
            $dAddrObj = $null
            try {
                $dRawDesc = [string]$dKey.GetValue("DeviceDesc", "")
                $dFriend  = [string]$dKey.GetValue("FriendlyName", "")
                $dSvc     = [string]$dKey.GetValue("Service", "")
                $dCls     = [string]$dKey.GetValue("Class", "")
                if ($ProbeHubSpeeds.IsPresent) {
                    $dLoc     = [string]$dKey.GetValue("LocationInformation", "")
                    $dAddrObj = $dKey.GetValue("Address", $null)
                }
            } finally {
                $dKey.Dispose()
            }

            $rawDName = if ($dRawDesc -match '^@(usb|input|keyboard|msmouse|usbhub3|hidclass|hidserv)\.inf,') { $dRawDesc } elseif (-not [string]::IsNullOrWhiteSpace($dFriend)) { $dFriend } else { $dRawDesc }
            $dName    = Format-UltixDeviceName -RawName $rawDName
            $busDesc  = if ($devId -match '^USB\\') { [WinUltix.UsbProberV2]::GetBusReportedDesc($devId) } else { "" }

            if ($dSvc -match '^(?i)(USBHUB3|usbhub)$') {
                if ($ProbeHubSpeeds.IsPresent) {
                    $subHub = [WinUltix.UsbProberV2]::ProbeHub($devId)
                    $hubSpeedMap[$depth] = if ($null -ne $subHub -and $null -ne $subHub.PortSpeeds) { $subHub.PortSpeeds } else { @{} }
                } else {
                    $hubSpeedMap[$depth] = $null
                }
            }

            $parentHubDepth     = $depth - 1
            $isDirectChildOfHub = $hubSpeedMap.ContainsKey($parentHubDepth)
            $isPhysicalUsbNode  = (
                $isDirectChildOfHub -and
                $devId -match '^USB\\(?!ROOT_HUB)[^\\]+\\[^\\]+$' -and
                $devId -notmatch '(?i)&MI_' -and
                (-not [string]::IsNullOrWhiteSpace($dSvc))
            )

            if ($isPhysicalUsbNode) {
                $portNum  = 0
                $negSpeed = ""
                if ($ProbeHubSpeeds.IsPresent) {
                    $rawAddr = 0L
                    if ($null -ne $dAddrObj -and ($dAddrObj -is [int] -or $dAddrObj -is [long] -or $dAddrObj -is [uint32] -or $dAddrObj -is [uint64])) {
                        $rawAddr = [int64]$dAddrObj
                    } elseif ($null -ne $dAddrObj) {
                        [void][int64]::TryParse([string]$dAddrObj, [ref]$rawAddr)
                    }
                    $portNum = if ($rawAddr -ge 1 -and $rawAddr -le 255) {
                        [int]$rawAddr
                    } elseif ($dLoc -match 'Port_#0*(\d+)') {
                        [int]$matches[1]
                    } else { 0 }

                    $parentSpeedTable = $hubSpeedMap[$parentHubDepth]
                    if ($portNum -gt 0 -and $null -ne $parentSpeedTable -and $parentSpeedTable.ContainsKey($portNum)) {
                        $negSpeed = [string]$parentSpeedTable[$portNum]
                    }
                }

                $currentPhys = [PSCustomObject]@{
                    Depth       = $depth
                    DevId       = $devId
                    PortNumber  = $portNum
                    LinkSpeed   = $negSpeed
                    BusName     = $busDesc
                    BaseName    = $dName
                    BaseService = $dSvc
                    BaseClass   = $dCls
                    Children    = [System.Collections.Generic.List[PSCustomObject]]::new()
                }
                $physDevices.Add($currentPhys)
            } elseif ($null -ne $currentPhys -and $depth -gt $currentPhys.Depth) {
                $currentPhys.Children.Add([PSCustomObject]@{
                    Depth   = $depth
                    DevId   = $devId
                    Name    = $dName
                    BusName = $busDesc
                    Service = $dSvc
                    Class   = $dCls
                })
            }
        }
    } finally {
        if ($ownsEnumRoot -and $null -ne $EnumRoot) { $EnumRoot.Dispose() }
    }

    return [PSCustomObject]@{
        RootHubInfo = $rootHubInfo
        Devices     = $physDevices
    }
}

function Resolve-UltixUsbEndpointInfo {
    param(
        [Parameter(Mandatory=$true)][PSCustomObject]$PhysDevice
    )

    $deviceNodes = @(
        [PSCustomObject]@{
            DevId   = $PhysDevice.DevId
            Name    = $PhysDevice.BaseName
            BusName = $PhysDevice.BusName
            Service = $PhysDevice.BaseService
            Class   = $PhysDevice.BaseClass
        }
    ) + @($PhysDevice.Children)

    $bestName = $PhysDevice.BusName
    if ([string]::IsNullOrWhiteSpace($bestName) -or $bestName -match '^(?i)(USB Receiver|USB Composite Device|Generic|USB Input Device|HID[\s-])') {
        foreach ($n in $deviceNodes) {
            if (-not [string]::IsNullOrWhiteSpace($n.BusName) -and $n.BusName -notmatch '^(?i)(USB Receiver|USB Composite Device|Generic|USB Input Device)') {
                $bestName = $n.BusName
                break
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($bestName) -or $bestName -match '^(?i)(USB Composite Device|Generic|USB Input Device|HID[\s-])') {
        foreach ($n in $deviceNodes) {
            if (-not [string]::IsNullOrWhiteSpace($n.Name) -and $n.Name -notmatch '^(?i)(USB Composite Device|USB Input Device|HID[\s-]|Generic)') {
                $bestName = $n.Name
                break
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($bestName)) { $bestName = $PhysDevice.BaseName }

    $activeSvc    = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { $PhysDevice.BaseClass }
    $isStorage    = $false
    $isCardReader = $false
    $isAudio      = $false
    $isVr         = $false
    $isCam        = $false
    $isBt         = $false
    $isHub        = ($PhysDevice.BaseService -match '^(?i)(USBHUB3|usbhub)$')
    $isOnboardMcu = ($bestName -match '(?i)(AURA\s*LED|Mystic\s*Light|RGB\s*Fusion|Polychrome|ITE\s*Device|Nuvoton)')
    $isWirelessRx = ($bestName -match '(?i)(Receiver|Lightspeed|HyperSpeed|Dongle|2\.4G|Unifying|Bolt)')
    $hasMou       = $false
    $hasKbd       = $false
    $mi00IsKbd    = $false
    $mi00IsMou    = $false

    if ($PhysDevice.BaseClass -eq "Bluetooth" -or $PhysDevice.BaseService -match '^(?i)(BTHUSB|BTHMINI|ibtusb|BtFilter|RtkBtFilter)$' -or $bestName -match '(?i)\b(BT|Bluetooth)\b') {
        $isBt = $true
        $activeSvc = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { "BTHUSB" }
    }

    foreach ($n in $deviceNodes) {
        if ($isBt) { break }
        if ($n.Service -match '^(?i)(AmUStor|rtsuer)$' -or ($bestName -match '(?i)\bCard\b' -and $bestName -match '(?i)\bReader\b')) {
            $isCardReader = $true
            if ($n.Service) { $activeSvc = $n.Service }
        }
        elseif ($n.Service -match '^(?i)(USBSTOR|UASPStor)$' -or $n.Class -eq "DiskDrive") {
            $isStorage = $true
            if ($n.Service -match '^(?i)(USBSTOR|UASPStor)$') { $activeSvc = $n.Service }
        }
        elseif ($n.Class -eq "Bluetooth" -or $n.Service -match '^(?i)(BTHUSB|BTHMINI|ibtusb)$') {
            $isBt = $true
            $activeSvc = if ($PhysDevice.BaseService) { $PhysDevice.BaseService } else { "BTHUSB" }
        }
        elseif ($n.Class -eq "Media" -or $n.Service -match '^(?i)(usbaudio|usbaudio2|iFiUsbAudio)' -or $n.Name -match '(?i)(DAC|iFi|Audio|Headset|Sound)') {
            if ($n.Class -ne "AudioEndpoint" -and $n.Class -ne "SoftwareDevice") {
                $isAudio = $true
                if ($n.Service) { $activeSvc = $n.Service }
            }
        }
        elseif ($n.Name -match '(?i)(Valve Index|Steam Frame|VR|HMD|Lighthouse|Bigscreen Beyond)') {
            $isVr = $true
            if ($n.Service) { $activeSvc = $n.Service }
        }
        elseif ($n.Service -eq "usbvideo" -or $n.Class -in @("Camera", "Image")) {
            $isCam = $true
            if ($n.Service) { $activeSvc = $n.Service }
        }
        elseif ($n.Service -match '^(?i)(USBHUB3|usbhub)$') {
            $isHub = $true
            $activeSvc = $n.Service
        }
        elseif ($n.Service -eq "mouhid" -or $n.Class -eq "Mouse") {
            $hasMou = $true
            if ($n.DevId -match '(?i)&MI_00' -or $n.DevId -notmatch '(?i)&MI_0[1-9]') { $mi00IsMou = $true }
        }
        elseif ($n.Service -eq "kbdhid" -or $n.Class -eq "Keyboard") {
            $hasKbd = $true
            if ($n.DevId -match '(?i)&MI_00' -or $n.DevId -notmatch '(?i)&MI_0[1-9]') { $mi00IsKbd = $true }
        }
    }

    $linkSpeed = if ($PhysDevice.PSObject.Properties['LinkSpeed']) { [string]$PhysDevice.LinkSpeed } else { "" }

    $role               = "[USB DEVICE]"
    $shortTag           = "[HID]"
    $winHub             = $false
    $winStorage         = $false
    $winThrottledStor   = $false
    $winVr              = $false
    $winAudio           = $false
    $winCam             = $false
    $winMouse           = $false
    $winMouseHighSpeed  = $false
    $winHeavy           = $false

    if ($isHub) {
        $role = "[USB HUB]"; $shortTag = "[HUB]"; $winHub = $true
    } elseif ($isOnboardMcu) {
        $role = "[ONBOARD MCU]"; $shortTag = "[MCU]"; $activeSvc = "Internal PCB RGB - Idle"
    } elseif ($isBt) {
        $role = "[BLUETOOTH]"; $shortTag = "[BT]"
    } elseif ($isCardReader) {
        $role = "[CARD READER]"; $shortTag = "[CARD]"
    } elseif ($isStorage) {
        $role = "[STORAGE]"; $shortTag = "[STORAGE]"; $winStorage = $true; $winHeavy = $true
        if ($linkSpeed -match '(?i)(High-Speed|Full-Speed|480\s*Mbps|12\s*Mbps|USB\s*2\.0)') {
            $winThrottledStor = $true
        }
    } elseif ($isVr) {
        $role = "[VR / HMD]"; $shortTag = "[VR]"; $winVr = $true
    } elseif ($isAudio) {
        $role = "[AUDIO / DAC]"; $shortTag = "[AUDIO]"; $winAudio = $true; $winHeavy = $true
    } elseif ($isCam) {
        $role = "[VIDEO / CAM]"; $shortTag = "[CAM]"; $winCam = $true; $winHeavy = $true
    } elseif ($hasMou -and $hasKbd) {
        if ($isWirelessRx -or $mi00IsMou -or -not $mi00IsKbd) {
            $role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "mouhid"; $winMouse = $true
        } else {
            $role = "[KEYBOARD]"; $shortTag = "[KBD]"; $activeSvc = "kbdhid"
        }
    } elseif ($hasMou) {
        $role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "mouhid"; $winMouse = $true
    } elseif ($isWirelessRx -and -not $hasKbd) {
        $role = "[MOUSE / HID]"; $shortTag = "[MOUSE]"; $activeSvc = "2.4GHz Wireless Rx"; $winMouse = $true
    } elseif ($hasKbd) {
        $role = "[KEYBOARD]"; $shortTag = "[KBD]"; $activeSvc = "kbdhid"
    } elseif ($PhysDevice.Children | Where-Object { $_.Class -eq "HIDClass" -or $_.Service -eq "HidUsb" }) {
        $role = "[HID / INPUT]"; $shortTag = "[HID]"; $activeSvc = "HidUsb"
    }

    if ($winMouse -and $linkSpeed -match '(?i)(480\s*Mbps|High-Speed|SuperSpeed|Gbps)') {
        $winMouseHighSpeed = $true
    }

    return [PSCustomObject]@{
        BestName           = $bestName
        Role               = $role
        ShortTag           = $shortTag
        ActiveService      = $activeSvc
        IsHub              = $winHub
        IsStorage          = $winStorage
        IsThrottledStorage = $winThrottledStor
        IsVr               = $winVr
        IsAudio            = $winAudio
        IsCam              = $winCam
        IsMouse            = $winMouse
        MouseIsHighSpeed   = $winMouseHighSpeed
        IsHeavy            = $winHeavy
    }
}