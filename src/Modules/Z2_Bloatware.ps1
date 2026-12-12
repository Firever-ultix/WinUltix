# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z2_BLOATWARE.PS1 - BLOATWARE & APPS MODULE
# Z2_Bloatware: Multi-profile OneDrive amputation, 68-target UWP Bloatware & Windows Recall/Copilot AI removal, 20-target FOD Preset, Appx Framework Garbage Collector, CBS Stubs, and 4 manual package/feature inspector grids.
# ==========================================

# ------------------------------------------
# Z2: SHARED PROTECTED APPX WHITELIST (AUTO-HYDRATED INTO RUNSPACES)
# ------------------------------------------
function Get-UltixProtectedAppxRegex {
    # Ironclad anchored whitelist: Core Shell/OS UI (Win10 & Win11 24H2/25H2/26H2), WAM Auth, Defender/SecHealth,
    # GamingServices/Xbox/Store/WinGet Identity & Source Index, Shared WinUI/AppSDK Runtimes, and Hardware Media Codecs.
    # Vendor DCH panels (NVIDIA/AMD/Intel/Realtek/HP/Waves) are intentionally omitted here so manual grids can still clean stale hardware drivers.
    $protectedPatterns = @(
        # Core Shell, Explorer, Search & OS UI (24H2 / 25H2 / 26H2)
        'Microsoft\.Windows\.ShellExperienceHost$'
        'Microsoft\.Windows\.StartMenuExperienceHost$'
        'Microsoft\.Windows\.PeopleExperienceHost$'
        'Microsoft\.Windows\.Search$'
        'Microsoft\.Windows\.CloudExperienceHost$'
        'Microsoft\.Windows\.AssignedAccessLockApp$'
        'Microsoft\.Windows\.CapturePicker$'
        'Microsoft\.Windows\.XGpuEjectDialog$'
        'Microsoft\.Windows\.PinningConfirmationDialog$'
        'Microsoft\.Windows\.OOBENetworkCaptivePortal$'
        'Microsoft\.Windows\.OOBENetworkConnectionFlow$'
        'Microsoft\.Windows\.Apprep\.ChxApp$'
        'Microsoft\.Windows\.AugLoop'
        'MicrosoftWindows\.Client\.(?!WebExperience(?:$|\.))'
        'MicrosoftWindows\.UndockedDevKit$'
        'windows\.immersivecontrolpanel$'
        'Windows\.CBSPreview$'
        'Windows\.PrintDialog$'
        'Microsoft\.LanguageExperiencePack'

        # Authentication (WAM / MSA / Entra ID), Security & Lock Screen
        'Microsoft\.AAD\.BrokerPlugin$'
        'Microsoft\.AccountsControl$'
        'Microsoft\.AsyncTextService$'
        'Microsoft\.BioEnrollment$'
        'Microsoft\.CredDialogHost$'
        'Microsoft\.ECApp$'
        'Microsoft\.LockApp$'
        'Microsoft\.Win32WebViewHost$'
        'Microsoft\.(?:Windows\.)?SecHealthUI$'
        'Microsoft\.WindowsDefender'

        # Microsoft Store & WinGet Package Manager
        'Microsoft\.WindowsStore$'
        'Microsoft\.StorePurchaseApp$'
        'Microsoft\.DesktopAppInstaller$'
        'Microsoft\.Winget\.'
        'Microsoft\.WindowsPackageManager'
        'Microsoft\.Services\.Store\.'

        # Gaming Core Runtime & Graphics Mapping Layers (XboxGameOverlay != XboxGamingOverlay)
        'Microsoft\.GamingServices$'
        'Microsoft\.XboxGameCallableUI$'
        'Microsoft\.XboxIdentityProvider$'
        'Microsoft\.XboxGameOverlay$'
        'Microsoft\.DirectX'
        'Microsoft\.D3DMappingLayers$'

        # Shared Frameworks, WinUI 3 & Windows App SDK (incl. DDLM / Singleton / CBS)
        'Microsoft\.VCLibs\.'
        'Microsoft\.NET\.'
        'Microsoft\.UI\.Xaml'
        'Microsoft\.WinJS\.'
        'Microsoft\.Win(?:dows)?\.?AppRuntime'
        'Microsoft\.WindowsAppSDK'
        'Microsoft\.Graphics\.Canvas'
        'Microsoft\.AIFabric'
        'Microsoft\.ApplicationCompatibilityEnhancements$'

        # Core Inbox Utilities (exact anchors prevent hiding Paint 3D / 3rd-party tools)
        'Microsoft\.WindowsCalculator$'
        'Microsoft\.WindowsNotepad$'
        'Microsoft\.Paint$'
        'Microsoft\.WindowsTerminal(?:Preview)?$'
        'Microsoft\.ScreenSketch$'
        'Microsoft\.MicrosoftEdge\.Stable$'

        # Hardware & WIC Media Codecs (incl. JPEG-XL for Win11 24H2+)
        'Microsoft\.(?:HEIFImageExtension|HEVCVideoExtension|VP9VideoExtensions|WebMediaExtensions|WebpImageExtension|RawImageExtension|AV1VideoExtension|AVCEncoderVideoExtension|MPEG2VideoExtension|JPEG-XLImageExtension)'
    )

    return '^(?i)(?:' + ($protectedPatterns -join '|') + ')'
}

function Resolve-UltixPackageFamilyName {
    param([AllowEmptyString()][string]$PackageName)
    if ([string]::IsNullOrWhiteSpace($PackageName)) { return "" }
    $pkgParts = $PackageName -split '_'
    if ($pkgParts.Count -ge 5 -and -not [string]::IsNullOrWhiteSpace($pkgParts[0]) -and -not [string]::IsNullOrWhiteSpace($pkgParts[-1])) {
        $baseName = ($pkgParts[0..($pkgParts.Count - 5)] -join '_')
        return "${baseName}_$($pkgParts[-1])"
    }
    return ""
}

function Set-UltixAppxDeprovisionedLock {
    param(
        [Parameter(Mandatory=$true)][string]$PackageFamilyName,
        [string]$Module = "Z2_Bloatware"
    )
    if ([string]::IsNullOrWhiteSpace($PackageFamilyName)) { return $false }

    $deprovRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned"
    $deprovPath = "$deprovRoot\$PackageFamilyName"
    if (Test-Path -LiteralPath $deprovPath) { return $true }

    try {
        New-UltixRegKey -Path $deprovPath -EscalateAcl -Module $Module
        return $true
    } catch {
        Write-GUI "    [!] Failed to lock Deprovisioned key for ${PackageFamilyName}: $($_.Exception.Message)"
        return $false
    }
}

function Remove-UltixProvisionedAppxSafe {
    param(
        [Parameter(Mandatory=$true)][string]$PackageName,
        [string]$DisplayName = "",
        [string]$Module = "Z2_Bloatware"
    )
    $label      = if (-not [string]::IsNullOrWhiteSpace($DisplayName)) { $DisplayName } else { $PackageName }
    $provPfn    = Resolve-UltixPackageFamilyName -PackageName $PackageName
    $status     = "Failed"
    $restartReq = $false
    $errorMsg   = ""
    $lockOk     = $false

    try {
        Write-UltixExpertCommand -CommandText "Remove-AppxProvisionedPackage -Online -PackageName '$PackageName'" -Module $Module
        $provRes = Remove-AppxProvisionedPackage -Online -PackageName $PackageName -ErrorAction Stop
        Write-UltixExpertResult -OutputText "Deprovisioned base image: $label" -ExitCode 0 -Module $Module
        if ($null -ne $provRes -and $provRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $provRes.RestartNeeded) {
            $restartReq = $true
            Set-UltixRebootRequired -Reason "Appx Deprovision"
        }
        $status = "Removed"
    } catch {
        $errorMsg = $_.Exception.Message
        Write-UltixExpertResult -OutputText $errorMsg -ExitCode 1 -Module $Module
        if ($_.Exception.HResult -in @(-2147024894, -2147024893) -or $errorMsg -match "(?i)0x80070002|0x80070003") {
            $status = "StubMissing"
        } else {
            $status = "Failed"
        }
    } finally {
        if (-not [string]::IsNullOrWhiteSpace($provPfn)) {
            $lockOk = Set-UltixAppxDeprovisionedLock -PackageFamilyName $provPfn -Module $Module
        }
    }

    return [PSCustomObject]@{
        Status        = $status
        RestartNeeded = $restartReq
        LockApplied   = $lockOk
        ErrorMessage  = $errorMsg
    }
}

function Remove-UltixInstalledAppxSafe {
    param(
        [Parameter(Mandatory=$true)][string]$PackageFullName,
        [string]$DisplayName = "",
        [string]$PackageFamilyName = "",
        [string]$Module = "Z2_Bloatware"
    )
    $label        = if (-not [string]::IsNullOrWhiteSpace($DisplayName)) { $DisplayName } else { $PackageFullName }
    $usedFallback = $false
    $status       = "Failed"
    $errorMsg     = ""

    try {
        Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$PackageFullName' -AllUsers" -Module $Module
        try {
            Remove-AppxPackage -Package $PackageFullName -AllUsers -ErrorAction Stop
        } catch {
            Write-UltixExpertResult -OutputText "AllUsers failed ($($_.Exception.Message)) -> retrying CurrentUser" -ExitCode 1 -Module $Module
            Write-UltixExpertCommand -CommandText "Remove-AppxPackage -Package '$PackageFullName'" -Module $Module
            Remove-AppxPackage -Package $PackageFullName -ErrorAction Stop
            $usedFallback = $true
        }

        $scopeNote = if ($usedFallback) { "CurrentUser fallback" } else { "AllUsers" }
        Write-UltixExpertResult -OutputText "Removed Appx package: $label ($scopeNote)" -ExitCode 0 -Module $Module

        if (-not [string]::IsNullOrWhiteSpace($PackageFamilyName)) {
            [void](Set-UltixAppxDeprovisionedLock -PackageFamilyName $PackageFamilyName -Module $Module)
        }
        $status = "Removed"
    } catch {
        $errorMsg = $_.Exception.Message
        Write-UltixExpertResult -OutputText $errorMsg -ExitCode 1 -Module $Module
        $status = "Failed"
    }

    return [PSCustomObject]@{
        Status       = $status
        UsedFallback = $usedFallback
        ErrorMessage = $errorMsg
    }
}

function Remove-UltixCapabilitySafe {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [string]$Module = "Z2_Bloatware"
    )
    $status     = "Failed"
    $restartReq = $false
    $errorMsg   = ""

    try {
        Write-UltixExpertCommand -CommandText "Remove-WindowsCapability -Online -Name '$Name'" -Module $Module
        $capRes = Remove-WindowsCapability -Online -Name $Name -ErrorAction Stop
        Write-UltixExpertResult -OutputText "Removed FOD capability: $Name" -ExitCode 0 -Module $Module
        if ($null -ne $capRes -and $capRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $capRes.RestartNeeded) {
            $restartReq = $true
            Set-UltixRebootRequired -Reason "Windows Capabilities (FOD)"
        }
        $status = "Removed"
    } catch {
        $errorMsg = $_.Exception.Message
        Write-UltixExpertResult -OutputText $errorMsg -ExitCode 1 -Module $Module
        $status = "Failed"
    }

    return [PSCustomObject]@{
        Status        = $status
        RestartNeeded = $restartReq
        ErrorMessage  = $errorMsg
    }
}

function Get-UltixInboxNicFodStatus {
    # Inspects active physical Net class devices (GUID {4d36e972-e325-11ce-bfc1-08002be10318})
    # to check if any active adapter relies on a Microsoft inbox driver instead of an OEM (oemXX.inf) package.
    $usingInboxWifi = $false
    $usingInboxEth  = $false

    $classRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}", $false)
    if ($null -eq $classRoot) {
        return [PSCustomObject]@{ InboxWifiActive = $false; InboxEthActive = $false }
    }

    try {
        foreach ($subName in $classRoot.GetSubKeyNames()) {
            if ($subName -notmatch '^\d{4}$') { continue }
            $drvKey = $classRoot.OpenSubKey($subName, $false)
            if ($null -eq $drvKey) { continue }
            try {
                $infPath = [string]$drvKey.GetValue("InfPath", "")
                # If InfPath starts with oemXX.inf, the card uses a vendor-supplied driver package (FOD not needed)
                if ([string]::IsNullOrWhiteSpace($infPath) -or $infPath -match '^(?i)oem\d+\.inf$') { continue }

                $drvDesc = [string]$drvKey.GetValue("DriverDesc", "")

                # Verify if a bound physical device instance (PCI, USB, ACPI/CNVio, SDIO) is currently active in CfgMgr32
                $isActiveHw = $false
                $devInstId  = [string]$drvKey.GetValue("DeviceInstanceID", "")
                if ($devInstId -match '^(?i)(PCI|USB|ACPI|SD)\\' -and [WinUltix.PnpTree]::GetDeviceConfigStatus($devInstId) -eq 0) {
                    $isActiveHw = $true
                }

                if (-not $isActiveHw) {
                    $linkKey = $drvKey.OpenSubKey("Linkage", $false)
                    if ($null -ne $linkKey) {
                        try {
                            [string[]]$rootDev = $linkKey.GetValue("RootDevice", @())
                            foreach ($pnpId in $rootDev) {
                                if ($pnpId -match '^(?i)(PCI|USB|ACPI|SD)\\' -and [WinUltix.PnpTree]::GetDeviceConfigStatus($pnpId) -eq 0) {
                                    $isActiveHw = $true
                                    break
                                }
                            }
                        } finally {
                            $linkKey.Dispose()
                        }
                    }
                }

                if ($isActiveHw) {
                    $ifType    = $drvKey.GetValue("*IfType", 0)
                    $physMedia = $drvKey.GetValue("*PhysicalMediaType", 0)
                    $isWlan    = ($ifType -eq 71 -or $physMedia -eq 9 -or $infPath -match '(?i)(wlan|wifi|netwtw|netrtwl|netr28|netathr|netbc6)' -or $drvDesc -match '(?i)(Wi-Fi|WiFi|Wireless|802\.11|WLAN)')
                    if ($isWlan) {
                        $usingInboxWifi = $true
                    } else {
                        $usingInboxEth = $true
                    }
                }
            } finally {
                $drvKey.Dispose()
            }
        }
    } finally {
        $classRoot.Dispose()
    }

    return [PSCustomObject]@{
        InboxWifiActive = $usingInboxWifi
        InboxEthActive  = $usingInboxEth
    }
}


# ------------------------------------------
# Z2: BLOATWARE AUDITS (PURE RUNSPACE WORKERS)
# ------------------------------------------
function Get-OneDriveState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    $userProfiles = @(Get-UltixUserProfiles)
    $loadedHives  = @($userProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })

    # Fallback to HKCU if no loaded SID hives were returned
    if ($loadedHives.Count -eq 0) {
        $loadedHives = @(
            [PSCustomObject]@{
                SID          = "CurrentUser"
                UserName     = $env:USERNAME
                LocalPath    = $env:USERPROFILE
                HiveRoot     = "HKCU:"
                IsHiveLoaded = $true
            }
        )
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }

    # 1. Core Executables, Scheduled Tasks & Multi-Profile Run Keys (SystemRoot stubs are left dormant for SFC/DISM integrity)
    $exeCandidates = @(
        "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe",
        "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe",
        "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe"
    )
    foreach ($prof in $userProfiles) {
        if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
            $exeCandidates += (Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive\OneDrive.exe")
        }
    }

    $hasBinary = $false
    foreach ($exePath in ($exeCandidates | Select-Object -Unique)) {
        if ([System.IO.File]::Exists($exePath)) {
            $hasBinary = $true
            break
        }
    }

    $liveProcs = @(Get-Process -Name "OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth" -ErrorAction SilentlyContinue)
    $hasLiveProc = ($liveProcs.Count -gt 0)
    foreach ($lp in $liveProcs) { if ($null -ne $lp) { $lp.Dispose() } }
    $odTasks   = @(Get-ScheduledTask -TaskName "*OneDrive*" -ErrorAction SilentlyContinue)
    $hasRunKey = $false

    $runRoots = [System.Collections.Generic.List[string]]::new()
    $runRoots.Add("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")
    $runRoots.Add("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
    foreach ($hive in $loadedHives) {
        $runRoots.Add("$($hive.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Run")
        $runRoots.Add("$($hive.HiveRoot)\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
    }

    foreach ($runPath in ($runRoots | Select-Object -Unique)) {
        if (Test-Path -LiteralPath $runPath) {
            $runProps = Get-ItemProperty -LiteralPath $runPath -ErrorAction SilentlyContinue
            if ($null -ne $runProps -and ($runProps.PSObject.Properties.Match("OneDrive*").Count -gt 0)) {
                $hasRunKey = $true
                break
            }
        }
    }

    $isCoreDetected = ($hasBinary -or $hasRunKey -or $hasLiveProc -or ($odTasks.Count -gt 0))

    $results.Add([PSCustomObject]@{
        UIDisplayName = "Core: OneDrive Setup and Startup Routine"
        IsDetected    = $isCoreDetected
        ActionData    = @{ Type = "Core" }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 55 }

    # 2. Multi-Profile Zombie Registry Keys & Explorer\Desktop\NameSpace CLSIDs (Inspected across all loaded HKEY_USERS\<SID> hives)
    $zombieSubKeys = @("SyncEngine", "Client_Policy", "Accounts")
    $knownNsGuids  = @("{018D5C66-4533-4307-9B53-224DE2ED1FE6}", "{04271989-C4D2-430F-9D0E-2A48B44B1A5C}")

    foreach ($hive in $loadedHives) {
        foreach ($subKey in $zombieSubKeys) {
            $fullRegPath   = "$($hive.HiveRoot)\Software\Microsoft\OneDrive\$subKey"
            $isKeyDetected = (Test-Path -LiteralPath $fullRegPath)

            # Windows Shell / Windows Backup periodically stamps a bare 'LastUpdate' timestamp under OneDrive\Accounts
            # even after complete uninstallation; only flag Accounts when actual account subkeys or profile values exist.
            if ($isKeyDetected -and $subKey -eq "Accounts") {
                $accKey = Get-Item -LiteralPath $fullRegPath -ErrorAction SilentlyContinue
                if ($null -ne $accKey) {
                    try {
                        $realVals = @($accKey.GetValueNames() | Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_ -ne "LastUpdate" })
                        if ($accKey.SubKeyCount -eq 0 -and $realVals.Count -eq 0) {
                            $isKeyDetected = $false
                        }
                    } finally {
                        $accKey.Dispose()
                    }
                }
            }

            $results.Add([PSCustomObject]@{
                UIDisplayName = "Registry ($($hive.UserName)): $subKey"
                IsDetected    = $isKeyDetected
                ActionData    = @{ Type = "Registry"; Path = $fullRegPath }
            })
        }

        # Inspect Explorer\Desktop\NameSpace for residual OneDrive shell folders
        $nsRoot = "$($hive.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace"
        $foundNsKeys = [System.Collections.Generic.List[string]]::new()

        if (Test-Path -LiteralPath $nsRoot) {
            foreach ($nsSub in (Get-ChildItem -LiteralPath $nsRoot -ErrorAction SilentlyContinue)) {
                try {
                    $childName = $nsSub.PSChildName
                    $defVal    = [string]$nsSub.GetValue("", "")
                    if ($childName -in $knownNsGuids -or $defVal -match '(?i)OneDrive') {
                        $foundNsKeys.Add($childName)
                    }
                } catch {
                } finally {
                    $nsSub.Dispose()
                }
            }
        }

        if ($foundNsKeys.Count -gt 0) {
            foreach ($nsGuid in $foundNsKeys) {
                $results.Add([PSCustomObject]@{
                    UIDisplayName = "Shell NameSpace ($($hive.UserName)): $nsGuid"
                    IsDetected    = $true
                    ActionData    = @{ Type = "Registry"; Path = "$nsRoot\$nsGuid" }
                })
            }
        } else {
            $results.Add([PSCustomObject]@{
                UIDisplayName = "Shell NameSpace ($($hive.UserName)): {018D5C66-4533-4307-9B53-224DE2ED1FE6}"
                IsDetected    = $false
                ActionData    = @{ Type = "Registry"; Path = "$nsRoot\{018D5C66-4533-4307-9B53-224DE2ED1FE6}" }
            })
        }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }

    # 3. System Data & Per-Machine Installation Folders
    $staticFolders = @(
        "$env:ProgramFiles\Microsoft OneDrive",
        "${env:ProgramFiles(x86)}\Microsoft OneDrive",
        "$env:PROGRAMDATA\Microsoft OneDrive",
        "$env:SystemDrive\OneDriveTemp"
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

    foreach ($folder in $staticFolders) {
        $results.Add([PSCustomObject]@{
            UIDisplayName = "Folder: $folder"
            IsDetected    = (Test-Path -LiteralPath $folder)
            ActionData    = @{ Type = "Folder"; Path = $folder }
        })
    }

    # 4. Dynamic User Profiles Data Folders (Zero hardcoded C:\Users)
    foreach ($prof in $userProfiles) {
        $userPath = Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive"
        $results.Add([PSCustomObject]@{
            UIDisplayName = "User Data: $($prof.UserName)"
            IsDetected    = (Test-Path -LiteralPath $userPath)
            ActionData    = @{ Type = "Folder"; Path = $userPath }
        })
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

function Get-CapabilitiesState {
    Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
    if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }

    # Structured FOD catalog (Win10 & Win11 24H2/25H2/26H2) with explicit OptIn safety flags
    $capsCatalog = @(
        @{ Label = "FOD: Print.Fax.Scan (Windows Fax & Scan)";                       Pattern = "Print.Fax.Scan~*";                        OptIn = $false }
        @{ Label = "FOD: App.StepsRecorder (Legacy PSR - Deprecated)";               Pattern = "App.StepsRecorder~*";                     OptIn = $false }
        @{ Label = "FOD: Media.WindowsMediaPlayer (Legacy WMP32)";                   Pattern = "Media.WindowsMediaPlayer~*";              OptIn = $false }
        @{ Label = "FOD: MathRecognizer (Math Input Panel)";                         Pattern = "MathRecognizer~*";                        OptIn = $false }
        @{ Label = "FOD: App.Support.QuickAssist (Legacy FOD)";                      Pattern = "App.Support.QuickAssist~*";               OptIn = $false }
        @{ Label = "FOD: Microsoft.Windows.WordPad (Win10 / 23H2 Legacy)";           Pattern = "Microsoft.Windows.WordPad~*";             OptIn = $false }
        @{ Label = "FOD: OneCoreUAP.OneSync (Legacy UWP Mail/Calendar Sync)";        Pattern = "OneCoreUAP.OneSync~*";                    OptIn = $false }
        @{ Label = "FOD: Microsoft.Wallpapers.Extended (Extra Theme Content)";       Pattern = "Microsoft.Wallpapers.Extended~*";         OptIn = $false }
        @{ Label = "FOD: XPS.Viewer (Legacy Document Viewer)";                       Pattern = "XPS.Viewer~*";                            OptIn = $false }
        @{ Label = "FOD: App.WirelessDisplay.Connect (Miracast Receiver)";           Pattern = "App.WirelessDisplay.Connect~*";           OptIn = $true  }
        @{ Label = "FOD: Browser.InternetExplorer (Edge IE Mode Engine)";            Pattern = "Browser.InternetExplorer~*";              OptIn = $true  }
        @{ Label = "FOD: Print.Management.Console (printmanagement.msc)";            Pattern = "Print.Management.Console~*";              OptIn = $true  }
        @{ Label = "FOD: Microsoft.Windows.PowerShell.ISE (Legacy PS 5.1 Editor)";   Pattern = "Microsoft.Windows.PowerShell.ISE~*";      OptIn = $true  }
        @{ Label = "FOD: WMIC (Legacy WMI CLI - Removed Post-Aug 2026)";             Pattern = "WMIC~*";                                  OptIn = $true  }
        @{ Label = "FOD: Hello.Face (Windows Hello Facial Recognition)";             Pattern = "Hello.Face.*";                            OptIn = $true  }
        @{ Label = "FOD: Language.Handwriting (Pen / Ink Recognition)";              Pattern = "Language.Handwriting~*";                  OptIn = $true  }
        @{ Label = "FOD: Language.Speech (Offline Voice Recognition)";               Pattern = "Language.Speech~*";                       OptIn = $true  }
        @{ Label = "FOD: Language.TextToSpeech (Offline TTS / Narrator Voices)";     Pattern = "Language.TextToSpeech~*";                 OptIn = $true  }
        @{ Label = "FOD: Ethernet.Client";                                           Pattern = "Microsoft.Windows.Ethernet.Client.*";     OptIn = $true; NicGuard = "Eth"  }
        @{ Label = "FOD: Wifi.Client";                                               Pattern = "Microsoft.Windows.Wifi.Client.*";         OptIn = $true; NicGuard = "Wifi" }
    )

    $nicFodStatus  = Get-UltixInboxNicFodStatus
    $installedCaps = @(Get-WindowsCapability -Online -ErrorAction SilentlyContinue | Where-Object { $_.State -eq 'Installed' })
    if ($null -ne $UltixSync) { $UltixSync.Progress = 65 }

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $total   = $capsCatalog.Count
    $idx     = 0

    foreach ($entry in $capsCatalog) {
        $idx++
        if ($null -ne $UltixSync) {
            $UltixSync.Progress = 65 + [int](($idx / $total) * 35)
        }

        $found      = @($installedCaps | Where-Object { $_.Name -like $entry.Pattern })
        $isDetected = ($found.Count -gt 0)
        $dispLabel  = $entry.Label

        if ($entry.NicGuard -eq "Eth") {
            if ($isDetected -and $nicFodStatus.InboxEthActive) {
                $isDetected = $false
                $found      = @()
                $dispLabel  = "FOD: Ethernet.Client [LOCKED - Active NIC is using MS Inbox Driver; install OEM driver first]"
            } else {
                $dispLabel  = "FOD: Ethernet.Client (MS Inbox LAN Drivers - Safe: OEM driver active, install OEM driver first if changing NIC)"
            }
        } elseif ($entry.NicGuard -eq "Wifi") {
            if ($isDetected -and $nicFodStatus.InboxWifiActive) {
                $isDetected = $false
                $found      = @()
                $dispLabel  = "FOD: Wifi.Client [LOCKED - Active Wi-Fi is using MS Inbox Driver; install OEM driver first]"
            } else {
                $dispLabel  = "FOD: Wifi.Client (MS Inbox WLAN Drivers - Safe: OEM driver active, install OEM driver first if changing Wi-Fi)"
            }
        }

        $results.Add([PSCustomObject]@{
            UIDisplayName = $dispLabel
            IsDetected    = $isDetected
            OptIn         = [bool]$entry.OptIn
            ActionData    = $found
        })
    }
    return $results
}

function Get-GarbageCollectorState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
    $allPackages = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue)
    if ($null -ne $UltixSync) { $UltixSync.Progress = 35 }

    $critical = Get-UltixProtectedAppxRegex

    # 1. Seed active dependencies from all non-framework packages (including NonRemovable SystemApps and ResourcePackages)
    $rootPackages       = @($allPackages | Where-Object { $_.IsFramework -eq $false -or $_.IsResourcePackage -eq $true -or $_.NonRemovable -eq $true -or $_.Name -match $critical })
    $activeDependencies = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $installedNames     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($pkg in $allPackages) {
        if (-not [string]::IsNullOrWhiteSpace($pkg.Name)) {
            [void]$installedNames.Add($pkg.Name)
        }
    }

    foreach ($app in $rootPackages) {
        if ($app.Dependencies) {
            foreach ($dep in $app.Dependencies) {
                if (-not [string]::IsNullOrWhiteSpace($dep.PackageFullName)) {
                    [void]$activeDependencies.Add($dep.PackageFullName)
                }
            }
        }
    }

    # 2. Compute transitive closure for Framework -> Framework dependency chains
    $allFrameworks = @($allPackages | Where-Object { $_.IsFramework -eq $true })
    $addedNew = $true
    while ($addedNew) {
        $addedNew = $false
        foreach ($fw in $allFrameworks) {
            if ($activeDependencies.Contains($fw.PackageFullName) -and $fw.Dependencies) {
                foreach ($nestedDep in $fw.Dependencies) {
                    if (-not [string]::IsNullOrWhiteSpace($nestedDep.PackageFullName)) {
                        if ($activeDependencies.Add($nestedDep.PackageFullName)) {
                            $addedNew = $true
                        }
                    }
                }
            }
        }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 65 }

    # 3. Filter candidate frameworks strictly excluding protected runtimes, non-removable packages, and resource packs
    $candidateFrameworks = @($allFrameworks | Where-Object {
        $_.NonRemovable -eq $false -and
        $_.IsResourcePackage -eq $false -and
        $_.Name -notmatch $critical
    })

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($fw in $candidateFrameworks) {
        if (-not $activeDependencies.Contains($fw.PackageFullName)) {
            $results.Add([PSCustomObject]@{
                UIDisplayName = "Orphaned Framework: $($fw.Name) ($($fw.Version))"
                IsDetected    = $true
                ActionData    = @{ Type = "Framework"; Target = $fw.PackageFullName }
            })
        }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 85 }

    # 4. Inspect Provisioned packages (shielded by unified $critical regex)
    $provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
    foreach ($prov in $provisioned) {
        if ($prov.DisplayName -match $critical) { continue }
        if (-not $installedNames.Contains($prov.DisplayName)) {
            $results.Add([PSCustomObject]@{
                UIDisplayName = "Orphaned Base: $($prov.DisplayName)"
                IsDetected    = $true
                ActionData    = @{ Type = "Provisioned"; Target = $prov.PackageName }
            })
        }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

function Get-BloatwareState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }

    # Ordered, non-overlapping definitions matching Windows 11 24H2/25H2/26H2 packages
    $appCatalog = @(
        @{ Label = "Windows Recall & AI Snapshots (24H2/25H2/26H2)"; Pattern = "*Recall*|*AIDataAnalysis*"; IsRecall = $true }
        @{ Label = "Windows Copilot & AI Assistant";              Pattern = "Microsoft.Copilot*|Microsoft.Windows.Ai.Copilot*|Microsoft.Windows.Copilot*" }
        @{ Label = "Microsoft Bing Search (BingSearch)";          Pattern = "Microsoft.BingSearch*" }
        @{ Label = "Microsoft News (BingNews)";                   Pattern = "Microsoft.BingNews*" }
        @{ Label = "Microsoft Weather (BingWeather)";             Pattern = "Microsoft.BingWeather*" }
        @{ Label = "Microsoft Finance / Sports / Food (Bing)";    Pattern = "Microsoft.BingFinance|Microsoft.BingSports|Microsoft.BingFoodAndDrink|Microsoft.BingTravel|Microsoft.BingHealthAndFitness|Microsoft.BingTranslator" }
        @{ Label = "Microsoft To Do (Todos)";                     Pattern = "Microsoft.Todos" }
        @{ Label = "Microsoft Sticky Notes (StickyNotes)";        Pattern = "Microsoft.MicrosoftStickyNotes" }
        @{ Label = "Microsoft Teams Personal / Work (MSTeams)";   Pattern = "MSTeams|MicrosoftTeams" }
        @{ Label = "New Outlook for Windows (OutlookForWindows)"; Pattern = "Microsoft.OutlookForWindows" }
        @{ Label = "Mail & Calendar (CommunicationsApps)";        Pattern = "microsoft.windowscommunicationsapps" }
        @{ Label = "Microsoft 365 / Copilot Hub (OfficeHub)";     Pattern = "Microsoft.MicrosoftOfficeHub" }
        @{ Label = "Microsoft OneNote (Legacy UWP)";              Pattern = "Microsoft.Office.OneNote" }
        @{ Label = "Microsoft Family Safety";                     Pattern = "MicrosoftCorporationII.MicrosoftFamily|Microsoft.ParentalControls*" }
        @{ Label = "Microsoft Clipchamp Video Editor";            Pattern = "Clipchamp.Clipchamp" }
        @{ Label = "Windows Dev Home (DevHome)";                  Pattern = "Microsoft.Windows.DevHome*|Microsoft.DevHome*" }
        @{ Label = "Power Automate Desktop";                      Pattern = "Microsoft.PowerAutomateDesktop" }
        @{ Label = "Microsoft Edge Game Assist";                  Pattern = "Microsoft.Edge.GameAssist" }
        @{ Label = "Windows Widgets (Client.WebExperience)";      Pattern = "MicrosoftWindows.Client.WebExperience" }
        @{ Label = "Widgets Platform Runtime";                    Pattern = "Microsoft.WidgetsPlatformRuntime" }
        @{ Label = "Start Experiences App (24H2/25H2 Feed)";      Pattern = "Microsoft.StartExperiencesApp*" }
        @{ Label = "Cross Device Experience Host";                Pattern = "MicrosoftWindows.CrossDevice|Microsoft.CrossDevice*" }
        @{ Label = "Phone Link (YourPhone)";                      Pattern = "Microsoft.YourPhone" }
        @{ Label = "Quick Assist (Remote Help)";                  Pattern = "MicrosoftCorporationII.QuickAssist" }
        @{ Label = "Windows Feedback Hub";                        Pattern = "Microsoft.WindowsFeedbackHub" }
        @{ Label = "Get Help (Contact Support)";                  Pattern = "Microsoft.GetHelp" }
        @{ Label = "Windows Tips (GetStarted)";                   Pattern = "Microsoft.Getstarted" }
        @{ Label = "Windows Maps";                                Pattern = "Microsoft.WindowsMaps" }
        @{ Label = "Windows Alarms & Clock";                      Pattern = "Microsoft.WindowsAlarms" }
        @{ Label = "Windows Voice Recorder (SoundRecorder)";      Pattern = "Microsoft.WindowsSoundRecorder" }
        @{ Label = "Windows Camera";                              Pattern = "Microsoft.WindowsCamera"; OptIn = $true }
        @{ Label = "Windows Photos";                              Pattern = "Microsoft.Windows.Photos"; OptIn = $true }
        @{ Label = "Media Player / Groove Music (ZuneMusic)";     Pattern = "Microsoft.ZuneMusic" }
        @{ Label = "Movies & TV (ZuneVideo)";                     Pattern = "Microsoft.ZuneVideo" }
        @{ Label = "Microsoft Solitaire Collection";              Pattern = "Microsoft.MicrosoftSolitaireCollection" }
        @{ Label = "Xbox App (GamingApp)";                        Pattern = "Microsoft.GamingApp|Microsoft.XboxApp"; OptIn = $true }
        @{ Label = "Xbox Game Bar (XboxGamingOverlay)";           Pattern = "Microsoft.XboxGamingOverlay"; OptIn = $true }
        @{ Label = "Xbox Speech To Text Overlay";                 Pattern = "Microsoft.XboxSpeechToTextOverlay"; OptIn = $true }
        @{ Label = "Xbox TCUI (Live In-Game Experience)";         Pattern = "Microsoft.Xbox.TCUI"; OptIn = $true }
        @{ Label = "Microsoft People";                            Pattern = "Microsoft.People" }
        @{ Label = "Skype UWP";                                   Pattern = "Microsoft.SkypeApp" }
        @{ Label = "Cortana (Legacy & Store)";                    Pattern = "Microsoft.549981C3F5F10*|Microsoft.Windows.Cortana*" }
        @{ Label = "Mixed Reality Portal";                        Pattern = "Microsoft.MixedReality.Portal" }
        @{ Label = "3D Builder & 3D Viewer";                      Pattern = "Microsoft.3DBuilder|Microsoft.Microsoft3DViewer" }
        @{ Label = "OneDrive UWP Sync Client";                    Pattern = "Microsoft.OneDriveSync" }

        # Third-Party Casual Games (Granular)
        @{ Label = "King: Candy Crush Saga";                      Pattern = "*CandyCrush*" }
        @{ Label = "King: Bubble Witch Saga";                     Pattern = "*BubbleWitch*" }
        @{ Label = "King: Farm Heroes Saga";                      Pattern = "*FarmHeroes*" }
        @{ Label = "Gameloft: March of Empires";                  Pattern = "*MarchofEmpires*" }
        @{ Label = "Playrix: Homescapes";                         Pattern = "*Homescapes*" }
        @{ Label = "Playrix: Township";                           Pattern = "*Township*" }
        @{ Label = "Gameloft: Disney Magic Kingdoms";             Pattern = "A278AB0D.DisneyMagicKingdoms*" }

        # Third-Party Social & Streaming Media (Granular - Publisher-Anchored)
        @{ Label = "TikTok";                                      Pattern = "BytedancePte.Ltd.TikTok*" }
        @{ Label = "Meta: Instagram";                             Pattern = "Facebook.Instagram*" }
        @{ Label = "Meta: Facebook";                              Pattern = "Facebook.Facebook*" }
        @{ Label = "Twitter / X";                                 Pattern = "9E2F88E3.Twitter*" }
        @{ Label = "LinkedIn";                                    Pattern = "7EE7776C.LinkedInforWindows*|Microsoft.LinkedIn*" }
        @{ Label = "Disney+ Streaming";                           Pattern = "Disney.37853FC22B2CE*" }
        @{ Label = "Netflix";                                     Pattern = "4DF9E0F8.Netflix*" }
        @{ Label = "Spotify Music";                               Pattern = "SpotifyAB.SpotifyMusic*" }
        @{ Label = "Amazon (Prime Video / Shopping / Appstore)";  Pattern = "AmazonVideo.PrimeVideo*|Amazon.com.Amazon*|AmazonMobileLLC.AmazonAppstore*|AmazonMobileLLC.AmazonMusic*" }

        # OEM Software & Trialware Suites (Granular)
        @{ Label = "McAfee Security (Store Companion / Stub)";    Pattern = "5A894077.McAfee*|McAfeeWPSSubscription*|McAfee.*" }
        @{ Label = "Norton Security (Store Companion / Stub)";    Pattern = "SymantecCorporation.Norton*|NortonLifeLock.*|Norton.*" }
        @{ Label = "Lenovo OEM Bloatware & Onboarding Stubs";     Pattern = "E0469640.LenovoSmartCommunication*|*LenovoID*|*LenovoWelcome*|*LenovoFirstRunExperience*|*LenovoNow*|*LenovoAppExplorer*" }
        @{ Label = "Lenovo Vantage (Consumer - Battery/Thermal)"; Pattern = "E046963F.LenovoCompanion*"; OptIn = $true }
        @{ Label = "Dell SupportAssist & OEM Promo Stubs";        Pattern = "DellInc.PartnerPromo*|DellInc.DellCustomerConnect*|DellInc.DellDigitalDelivery*|DellInc.DellSupportAssistforPCs*|Dell.SupportAssistforPCs*|DellInc.DellProductRegistration*|DellInc.DellCinemaGuide*|DellInc.DellHelpSupport*|ScreenovateTechnologies.DellMobileConnect*" }
        @{ Label = "My Dell Hub (Consumer - Battery/Audio)";      Pattern = "DellInc.MyDell*"; OptIn = $true }
        @{ Label = "HP Support Assistant & OEM Stubs";            Pattern = "*HPSupportAssistant*|*HPJumpStarts*|*HPSystemInformation*|AD2F1837.HPPrivacySettings*|AD2F1837.HPQuickDrop*|AD2F1837.HPWelcome*|AD2F1837.HPDocumentation*|AD2F1837.HPDesktopSupportUtilities*|AD2F1837.HPPCHardwareDiagnosticsWindows*|AD2F1837.HPEasyClean*|AD2F1837.HPWorkWell*|AD2F1837.HPInc.EnergyStar*|AD2F1837.HPRegistration*|AD2F1837.HPConnected*|AD2F1837.HPNotifications*" }
    )

    $protectedRegex = Get-UltixProtectedAppxRegex

    $installedAppx = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.IsFramework -eq $false -and $_.NonRemovable -eq $false -and $_.Name -notmatch $protectedRegex })
    if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }

    $provAppx = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -notmatch $protectedRegex })
    if ($null -ne $UltixSync) { $UltixSync.Progress = 40 }

    # Query Recall Optional Feature and AI Data Analysis Policy state
    $recallFeature = Get-WindowsOptionalFeature -Online -FeatureName "Recall" -ErrorAction SilentlyContinue
    $isRecallFeatEnabled = ($null -ne $recallFeature -and ($recallFeature.State -eq 'Enabled' -or $recallFeature.State -eq 'EnablePending'))

    $aiPolPathLM = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI"
    $aiPolPathCU = "HKCU:\Software\Policies\Microsoft\Windows\WindowsAI"
    $aiPropsLM   = Get-ItemProperty -LiteralPath $aiPolPathLM -Name "DisableAIDataAnalysis", "TurnOffSavingSnapshots" -ErrorAction SilentlyContinue
    $aiPropsCU   = Get-ItemProperty -LiteralPath $aiPolPathCU -Name "DisableAIDataAnalysis", "TurnOffSavingSnapshots" -ErrorAction SilentlyContinue
    $isRecallPolicyLocked = (
        $null -ne $aiPropsLM -and $aiPropsLM.DisableAIDataAnalysis -eq 1 -and $aiPropsLM.TurnOffSavingSnapshots -eq 1 -and
        $null -ne $aiPropsCU -and $aiPropsCU.DisableAIDataAnalysis -eq 1 -and $aiPropsCU.TurnOffSavingSnapshots -eq 1
    )

    $seenInstalled = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $seenProv      = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $results       = [System.Collections.Generic.List[PSCustomObject]]::new()

    $totalEntries = $appCatalog.Count
    $entryIdx     = 0

    foreach ($entry in $appCatalog) {
        $entryIdx++
        if ($null -ne $UltixSync) {
            $UltixSync.Progress = 40 + [int](($entryIdx / $totalEntries) * 60)
        }

        $patterns = $entry.Pattern -split '\|'

        $foundInstalled = [System.Collections.Generic.List[object]]::new()
        foreach ($pkg in $installedAppx) {
            if ($seenInstalled.Contains($pkg.PackageFullName)) { continue }
            foreach ($pat in $patterns) {
                if ($pkg.Name -like $pat) {
                    $foundInstalled.Add($pkg)
                    [void]$seenInstalled.Add($pkg.PackageFullName)
                    break
                }
            }
        }

        $foundProv = [System.Collections.Generic.List[object]]::new()
        foreach ($prov in $provAppx) {
            if ($seenProv.Contains($prov.PackageName)) { continue }
            foreach ($pat in $patterns) {
                if ($prov.DisplayName -like $pat) {
                    $foundProv.Add($prov)
                    [void]$seenProv.Add($prov.PackageName)
                    break
                }
            }
        }

        $installLocations = @($foundInstalled | ForEach-Object { $_.InstallLocation } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $totalBytes       = if ($installLocations.Count -gt 0) { Get-UltixFastSize -TargetPaths $installLocations } else { 0 }
        $totalSizeMB      = if ($totalBytes -gt 0) { $totalBytes / 1MB } else { 0 }

        if ($entry.IsRecall) {
            $isDetected = $isRecallFeatEnabled -or (-not $isRecallPolicyLocked) -or ($foundInstalled.Count -gt 0) -or ($foundProv.Count -gt 0)
            $sizeLabel  = ""
            if ($isDetected) {
                if ($isRecallFeatEnabled) {
                    $sizeLabel = " [ OptionalFeature: Enabled ]"
                } elseif (-not $isRecallPolicyLocked) {
                    $sizeLabel = " [ AI Policy: Unlocked ]"
                } elseif ($totalSizeMB -ge 0.5) {
                    $sizeLabel = " [ $([math]::Round($totalSizeMB, 1)) MB ]"
                } else {
                    $sizeLabel = " [ Active Trace ]"
                }
            }

            $results.Add([PSCustomObject]@{
                UIDisplayName = "$($entry.Label)$sizeLabel"
                IsDetected    = $isDetected
                ActionData    = @{
                    IsRecall      = $true
                    RecallFeature = $isRecallFeatEnabled
                    Installed     = @($foundInstalled)
                    Provisioned   = @($foundProv)
                }
            })
            continue
        }

        $isDetected = ($foundInstalled.Count -gt 0) -or ($foundProv.Count -gt 0)

        $sizeLabel = ""
        if ($isDetected) {
            if ($totalSizeMB -ge 0.5) {
                $sizeLabel = " [ $([math]::Round($totalSizeMB, 1)) MB ]"
            } elseif ($foundInstalled.Count -gt 0) {
                $sizeLabel = " [ Installed Stub ]"
            } elseif ($foundProv.Count -gt 0) {
                $sizeLabel = " [ Provisioned Image ]"
            }
        }

        $results.Add([PSCustomObject]@{
            UIDisplayName = "$($entry.Label)$sizeLabel"
            IsDetected    = $isDetected
            OptIn         = [bool]$entry.OptIn
            ActionData    = @{
                IsRecall    = $false
                OptIn       = [bool]$entry.OptIn
                Installed   = @($foundInstalled)
                Provisioned = @($foundProv)
            }
        })
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

function Get-CapabilityStubState {
    Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
    if ($null -ne $UltixSync) { $UltixSync.Progress = 20 }

    $nicFodStatus = Get-UltixInboxNicFodStatus
    # Never expose servicing/core OS/security/runtime/metadata packages even if their name contains "Stub"
    $protectedCbsStubRegex = '(?i)(FodMetadata|DirectX|Sense|Defender|Kernel|LA57|ShellComponents|UserExperience-Desktop|Client-Desktop|CoreSystem|NetFx|LanguageFeatures-Basic|LanguagePack|WinRE|Servicing|Rollup|Foundation|Edition|Package_for_|HyperV|Containers|VBSCRIPT)'
    # Verified legacy/deprecated FOD stub families safe to pre-check; any other stub stays OptIn for manual review
    $safeKnownStubRegex    = '(?i)(WordPad|StepsRecorder|QuickAssist|Fax|MediaPlayer|MathRecognizer|OneSync|XPS|InternetExplorer|Wallpapers|Hello-Face|PowerShell-ISE|WMIC)'

    $cbsStubs = @(Get-WindowsPackage -Online -ErrorAction SilentlyContinue | Where-Object {
        $_.PackageState -eq "Installed" -and
        $_.PackageName -match "(?i)stub" -and
        $_.ReleaseType -in @("OnDemand Pack", "Feature Pack") -and
        $_.PackageName -notmatch $protectedCbsStubRegex
    })
    if ($null -ne $UltixSync) { $UltixSync.Progress = 80 }

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($stub in $cbsStubs) {
        if ($nicFodStatus.InboxEthActive  -and $stub.PackageName -match '(?i)Ethernet')      { continue }
        if ($nicFodStatus.InboxWifiActive -and $stub.PackageName -match '(?i)Wifi|WLAN')     { continue }

        $cleanName   = ($stub.PackageName -split '~')[0]
        $relType     = if (-not [string]::IsNullOrWhiteSpace($stub.ReleaseType)) { [string]$stub.ReleaseType } else { "CBS" }
        $isKnownSafe = ($cleanName -match $safeKnownStubRegex)
        $dispSuffix  = if ($isKnownSafe) { "" } else { " (Unverified - review before purge)" }

        $results.Add([PSCustomObject]@{
            UIDisplayName = "CBS Stub [$relType]: $cleanName$dispSuffix"
            IsDetected    = $true
            OptIn         = (-not $isKnownSafe)
            ActionData    = $stub.PackageName
        })
    }
    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

# ------------------------------------------
# Z2: BLOATWARE & APPS ENGINE (ASYNC RUNSPACE EXECUTORS)
# ------------------------------------------
function Invoke-RemoveOneDrive {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No OneDrive components selected. Aborting."; return }

    Write-GUI " -> Engaging asynchronous OneDrive amputation engine (Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
        param([array]$Items)
        $total   = $Items.Count
        $current = 0

        function Remove-UltixOneDriveDirectory {
            param([string]$TargetDir)
            if ([string]::IsNullOrWhiteSpace($TargetDir) -or -not (Test-Path -LiteralPath $TargetDir)) { return $true }

            Grant-UltixDirectoryAdminAccess -TargetPath $TargetDir -Module "Z2_Bloatware"

            # Evacuate memory-mapped shell extensions & binaries (e.g., FileSyncShell64.dll locked by explorer.exe)
            $binFiles = @(Get-ChildItem -LiteralPath $TargetDir -Include "*.dll", "*.exe" -Recurse -File -Force -ErrorAction SilentlyContinue)
            foreach ($bin in $binFiles) {
                $binPath = $bin.FullName
                $binName = $bin.Name
                if ([string]::IsNullOrWhiteSpace($binPath)) { continue }
                try {
                    $bin.Attributes = 'Normal'
                    Remove-Item -LiteralPath $binPath -Force -ErrorAction Stop
                } catch {
                    $trashPath = Join-Path -Path $env:TEMP -ChildPath "WinUltix_Locked_${binName}_$([guid]::NewGuid().ToString('N')).tmp"
                    Move-Item -LiteralPath $binPath -Destination $trashPath -Force -ErrorAction SilentlyContinue
                }
            }

            Get-ChildItem -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
                try { $_.Attributes = 'Normal' } catch {}
            }
            Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$TargetDir' -Recurse -Force" -Module "Z2_Bloatware"
            Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue

            if (-not (Test-Path -LiteralPath $TargetDir)) {
                Write-UltixExpertResult -OutputText "Removed OneDrive directory: $TargetDir" -ExitCode 0 -Module "Z2_Bloatware"
                return $true
            }

            Write-UltixExpertResult -OutputText "Directory still locked: $TargetDir -> refreshing Explorer" -ExitCode 1 -Module "Z2_Bloatware"
            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [*] Releasing Shell Extension lock via Explorer refresh...") }
            [void](Stop-UltixProcess -Name @("explorer") -Module "Z2_Bloatware")
            Start-Sleep -Milliseconds 600

            Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$TargetDir' -Recurse -Force" -Module "Z2_Bloatware"
            Remove-Item -LiteralPath $TargetDir -Recurse -Force -ErrorAction SilentlyContinue
            $removedAfterRetry = (-not (Test-Path -LiteralPath $TargetDir))
            if ($removedAfterRetry) {
                Write-UltixExpertResult -OutputText "Removed OneDrive directory: $TargetDir" -ExitCode 0 -Module "Z2_Bloatware"
            } else {
                Write-UltixExpertResult -OutputText "Directory still present (locked): $TargetDir" -ExitCode 1 -Module "Z2_Bloatware"
            }

            Restart-UltixExplorerSafe -Module "Z2_Bloatware"
            return $removedAfterRetry
        }

        # Pre-kill all OneDrive and companion processes holding file/registry handles
        if ((Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware") -gt 0) {
            Start-Sleep -Milliseconds 600
        }

        $userProfiles = @(Get-UltixUserProfiles)
        $currentSid   = ""
        $winId        = $null
        try {
            $winId = [System.Security.Principal.WindowsIdentity]::GetCurrent()
            if ($null -ne $winId -and $null -ne $winId.User) { $currentSid = $winId.User.Value }
        } catch {
            $currentSid = ""
        } finally {
            if ($null -ne $winId) { $winId.Dispose() }
        }

        $loadedHives        = [System.Collections.Generic.List[object]]::new()
        $hasCurrentUserHive = $false
        foreach ($prof in $userProfiles) {
            if ($prof.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($prof.HiveRoot)) {
                $loadedHives.Add($prof)
                if ($prof.HiveRoot -eq "HKCU:" -or (-not [string]::IsNullOrWhiteSpace($currentSid) -and $prof.SID -eq $currentSid)) {
                    $hasCurrentUserHive = $true
                }
            }
        }
        if (-not $hasCurrentUserHive) {
            $loadedHives.Add([PSCustomObject]@{ SID = "CurrentUser"; UserName = $env:USERNAME; LocalPath = $env:USERPROFILE; HiveRoot = "HKCU:"; IsHiveLoaded = $true })
        }

        $removedCount = 0
        $failedCount  = 0
        $skippedCount = 0
        $registryTargetsToVerify = [System.Collections.Generic.List[string]]::new()

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 90)
                $UltixSync.Logs.Enqueue(" -> Purging: $($item.UIDisplayName)")
            }

            $data = $item.ActionData
            try {
                if ($data.Type -eq "Core") {
                    $coreHadIssue = $false

                    # 1. Unregister all OneDrive scheduled tasks so they cannot respawn OneDriveSetup/Updater
                    $odTasksFound = @(Get-ScheduledTask -TaskName "*OneDrive*" -ErrorAction SilentlyContinue)
                    if ($odTasksFound.Count -gt 0) {
                        Write-UltixExpertCommand -CommandText "Get-ScheduledTask -TaskName '*OneDrive*' | Unregister-ScheduledTask -Confirm:`$false" -Module "Z2_Bloatware"
                        $unregOk   = 0
                        $unregFail = 0
                        foreach ($odTask in $odTasksFound) {
                            try {
                                Stop-ScheduledTask -InputObject $odTask -ErrorAction SilentlyContinue | Out-Null
                                Unregister-ScheduledTask -InputObject $odTask -Confirm:$false -ErrorAction Stop
                                $unregOk++
                            } catch {
                                $unregFail++
                                $coreHadIssue = $true
                                if ($null -ne $UltixSync) {
                                    $UltixSync.Logs.Enqueue("    [!] Failed to unregister OneDrive task '$($odTask.TaskName)': $($_.Exception.Message)")
                                }
                            }
                        }
                        $taskExit = if ($unregFail -eq 0) { 0 } else { 1 }
                        Write-UltixExpertResult -OutputText "Unregistered $unregOk/$($odTasksFound.Count) OneDrive task(s)$(if($unregFail -gt 0){" | Failed: $unregFail"})" -ExitCode $taskExit -Module "Z2_Bloatware"
                    }

                    # 2. Check if any actual OneDrive installation binary exists before invoking OneDriveSetup.exe
                    # (Running OneDriveSetup.exe when already uninstalled needlessly recreates HKCU\...\OneDrive\Accounts!)
                    $installDirs = [System.Collections.Generic.List[string]]::new()
                    foreach ($d in @("$env:ProgramFiles\Microsoft OneDrive", "${env:ProgramFiles(x86)}\Microsoft OneDrive", "$env:LOCALAPPDATA\Microsoft\OneDrive")) {
                        if (-not [string]::IsNullOrWhiteSpace($d)) { $installDirs.Add($d) }
                    }
                    foreach ($prof in $userProfiles) {
                        if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
                            $installDirs.Add((Join-Path -Path $prof.LocalPath -ChildPath "AppData\Local\Microsoft\OneDrive"))
                        }
                    }

                    $activeExeFound = $false
                    foreach ($dir in ($installDirs | Select-Object -Unique)) {
                        if ([System.IO.File]::Exists((Join-Path $dir "OneDrive.exe"))) {
                            $activeExeFound = $true
                            break
                        }
                    }

                    if ($activeExeFound) {
                        $setupCandidates = [System.Collections.Generic.List[string]]::new()
                        foreach ($dir in ($installDirs | Select-Object -Unique)) {
                            if ([System.IO.Directory]::Exists($dir)) {
                                Get-ChildItem -LiteralPath $dir -Filter "OneDriveSetup.exe" -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
                                    $setupCandidates.Add($_.FullName)
                                }
                            }
                        }
                        $setupCandidates.Add("$env:SystemRoot\SysWOW64\OneDriveSetup.exe")
                        $setupCandidates.Add("$env:SystemRoot\System32\OneDriveSetup.exe")

                        foreach ($setupExe in ($setupCandidates | Select-Object -Unique)) {
                            if ([System.IO.File]::Exists($setupExe)) {
                                [void](Invoke-UltixExe -FilePath $setupExe -Arguments @("/uninstall") -Module "Z2_Bloatware")
                                [void](Invoke-UltixExe -FilePath $setupExe -Arguments @("/uninstall", "/allusers") -Module "Z2_Bloatware")
                                break
                            }
                        }

                        # Wait for any detached child OneDriveSetup.exe processes to finish writing teardown keys, then kill
                        $childProcs = @(Get-Process -Name "OneDriveSetup", "OneDrive", "OneDriveStandaloneUpdater", "FileCoAuth" -ErrorAction SilentlyContinue)
                        if ($childProcs.Count -gt 0) {
                            try {
                                $childProcs | Wait-Process -Timeout 8 -ErrorAction SilentlyContinue
                            } finally {
                                foreach ($cp in $childProcs) { if ($null -ne $cp) { $cp.Dispose() } }
                            }
                            [void](Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware")
                        }
                        Start-Sleep -Milliseconds 500
                    }

                    # 3. Physically eradicate remaining OneDrive.exe binaries across Program Files & user profiles
                    foreach ($dir in ($installDirs | Select-Object -Unique)) {
                        $needsCoreDirRemoval = $false
                        if ($dir -like "$env:ProgramFiles*" -or $dir -like "${env:ProgramFiles(x86)}*") {
                            $needsCoreDirRemoval = (Test-Path -LiteralPath $dir)
                        } elseif ([System.IO.File]::Exists((Join-Path $dir "OneDrive.exe"))) {
                            $needsCoreDirRemoval = $true
                        }

                        if ($needsCoreDirRemoval) {
                            if (-not (Remove-UltixOneDriveDirectory -TargetDir $dir)) {
                                $coreHadIssue = $true
                                Set-UltixRebootRequired -Reason "OneDrive Cleanup"
                                if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Folder partially locked (reboot required): $dir") }
                            }
                        }
                    }

                    # 4. Neutralize Run keys across HKLM and all deduplicated loaded user hives (including WOW6432Node)
                    $runTargets = [System.Collections.Generic.List[string]]::new()
                    $runTargets.Add("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run")
                    $runTargets.Add("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")

                    $nsRoots = [System.Collections.Generic.List[string]]::new()

                    foreach ($prof in $loadedHives) {
                        $runTargets.Add("$($prof.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Run")
                        $runTargets.Add("$($prof.HiveRoot)\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run")
                        $nsRoots.Add("$($prof.HiveRoot)\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace")
                    }

                    foreach ($rPath in ($runTargets | Select-Object -Unique)) {
                        if (Test-Path -LiteralPath $rPath) {
                            $rKey = Get-Item -LiteralPath $rPath -ErrorAction SilentlyContinue
                            if ($null -ne $rKey) {
                                try {
                                    foreach ($valName in $rKey.Property) {
                                        if ($valName -like "OneDrive*") {
                                            Remove-UltixRegItem -Path $rPath -Name $valName -IgnoreMissing -Module "Z2_Bloatware"
                                        }
                                    }
                                } finally {
                                    $rKey.Dispose()
                                }
                            }
                        }
                    }

                    # 5. Sweep residual Explorer\Desktop\NameSpace OneDrive CLSIDs across all deduplicated loaded hives
                    $knownNsGuids = @("{018D5C66-4533-4307-9B53-224DE2ED1FE6}", "{04271989-C4D2-430F-9D0E-2A48B44B1A5C}")
                    foreach ($nsPath in ($nsRoots | Select-Object -Unique)) {
                        if (Test-Path -LiteralPath $nsPath) {
                            foreach ($sub in (Get-ChildItem -LiteralPath $nsPath -ErrorAction SilentlyContinue)) {
                                $shouldRemove = $false
                                $cName = ""
                                try {
                                    $cName  = $sub.PSChildName
                                    $defVal = [string]$sub.GetValue("", "")
                                    if ($cName -in $knownNsGuids -or $defVal -match '(?i)OneDrive') {
                                        $shouldRemove = $true
                                    }
                                } catch {
                                } finally {
                                    $sub.Dispose()
                                }
                                if ($shouldRemove -and -not [string]::IsNullOrWhiteSpace($cName)) {
                                    Remove-UltixRegItem -Path "$nsPath\$cName" -IgnoreMissing -Module "Z2_Bloatware"
                                }
                            }
                        }
                    }

                    if ($coreHadIssue) {
                        $failedCount++
                    } else {
                        $removedCount++
                    }
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [+] Core installation payloads, tasks & multi-profile Run/NameSpace hooks neutralized (SystemRoot stub preserved for SFC).")
                    }
                }
                elseif ($data.Type -eq "Registry") {
                    $registryTargetsToVerify.Add([string]$data.Path)
                    if (Test-Path -LiteralPath $data.Path) {
                        Remove-UltixRegItem -Path $data.Path -Module "Z2_Bloatware"
                        $removedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Registry key removed: $($data.Path)") }
                    } else {
                        $skippedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [SKIPPED] Already absent: $($data.Path)") }
                    }
                }
                elseif ($data.Type -eq "Folder") {
                    $targetDir = $data.Path
                    if (-not [string]::IsNullOrWhiteSpace($targetDir) -and (Test-Path -LiteralPath $targetDir)) {
                        if (Remove-UltixOneDriveDirectory -TargetDir $targetDir) {
                            $removedCount++
                            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Folder eradicated: $targetDir") }
                        } else {
                            $failedCount++
                            Set-UltixRebootRequired -Reason "OneDrive Cleanup"
                            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Folder partially locked (reboot required): $targetDir") }
                        }
                    } else {
                        $skippedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [SKIPPED] Already absent: $targetDir") }
                    }
                } else {
                    $skippedCount++
                }
            } catch {
                $failedCount++
                if ($null -ne $UltixSync) {
                    $UltixSync.Logs.Enqueue("    [!] Error purging $($item.UIDisplayName): $($_.Exception.Message)")
                }
            }
        }

        # Final post-kill sweep: ensure any OneDriveSetup teardown thread that exited late cannot leave recreated Accounts keys
        [void](Stop-UltixProcess -Name @("OneDrive", "OneDriveSetup", "OneDriveStandaloneUpdater", "FileCoAuth") -Module "Z2_Bloatware")
        foreach ($regPath in ($registryTargetsToVerify | Select-Object -Unique)) {
            if (-not [string]::IsNullOrWhiteSpace($regPath)) {
                try {
                    Remove-UltixRegItem -Path $regPath -IgnoreMissing -Module "Z2_Bloatware"
                } catch {
                    $failedCount++
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [!] Post-sweep failed for ${regPath}: $($_.Exception.Message)")
                    }
                }
            }
        }
        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }

        return [PSCustomObject]@{
            UltixZ2Result = $true
            Removed       = $removedCount
            Failed        = $failedCount
            Skipped       = $skippedCount
        }
    } -OnComplete {
        param($resOut)
        Update-Progress 0
        $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
        if ($null -ne $stat) {
            $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
            Write-GUI " -> ${prefix}OneDrive cleanup finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
        } else {
            Write-GUI " -> [!] OneDrive cleanup finished (status summary unavailable).`n"
        }
    }
}

function Invoke-RemoveCapabilities {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No items selected. Operation aborted."; return }

    Write-GUI " -> Removing selected Windows Capabilities (CBS Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
        param([array]$Items)
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
        $total        = $Items.Count
        $current      = 0
        $removedCount = 0
        $failedCount  = 0
        $skippedCount = 0

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Removing Capability: $($item.UIDisplayName)")
            }
            $caps = @($item.ActionData | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace($_.Name) })
            if ($caps.Count -eq 0) {
                $skippedCount++
                if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [SKIPPED] Already absent / not installed.") }
                continue
            }
            foreach ($cap in $caps) {
                $capRes = Remove-UltixCapabilitySafe -Name $cap.Name -Module "Z2_Bloatware"
                if ($capRes.Status -eq "Removed") {
                    $removedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Removed FOD: $($cap.Name)") }
                } else {
                    $failedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to remove $($cap.Name): $($capRes.ErrorMessage)") }
                }
            }
        }

        return [PSCustomObject]@{
            UltixZ2Result = $true
            Removed       = $removedCount
            Failed        = $failedCount
            Skipped       = $skippedCount
        }
    } -OnComplete {
        param($resOut)
        Update-Progress 0
        $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
        if ($null -ne $stat) {
            $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
            Write-GUI " -> ${prefix}System features (FOD) removal finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
        } else {
            Write-GUI " -> [!] System features (FOD) removal finished (status summary unavailable).`n"
        }
    }
}

function Invoke-GarbageCollector {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> System clean or operation aborted."; return }

    Write-GUI " -> Running Appx Garbage Collector (Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
        param([array]$Items)
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
        # Process Provisioned base packages before Frameworks to avoid leaving broken DISM stubs
        $orderedItems = @($Items | Sort-Object @{ Expression = { if ($_.ActionData.Type -eq "Provisioned") { 0 } else { 1 } } })
        $total        = $orderedItems.Count
        $current      = 0
        $removedCount = 0
        $failedCount  = 0
        $skippedCount = 0

        foreach ($item in $orderedItems) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Cleaning: $($item.UIDisplayName)")
            }
            if ($item.ActionData.Type -eq "Provisioned") {
                $provRes = Remove-UltixProvisionedAppxSafe -PackageName $item.ActionData.Target -DisplayName $item.ActionData.Target -Module "Z2_Bloatware"
                if ($provRes.Status -eq "Removed") {
                    $removedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [OK] Deprovisioned orphaned base: $($item.ActionData.Target)") }
                } elseif ($provRes.Status -eq "StubMissing") {
                    if ($provRes.LockApplied) { $skippedCount++ } else { $failedCount++ }
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($item.ActionData.Target) (0x80070002/03) - enforcing Deprovisioned lock.") }
                } else {
                    $failedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Error removing $($item.UIDisplayName): $($provRes.ErrorMessage)") }
                }
            } elseif ($item.ActionData.Type -eq "Framework") {
                $appRes = Remove-UltixInstalledAppxSafe -PackageFullName $item.ActionData.Target -DisplayName $item.ActionData.Target -Module "Z2_Bloatware"
                if ($appRes.Status -eq "Removed") {
                    $removedCount++
                    if ($null -ne $UltixSync) {
                        if ($appRes.UsedFallback) {
                            $UltixSync.Logs.Enqueue("    [!] Removed orphaned framework (CurrentUser only - AllUsers failed): $($item.ActionData.Target)")
                        } else {
                            $UltixSync.Logs.Enqueue("    [OK] Removed orphaned framework: $($item.ActionData.Target)")
                        }
                    }
                } else {
                    $failedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Error removing $($item.UIDisplayName): $($appRes.ErrorMessage)") }
                }
            } else {
                $skippedCount++
            }
        }

        return [PSCustomObject]@{
            UltixZ2Result = $true
            Removed       = $removedCount
            Failed        = $failedCount
            Skipped       = $skippedCount
        }
    } -OnComplete {
        param($resOut)
        Update-Progress 0
        $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
        if ($null -ne $stat) {
            $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
            Write-GUI " -> ${prefix}Appx Garbage Collector finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
        } else {
            Write-GUI " -> [!] Appx Garbage Collector finished (status summary unavailable).`n"
        }
    }
}

function Invoke-RemoveBloatware {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No items selected. Operation aborted."; return }

    Write-GUI " -> Engaging Aggressive Bloatware & AI Removal (Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
        param([array]$Items)
        $total   = $Items.Count
        $current = 0

        # Terminate only processes belonging to user-selected targets (never kill WinStore.App or unselected apps)
        $procsToKill = [System.Collections.Generic.List[string]]::new()
        foreach ($sel in $Items) {
            if ($sel.UIDisplayName -match '(?i)Widgets')          { $procsToKill.Add("Widgets"); $procsToKill.Add("WidgetService") }
            if ($sel.UIDisplayName -match '(?i)Copilot|Recall')   { $procsToKill.Add("Copilot"); $procsToKill.Add("aixhost") }
            if ($sel.UIDisplayName -match '(?i)Teams')            { $procsToKill.Add("msteams") }
            if ($sel.UIDisplayName -match '(?i)New Outlook')      { $procsToKill.Add("olk") }
            if ($sel.UIDisplayName -match '(?i)Xbox Game Bar')    { $procsToKill.Add("GameBar") }
        }
        if ($procsToKill.Count -gt 0) {
            [void](Stop-UltixProcess -Name @($procsToKill | Select-Object -Unique) -Module "Z2_Bloatware")
        }
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"

        # Query online DISM image ONCE before the loop and track provisioned state via HashSet
        $provisionedSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
            if (-not [string]::IsNullOrWhiteSpace($p.PackageName)) {
                [void]$provisionedSet.Add($p.PackageName)
            }
        }

        $currentSid = ""
        $winId      = $null
        try {
            $winId = [System.Security.Principal.WindowsIdentity]::GetCurrent()
            if ($null -ne $winId -and $null -ne $winId.User) { $currentSid = $winId.User.Value }
        } catch {
            $currentSid = ""
        } finally {
            if ($null -ne $winId) { $winId.Dispose() }
        }

        $loadedHives        = [System.Collections.Generic.List[object]]::new()
        $hasCurrentUserHive = $false
        foreach ($prof in @(Get-UltixUserProfiles)) {
            if ($prof.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($prof.HiveRoot)) {
                $loadedHives.Add($prof)
                if ($prof.HiveRoot -eq "HKCU:" -or (-not [string]::IsNullOrWhiteSpace($currentSid) -and $prof.SID -eq $currentSid)) {
                    $hasCurrentUserHive = $true
                }
            }
        }
        if (-not $hasCurrentUserHive) {
            $loadedHives.Add([PSCustomObject]@{ SID = "CurrentUser"; UserName = $env:USERNAME; LocalPath = $env:USERPROFILE; HiveRoot = "HKCU:"; IsHiveLoaded = $true })
        }

        $removedCount = 0
        $failedCount  = 0
        $skippedCount = 0

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Purging: $($item.UIDisplayName)")
            }

            $isRecallItem  = ($item.ActionData.IsRecall -eq $true -or $item.UIDisplayName -match "(?i)Recall")
            $isCopilotItem = ($item.UIDisplayName -match "(?i)Copilot")
            $provList      = @($item.ActionData.Provisioned)
            $instList      = @($item.ActionData.Installed)

            # Handle Windows Recall & AI Data Analysis (24H2/25H2/26H2) across HKLM and deduplicated loaded user hives
            if ($isRecallItem) {
                if ($null -ne $UltixSync) {
                    $UltixSync.Logs.Enqueue("    [*] Enforcing DisableAIDataAnalysis & TurnOffSavingSnapshots GPO locks...")
                }
                $aiPolicies = [System.Collections.Generic.List[string]]::new()
                $aiPolicies.Add("HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI")
                foreach ($h in $loadedHives) {
                    $aiPolicies.Add("$($h.HiveRoot)\Software\Policies\Microsoft\Windows\WindowsAI")
                }

                $recallPolFailed = $false
                foreach ($pol in ($aiPolicies | Select-Object -Unique)) {
                    try {
                        Set-UltixRegValue -Path $pol -Name "DisableAIDataAnalysis" -Value 1 -Type DWord -Module "Z2_Bloatware"
                        Set-UltixRegValue -Path $pol -Name "TurnOffSavingSnapshots" -Value 1 -Type DWord -Module "Z2_Bloatware"
                    } catch {
                        $recallPolFailed = $true
                        $failedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to enforce Recall AI policy at ${pol}: $($_.Exception.Message)") }
                    }
                }

                if ($item.ActionData.RecallFeature -eq $true) {
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [*] Stripping Windows Recall Optional Feature payload via CBS...")
                    }
                    try {
                        Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -Remove -NoRestart" -Module "Z2_Bloatware"
                        $recallRes = Disable-WindowsOptionalFeature -Online -FeatureName "Recall" -Remove -NoRestart -ErrorAction Stop
                        Write-UltixExpertResult -OutputText "Recall feature disabled and payload removed" -ExitCode 0 -Module "Z2_Bloatware"
                        $removedCount++
                        if ($null -ne $recallRes -and $recallRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $recallRes.RestartNeeded) {
                            Set-UltixRebootRequired -Reason "Recall Feature"
                        }
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Windows Recall feature disabled and payload removed.") }
                    } catch {
                        Write-UltixExpertResult -OutputText "Remove payload failed ($($_.Exception.Message)) -> retrying without -Remove" -ExitCode 1 -Module "Z2_Bloatware"
                        try {
                            Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart" -Module "Z2_Bloatware"
                            $recallRes = Disable-WindowsOptionalFeature -Online -FeatureName "Recall" -NoRestart -ErrorAction Stop
                            Write-UltixExpertResult -OutputText "Recall feature disabled" -ExitCode 0 -Module "Z2_Bloatware"
                            $removedCount++
                            if ($null -ne $recallRes -and $recallRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $recallRes.RestartNeeded) {
                                Set-UltixRebootRequired -Reason "Recall Feature"
                            }
                            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Windows Recall feature disabled.") }
                        } catch {
                            $failedCount++
                            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
                            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] CBS Recall feature modification skipped: $($_.Exception.Message)") }
                        }
                    }
                } elseif (-not $recallPolFailed -and $provList.Count -eq 0 -and $instList.Count -eq 0) {
                    $removedCount++
                }
            }

            # Handle Copilot GPO constraints across HKLM and deduplicated loaded user hives
            if ($isCopilotItem) {
                if ($null -ne $UltixSync) {
                    $UltixSync.Logs.Enqueue("    [*] Applying local policy constraints for Windows Copilot...")
                }
                $policies = [System.Collections.Generic.List[string]]::new()
                $policies.Add("HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot")
                foreach ($h in $loadedHives) {
                    $policies.Add("$($h.HiveRoot)\Software\Policies\Microsoft\Windows\WindowsCopilot")
                }

                $copilotPolFailed = $false
                foreach ($pol in ($policies | Select-Object -Unique)) {
                    try {
                        Set-UltixRegValue -Path $pol -Name "TurnOffWindowsCopilot" -Value 1 -Type DWord -Module "Z2_Bloatware"
                    } catch {
                        $copilotPolFailed = $true
                        $failedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Failed to enforce Copilot policy at ${pol}: $($_.Exception.Message)") }
                    }
                }
                if (-not $copilotPolFailed -and $provList.Count -eq 0 -and $instList.Count -eq 0) {
                    $removedCount++
                }
            }

            if (-not $isRecallItem -and -not $isCopilotItem -and $provList.Count -eq 0 -and $instList.Count -eq 0) {
                $skippedCount++
                if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [SKIPPED] Already removed / not installed.") }
                continue
            }

            # 1. Process Provisioned Packages FIRST (must run before Remove-AppxPackage -AllUsers so DISM reads intact staged manifests)
            foreach ($prov in $provList) {
                if (-not $provisionedSet.Contains($prov.PackageName)) {
                    $skippedCount++
                    continue
                }

                $provRes = Remove-UltixProvisionedAppxSafe -PackageName $prov.PackageName -DisplayName $prov.DisplayName -Module "Z2_Bloatware"
                [void]$provisionedSet.Remove($prov.PackageName)

                if ($provRes.Status -eq "Removed") {
                    $removedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [+] Deprovisioned base image: $($prov.DisplayName)") }
                } elseif ($provRes.Status -eq "StubMissing") {
                    if ($provRes.LockApplied) { $skippedCount++ } else { $failedCount++ }
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($prov.DisplayName) (0x80070002/03) - enforcing Deprovisioned lock.") }
                } else {
                    $failedCount++
                    if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [-] Error deprovisioning $($prov.DisplayName): $($provRes.ErrorMessage)") }
                }
            }

            # 2. Process Installed Packages SECOND (AllUsers + explicit CurrentUser fallback)
            foreach ($pkg in $instList) {
                $appRes = Remove-UltixInstalledAppxSafe -PackageFullName $pkg.PackageFullName -DisplayName $pkg.Name -PackageFamilyName $pkg.PackageFamilyName -Module "Z2_Bloatware"
                if ($appRes.Status -eq "Removed") {
                    $removedCount++
                    if ($null -ne $UltixSync) {
                        if ($appRes.UsedFallback) {
                            $UltixSync.Logs.Enqueue("    [!] Removed Appx (CurrentUser only - AllUsers failed): $($pkg.Name)")
                        } else {
                            $UltixSync.Logs.Enqueue("    [+] Removed Appx: $($pkg.Name)")
                        }
                    }
                } else {
                    if ($pkg.Name -match "(?i)Copilot|Recall") {
                        $skippedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] API uninstallation blocked for $($pkg.Name). Relying on GPO lockdown.") }
                    } else {
                        $failedCount++
                        if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [-] Error removing $($pkg.Name): $($appRes.ErrorMessage)") }
                    }
                }
            }
        }

        return [PSCustomObject]@{
            UltixZ2Result = $true
            Removed       = $removedCount
            Failed        = $failedCount
            Skipped       = $skippedCount
        }
    } -OnComplete {
        param($resOut)
        Update-Progress 0
        $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
        if ($null -ne $stat) {
            $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
            Write-GUI " -> ${prefix}Aggressive Bloatware Removal finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
        } else {
            Write-GUI " -> [!] Aggressive Bloatware Removal finished (status summary unavailable).`n"
        }
    }
}

function Invoke-RemoveCapabilityStubs {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No stubs selected. Operation aborted."; return }

    Write-GUI " -> Purging selected CBS Stubs (Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$SelectedItems) -ScriptBlock {
        param([array]$Items)
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
        $total        = $Items.Count
        $current      = 0
        $removedCount = 0
        $permCount    = 0
        $failedCount  = 0

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Purging CBS Stub: $($item.UIDisplayName)")
            }
            try {
                Write-UltixExpertCommand -CommandText "Remove-WindowsPackage -Online -PackageName '$($item.ActionData)' -NoRestart" -Module "Z2_Bloatware"
                $stubRes = Remove-WindowsPackage -Online -PackageName $item.ActionData -NoRestart -ErrorAction Stop
                Write-UltixExpertResult -OutputText "Eradicated CBS stub: $($item.ActionData)" -ExitCode 0 -Module "Z2_Bloatware"
                $removedCount++
                $needsReboot = ($null -ne $stubRes -and $stubRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $stubRes.RestartNeeded)
                if ($needsReboot) {
                    Set-UltixRebootRequired -Reason "CBS Capability Stubs"
                }
                if ($null -ne $UltixSync) {
                    $rbNote = if ($needsReboot) { " (Reboot required)" } else { "" }
                    $UltixSync.Logs.Enqueue("    [OK] Eradicated stub package: $($item.ActionData)$rbNote")
                }
            } catch {
                Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
                $isPermanent = ($_.Exception.HResult -eq -2146498523 -or $_.Exception.Message -match '(?i)0x800f0825')
                if ($isPermanent) {
                    $permCount++
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [SKIPPED] Permanent/protected CBS package (0x800f0825): $($item.ActionData)")
                    }
                } else {
                    $failedCount++
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [!] Error purging stub: $($_.Exception.Message)")
                    }
                }
            }
        }

        return [PSCustomObject]@{
            Removed   = $removedCount
            Permanent = $permCount
            Failed    = $failedCount
        }
    } -OnComplete {
        param($resOut)
        Update-Progress 0
        $stat = @($resOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("Removed").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $stat) {
            $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Permanent -gt 0) { "[SKIPPED] " } else { "" }
            Write-GUI " -> ${prefix}CBS stub purge finished: $($stat.Removed) removed, $($stat.Permanent) permanent/skipped, $($stat.Failed) failed.`n"
        } else {
            Write-GUI " -> CBS capability stub purge completed.`n"
        }
    }
}
# ------------------------------------------
# Z2: MANUAL INTERACTIVE INSPECTOR GRIDS
# ------------------------------------------
function Show-AppxGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Scanning installed Appx packages (Background Thread)..."
    Update-Progress 20

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $protectedPattern = Get-UltixProtectedAppxRegex
        
        $pkgs = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
            Where-Object { $_.NonRemovable -eq $false -and $_.Name -notmatch $protectedPattern } |
            Select-Object Name, PackageFullName, PackageFamilyName, IsFramework, Status |
            Sort-Object Name)
        return $pkgs
    } -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$pkgs = @($output | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties["PackageFullName"] -and -not [string]::IsNullOrWhiteSpace($_.PackageFullName) })
        if ($pkgs.Count -eq 0) {
            Write-GUI " -> No removable Appx packages found.`n"
            return
        }

        $cols = @(
            @{ Header = "Package Name";    Property = "Name";            Width = 310 }
            @{ Header = "Framework";       Property = "IsFramework";     Width = 90  }
            @{ Header = "Status";          Property = "Status";          Width = 95  }
            @{ Header = "PackageFullName"; Property = "PackageFullName"; Width = 350 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Installed Appx Packages" `
            -Description "Select Appx packages to remove across all accounts. Protected gaming/system runtimes are hidden." `
            -Data $pkgs -Columns $cols -PrimaryButtonText "Remove Selected Appx"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Appx removal cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
            param([array]$Selected)
            Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"

            # Map provisioned packages once so matching base-image entries are deprovisioned BEFORE Remove-AppxPackage -AllUsers
            $provByDisplay = @{}
            foreach ($p in (Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)) {
                if ([string]::IsNullOrWhiteSpace($p.DisplayName) -or [string]::IsNullOrWhiteSpace($p.PackageName)) { continue }
                $key = $p.DisplayName.ToLowerInvariant()
                if (-not $provByDisplay.ContainsKey($key)) {
                    $provByDisplay[$key] = [System.Collections.Generic.List[string]]::new()
                }
                $provByDisplay[$key].Add($p.PackageName)
            }

            $total        = $Selected.Count
            $current      = 0
            $removedCount = 0
            $failedCount  = 0
            $skippedCount = 0
            foreach ($app in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Removing Appx: $($app.Name)")

                # 1. Deprovision matching base image entry first (if present)
                $provHardFailed = $false
                $dispKey = if (-not [string]::IsNullOrWhiteSpace($app.Name)) { $app.Name.ToLowerInvariant() } else { "" }
                if (-not [string]::IsNullOrWhiteSpace($dispKey) -and $provByDisplay.ContainsKey($dispKey)) {
                    foreach ($provPkgName in $provByDisplay[$dispKey]) {
                        $provRes = Remove-UltixProvisionedAppxSafe -PackageName $provPkgName -DisplayName $app.Name -Module "Z2_Bloatware"
                        if ($provRes.Status -eq "StubMissing") {
                            $UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($app.Name) (0x80070002/03) - enforcing Deprovisioned lock.")
                        } elseif ($provRes.Status -eq "Failed") {
                            $provHardFailed = $true
                            $UltixSync.Logs.Enqueue("    [!] Error deprovisioning $($app.Name): $($provRes.ErrorMessage)")
                        }
                    }
                    $provByDisplay.Remove($dispKey)
                }

                # 2. Remove installed package across all users (with explicit CurrentUser fallback)
                $appRes = Remove-UltixInstalledAppxSafe -PackageFullName $app.PackageFullName -DisplayName $app.Name -PackageFamilyName $app.PackageFamilyName -Module "Z2_Bloatware"
                if ($appRes.Status -eq "Removed") {
                    if ($provHardFailed) {
                        $failedCount++
                        $UltixSync.Logs.Enqueue("    [!] $($app.Name) removed from user account(s), but base-image deprovisioning failed.")
                    } else {
                        $removedCount++
                        if ($appRes.UsedFallback) {
                            $UltixSync.Logs.Enqueue("    [!] $($app.Name) removed (CurrentUser only - AllUsers failed).")
                        } else {
                            $UltixSync.Logs.Enqueue("    [OK] $($app.Name) removed and deprovisioned.")
                        }
                    }
                } else {
                    $failedCount++
                    $UltixSync.Logs.Enqueue("    [!] Error removing $($app.Name): $($appRes.ErrorMessage)")
                }
            }

            return [PSCustomObject]@{
                UltixZ2Result = $true
                Removed       = $removedCount
                Failed        = $failedCount
                Skipped       = $skippedCount
            }
        } -OnComplete ({
            param($resOut)
            Update-Progress 0
            $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
            if ($null -ne $stat) {
                $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
                Write-GUI " -> ${prefix}Selected Appx removal finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
            } else {
                Write-GUI " -> [!] Selected Appx removal finished (status summary unavailable).`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}

function Show-AppxProvGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Scanning Provisioned Appx image packages (Background Thread)..."
    Update-Progress 20

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $protectedPattern = Get-UltixProtectedAppxRegex
        
        $pkgs = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -notmatch $protectedPattern } |
            Select-Object DisplayName, Version, PackageName |
            Sort-Object DisplayName)
        return $pkgs
    } -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$pkgs = @($output | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties["PackageName"] -and -not [string]::IsNullOrWhiteSpace($_.PackageName) })
        if ($pkgs.Count -eq 0) {
            Write-GUI " -> No provisioned packages found in system image.`n"
            return
        }

        $cols = @(
            @{ Header = "Display Name"; Property = "DisplayName"; Width = 340 }
            @{ Header = "Version";      Property = "Version";     Width = 140 }
            @{ Header = "Package Name"; Property = "PackageName"; Width = 365 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Provisioned Appx Image Packages" `
            -Description "Select base-image packages to deprovision so they never install for new users." `
            -Data $pkgs -Columns $cols -PrimaryButtonText "Deprovision Selected"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Deprovisioning cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
            param([array]$Selected)
            Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
            $total        = $Selected.Count
            $current      = 0
            $removedCount = 0
            $failedCount  = 0
            $skippedCount = 0
            foreach ($app in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> Deprovisioning: $($app.DisplayName)")

                $provRes = Remove-UltixProvisionedAppxSafe -PackageName $app.PackageName -DisplayName $app.DisplayName -Module "Z2_Bloatware"
                if ($provRes.Status -eq "Removed") {
                    $removedCount++
                    $UltixSync.Logs.Enqueue("    [OK] $($app.DisplayName) deprovisioned.")
                } elseif ($provRes.Status -eq "StubMissing") {
                    if ($provRes.LockApplied) { $skippedCount++ } else { $failedCount++ }
                    $UltixSync.Logs.Enqueue("    [!] DISM stub missing for $($app.DisplayName) (0x80070002/03) - enforcing Deprovisioned lock.")
                } else {
                    $failedCount++
                    $UltixSync.Logs.Enqueue("    [!] Error deprovisioning $($app.DisplayName): $($provRes.ErrorMessage)")
                }
            }

            return [PSCustomObject]@{
                UltixZ2Result = $true
                Removed       = $removedCount
                Failed        = $failedCount
                Skipped       = $skippedCount
            }
        } -OnComplete ({
            param($resOut)
            Update-Progress 0
            $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
            if ($null -ne $stat) {
                $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
                Write-GUI " -> ${prefix}Provisioned Appx removal finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
            } else {
                Write-GUI " -> [!] Provisioned Appx removal finished (status summary unavailable).`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}

function Show-CapsGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Querying installed Windows Capabilities / FOD (Background Thread)..."
    Update-Progress 25

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
        $nicFodStatus = Get-UltixInboxNicFodStatus
        # Lock core kernel, shell UX, DirectX DB, Defender MDE sensor (24H2+), and base OS language packages
        $criticalCapRegex = '^(?i)(DirectX\.Configuration\.Database~|Microsoft\.Windows\.Sense\.Client~|Windows\.Kernel\.LA57~|Windows\.Client\.ShellComponents~|Language\.Basic~~~)'

        $caps = @(Get-WindowsCapability -Online -ErrorAction SilentlyContinue |
            Where-Object { $_.State -eq 'Installed' } |
            ForEach-Object {
                $cName  = $_.Name
                $isCrit = ($cName -match $criticalCapRegex)
                $stateDisp = [string]$_.State

                if ($isCrit) {
                    $stateDisp = "Installed [CRITICAL - LOCKED]"
                } elseif ($cName -match '^(?i)Microsoft\.Windows\.Ethernet\.Client\.') {
                    if ($nicFodStatus.InboxEthActive) {
                        $isCrit    = $true
                        $stateDisp = "Installed [INBOX LAN IN USE - LOCKED]"
                    } else {
                        $stateDisp = "Installed [OEM Driver Active - Removable]"
                    }
                } elseif ($cName -match '^(?i)Microsoft\.Windows\.Wifi\.Client\.') {
                    if ($nicFodStatus.InboxWifiActive) {
                        $isCrit    = $true
                        $stateDisp = "Installed [INBOX WIFI IN USE - LOCKED]"
                    } else {
                        $stateDisp = "Installed [OEM Driver Active - Removable]"
                    }
                } elseif ($cName -match '^(?i)VBSCRIPT~') {
                    $stateDisp = "Installed [CAUTION: Required by AMD/Legacy Installers]"
                }

                [PSCustomObject]@{
                    Name     = $cName
                    State    = $stateDisp
                    IsLocked = $isCrit
                }
            } | Sort-Object IsLocked, Name)
        return $caps
    } -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$caps = @($output | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties["Name"] -and -not [string]::IsNullOrWhiteSpace($_.Name) })
        if ($caps.Count -eq 0) {
            Write-GUI " -> No installed Capabilities returned.`n"
            return
        }

        $cols = @(
            @{ Header = "Capability Name (FOD)"; Property = "Name";  Width = 590 }
            @{ Header = "State / Driver Check";  Property = "State"; Width = 250 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Windows Capabilities (FOD)" `
            -Description "Select installed FODs to uninstall. Kernel LA57, ShellComponents, Base Language, DirectX DB, Defender Sense, and active inbox NIC FODs (Red) are locked." `
            -Data $caps -Columns $cols -PrimaryButtonText "Uninstall Selected FODs"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Capability removal cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @(,$res.Items) -ScriptBlock {
            param([array]$Selected)
            Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
            $total        = $Selected.Count
            $current      = 0
            $removedCount = 0
            $failedCount  = 0
            $skippedCount = 0
            foreach ($cap in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)
                if ($cap.IsLocked) {
                    $skippedCount++
                    continue
                }

                $UltixSync.Logs.Enqueue(" -> Removing capability: $($cap.Name)")
                $capRes = Remove-UltixCapabilitySafe -Name $cap.Name -Module "Z2_Bloatware"
                if ($capRes.Status -eq "Removed") {
                    $removedCount++
                    $UltixSync.Logs.Enqueue("    [OK] $($cap.Name) removed.")
                } else {
                    $failedCount++
                    $UltixSync.Logs.Enqueue("    [!] Failed to remove $($cap.Name): $($capRes.ErrorMessage)")
                }
            }

            return [PSCustomObject]@{
                UltixZ2Result = $true
                Removed       = $removedCount
                Failed        = $failedCount
                Skipped       = $skippedCount
            }
        } -OnComplete ({
            param($resOut)
            Update-Progress 0
            $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
            if ($null -ne $stat) {
                $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
                Write-GUI " -> ${prefix}Capability removal finished: $($stat.Removed) removed, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
            } else {
                Write-GUI " -> [!] Capability removal finished (status summary unavailable).`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}

function Show-OptFeaturesGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Querying Windows Optional Features (Background Thread)..."
    Update-Progress 25

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
        # Lock core .NET 4.8 runtime (WinForms/MMC/PowerShell) and Defender base definitions (24H2/25H2/26H2).
        # NetFx4Extended-ASPNET45 is intentionally NOT locked so developers can still enable ASP.NET 4.8 if needed.
        $criticalFeatRegex = '^(?i)(NetFx4-AdvSrvs|Windows-Defender-Default-Definitions)$'

        $feats = @(Get-WindowsOptionalFeature -Online -ErrorAction SilentlyContinue |
            ForEach-Object {
                $fName   = [string]$_.FeatureName
                $rawSt   = [string]$_.State
                $isCrit  = ($fName -match $criticalFeatRegex)
                $stateDisp = if ($isCrit) {
                    "$rawSt [CRITICAL - LOCKED]"
                } elseif ($rawSt -match 'Pending$') {
                    "$rawSt [REBOOT PENDING]"
                } elseif ($rawSt -eq 'Enabled' -and $fName -eq 'SearchEngine-Client-Package') {
                    "$rawSt [CAUTION: OS Search]"
                } elseif ($rawSt -eq 'Enabled' -and $fName -eq 'Printing-Foundation-Features') {
                    "$rawSt [CAUTION: Print Stack]"
                } else {
                    $rawSt
                }

                [PSCustomObject]@{
                    FeatureName = $fName
                    State       = $stateDisp
                    RawState    = $rawSt
                    IsLocked    = $isCrit
                }
            } | Sort-Object IsLocked, @{Expression={ if ($_.RawState -match '^Enabled') { 0 } else { 1 } }}, FeatureName)
        return $feats
    } -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$feats = @($output | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties["FeatureName"] -and -not [string]::IsNullOrWhiteSpace($_.FeatureName) })
        if ($feats.Count -eq 0) {
            Write-GUI " -> No Optional Features returned from DISM.`n"
            return
        }

        $cols = @(
            @{ Header = "Optional Feature Name"; Property = "FeatureName"; Width = 580 }
            @{ Header = "State";                 Property = "State";       Width = 260 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Windows Optional Features (DISM)" `
            -Description "Inspect and toggle Windows Optional Features (Hyper-V, WSL, Sandbox, SMB1, Recall). Core .NET 4.8 & Defender base definitions (Red) are locked." `
            -Data $feats -Columns $cols -PrimaryButtonText "Disable Selected Features" `
            -SecondaryButtonText "Enable Selected Features"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Optional feature configuration cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
            param([array]$Selected, [string]$Action)
            Unlock-UltixTrustedInstaller -Module "Z2_Bloatware"
            $total        = $Selected.Count
            $current      = 0
            $removedCount = 0
            $failedCount  = 0
            $skippedCount = 0
            foreach ($feat in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)
                if ($feat.IsLocked) {
                    $skippedCount++
                    continue
                }

                if ($feat.RawState -match 'Pending$') {
                    $skippedCount++
                    Set-UltixRebootRequired -Reason "Optional Features"
                    $UltixSync.Logs.Enqueue("    [!] Skipped $($feat.FeatureName) - CBS reboot pending ($($feat.RawState)).")
                    continue
                }

                if ($Action -eq "Primary" -and $feat.RawState -match '^Disabled') {
                    $skippedCount++
                    $UltixSync.Logs.Enqueue("    [SKIPPED] $($feat.FeatureName) - already $($feat.RawState).")
                    continue
                }
                if ($Action -ne "Primary" -and $feat.RawState -eq "Enabled") {
                    $skippedCount++
                    $UltixSync.Logs.Enqueue("    [SKIPPED] $($feat.FeatureName) - already Enabled.")
                    continue
                }

                try {
                    if ($Action -eq "Primary") {
                        $UltixSync.Logs.Enqueue(" -> Disabling feature: $($feat.FeatureName)")
                        Write-UltixExpertCommand -CommandText "Disable-WindowsOptionalFeature -Online -FeatureName '$($feat.FeatureName)' -NoRestart" -Module "Z2_Bloatware"
                        $featRes = Disable-WindowsOptionalFeature -Online -FeatureName $feat.FeatureName -NoRestart -ErrorAction Stop
                        Write-UltixExpertResult -OutputText "$($feat.FeatureName) disabled" -ExitCode 0 -Module "Z2_Bloatware"
                        $removedCount++
                        $needsReboot = ($null -ne $featRes -and $featRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $featRes.RestartNeeded)
                        if ($needsReboot) {
                            Set-UltixRebootRequired -Reason "Optional Features"
                            $UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) disabled (Reboot REQUIRED).")
                        } else {
                            $UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) disabled (Applied live).")
                        }
                    } else {
                        $UltixSync.Logs.Enqueue(" -> Enabling feature: $($feat.FeatureName)")
                        Write-UltixExpertCommand -CommandText "Enable-WindowsOptionalFeature -Online -FeatureName '$($feat.FeatureName)' -All -NoRestart" -Module "Z2_Bloatware"
                        $featRes = Enable-WindowsOptionalFeature -Online -FeatureName $feat.FeatureName -All -NoRestart -ErrorAction Stop
                        Write-UltixExpertResult -OutputText "$($feat.FeatureName) enabled" -ExitCode 0 -Module "Z2_Bloatware"
                        $removedCount++
                        $needsReboot = ($null -ne $featRes -and $featRes.PSObject.Properties.Match("RestartNeeded").Count -gt 0 -and $featRes.RestartNeeded)
                        if ($needsReboot) {
                            Set-UltixRebootRequired -Reason "Optional Features"
                            $UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) enabled (Reboot REQUIRED).")
                        } else {
                            $UltixSync.Logs.Enqueue("    [OK] $($feat.FeatureName) enabled (Applied live).")
                        }
                    }
                } catch {
                    $failedCount++
                    Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module "Z2_Bloatware"
                    $isMissingSrc = ($_.Exception.HResult -in @(-2146498529, -2146498298) -or $_.Exception.Message -match '(?i)0x800f081f|0x800f0906')
                    if ($Action -ne "Primary" -and ($feat.RawState -eq "DisabledWithPayloadRemoved" -or $isMissingSrc)) {
                        $UltixSync.Logs.Enqueue("    [!] Failed to enable $($feat.FeatureName): payload removed (requires Windows Update or local WIM -Source).")
                    } else {
                        $UltixSync.Logs.Enqueue("    [!] Failed to modify $($feat.FeatureName): $($_.Exception.Message)")
                    }
                }
            }

            return [PSCustomObject]@{
                UltixZ2Result = $true
                Removed       = $removedCount
                Failed        = $failedCount
                Skipped       = $skippedCount
                Action        = $Action
            }
        } -OnComplete ({
            param($resOut)
            Update-Progress 0
            $stat = Get-UltixTaskResult -Output $resOut -MarkerProperty "UltixZ2Result"
            if ($null -ne $stat) {
                $prefix = if ($stat.Failed -gt 0) { "[!] " } elseif ($stat.Removed -gt 0) { "[OK] " } elseif ($stat.Skipped -gt 0) { "[SKIPPED] " } else { "" }
                $verb   = if ($stat.Action -eq "Primary") { "disabled" } else { "enabled" }
                Write-GUI " -> ${prefix}Optional Features processing finished: $($stat.Removed) $verb, $($stat.Skipped) skipped, $($stat.Failed) failed.`n"
            } else {
                Write-GUI " -> [!] Optional Features processing finished (status summary unavailable).`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}
# ------------------------------------------
# Z2: UI INITIALIZATION (DEBLOAT & PACKAGE INSPECTORS)
# ------------------------------------------
function Initialize-Z2UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tabApps = New-Object System.Windows.Forms.TabPage
    $tabApps.Text = "Debloat"
    $tabApps.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    # 1. OneDrive Amputation
    $rowOneDrive = New-UltixActionRow -Parent $tabApps -Y 20 -MainRGB @(55, 58, 64) `
        -Text "Uninstall & Deprovision OneDrive" `
        -Description "Completely uninstalls OneDrive, burns its keys across all loaded HKEY_USERS hives, and physically deletes folders across all user profiles." `
        -AuditDescription "AUDIT: Scans for active OneDrive installers, multi-profile HKEY_USERS startup keys, and residual folders." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-OneDriveState" -AuditLabel "OneDrive" -ModalTitle "WinUltix - OneDrive" -ModalDescription "Select specific OneDrive traces to eradicate." -ExecutorFunction "Invoke-RemoveOneDrive" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-OneDriveState" -AuditLabel "OneDrive" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
        }.GetNewClosure())

    # 2. Aggressive Bloatware & AI Removal (68 Appx + Recall/Copilot)
    $rowBloat = New-UltixActionRow -Parent $tabApps -Y 70 -MainRGB @(135, 50, 50) `
        -Text "Aggressive Bloatware & AI Removal" `
        -Description "Aggressive, interactive removal of 68 UWP bloatware targets and Windows Recall/Copilot AI telemetry from the system." `
        -AuditDescription "AUDIT: Scans the system for target Appx Bloatware, Recall payloads, and prints a detailed footprint report." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-BloatwareState" -AuditLabel "Bloatware (Appx)" -ModalTitle "WinUltix - Bloatware & AI Removal" -ModalDescription "Select components to remove. Detected items are checked by default." -ExecutorFunction "Invoke-RemoveBloatware" -ControlsToDisable $allTabButtons.ToArray()
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-BloatwareState" -AuditLabel "Bloatware (Appx)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
        }.GetNewClosure())

    # 3. Capabilities (FOD Preset)
    $rowCaps = New-UltixActionRow -Parent $tabApps -Y 120 -MainRGB @(55, 58, 64) `
        -Text "Remove System Features (FOD Preset)" `
        -Description "Interactive removal of 20 unnecessary built-in Features on Demand (Steps Recorder, Quick Assist, WordPad, Fax, Hello Face) in a background CBS thread." `
        -AuditDescription "AUDIT: Verifies installed unnecessary Capabilities (FOD)." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilitiesState" -AuditLabel "Built-in Features (FOD)" -ModalTitle "WinUltix - FOD Removal" -ModalDescription "Select features to remove." -ExecutorFunction "Invoke-RemoveCapabilities" -ControlsToDisable $allTabButtons.ToArray()
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilitiesState" -AuditLabel "Built-in Features (FOD)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
        }.GetNewClosure())

    # 4. Appx Garbage Collector
    $rowGC = New-UltixActionRow -Parent $tabApps -Y 170 -MainRGB @(55, 58, 64) `
        -Text "Run Appx Framework Garbage Collector" `
        -Description "Resolves transitive Appx dependency graphs and removes orphaned UWP frameworks in a background thread." `
        -AuditDescription "AUDIT: Scans and lists all orphaned frameworks and base packages that can be safely removed." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-GarbageCollectorState" -AuditLabel "Garbage Collector" -ModalTitle "WinUltix - Garbage Collector" -ModalDescription "Select orphaned packages to remove." -ExecutorFunction "Invoke-GarbageCollector" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-GarbageCollectorState" -AuditLabel "Garbage Collector" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
        }.GetNewClosure())

    # 5. CBS Capability Stubs
    $rowStubs = New-UltixActionRow -Parent $tabApps -Y 220 -MainRGB @(55, 58, 64) `
        -Text "Purge Capability Stubs (CBS)" `
        -Description "Scans and eradicates underlying CBS Stub packages to permanently declutter the Windows Capabilities list." `
        -AuditDescription "AUDIT: Queries CBS registry/payload directly for active stubs." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilityStubState" -AuditLabel "CBS Stubs" -ModalTitle "WinUltix - Stub Purge" -ModalDescription "Select stubs to rip from the CBS store." -ExecutorFunction "Invoke-RemoveCapabilityStubs" -ControlsToDisable $allTabButtons.ToArray() -SkipModalIfClean
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-CapabilityStubState" -AuditLabel "CBS Stubs" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly
        }.GetNewClosure())

    # 6. Manual Package & Feature Inspectors (Sortable Grids)
    $lblInspect = New-Object System.Windows.Forms.Label
    $lblInspect.Text = "Manual Package & Feature Inspectors"
    $lblInspect.Location = New-Object System.Drawing.Point(15, 272)
    $lblInspect.Size = New-Object System.Drawing.Size(380, 20)
    $lblInspect.ForeColor = [System.Drawing.Color]::DarkGray
    $lblInspect.AccessibleName = "SectionHeader"
    $lblInspect.Font = Get-UltixFont -Role "SectionHeader"

    $lblWarnInspect = New-Object System.Windows.Forms.Label
    $lblWarnInspect.Text = "[!] MANUAL INSPECTORS ONLY - DO NOT SELECT ALL!`r`nFor targeted inspection of what remains after presets."
    $lblWarnInspect.Location = New-Object System.Drawing.Point(15, 293)
    $lblWarnInspect.Size = New-Object System.Drawing.Size(370, 40)
    $lblWarnInspect.BackColor = [System.Drawing.Color]::FromArgb(255, 58, 35, 20)
    $lblWarnInspect.ForeColor = [System.Drawing.Color]::Gold
    $lblWarnInspect.BorderStyle = "FixedSingle"
    $lblWarnInspect.TextAlign = "MiddleCenter"
    $lblWarnInspect.Font = Get-UltixFont -Role "SectionHeader" -CustomSize 9.0
    $tabApps.Controls.AddRange(@($lblInspect, $lblWarnInspect))

    $btnAppxUser = New-UltixButton -Parent $tabApps -X 15 -Y 342 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "Appx (User Accounts)" `
        -Description "MANUAL INSPECTOR: Opens a table of all remaining installed Appx packages. Do NOT blindly delete all!" `
        -OnClick ({ Show-AppxGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    $btnAppxImg = New-UltixButton -Parent $tabApps -X 205 -Y 342 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "Appx (Base Image)" `
        -Description "MANUAL INSPECTOR: Opens a table of Provisioned Appx packages cached in the Windows image." `
        -OnClick ({ Show-AppxProvGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    $btnCapsGrid = New-UltixButton -Parent $tabApps -X 15 -Y 392 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "Capabilities (Full FOD)" `
        -Description "MANUAL INSPECTOR: Scans all installed Features on Demand (FOD) for selective manual removal." `
        -OnClick ({ Show-CapsGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    $btnOptGrid = New-UltixButton -Parent $tabApps -X 205 -Y 392 -Width 180 -Height 40 -RGB @(45, 85, 125) `
        -Text "Optional Features (DISM)" `
        -Description "MANUAL INSPECTOR: Inspect and symmetrically Enable or Disable Windows Optional Features (Hyper-V, WSL, Sandbox, SMB1, Recall). Core .NET 4.8 & Defender base definitions are locked." `
        -OnClick ({ Show-OptFeaturesGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    foreach ($row in @($rowOneDrive, $rowBloat, $rowCaps, $rowGC, $rowStubs)) {
        $allTabButtons.AddRange($row.Controls)
    }
    $allTabButtons.AddRange([System.Windows.Forms.Control[]]@($btnAppxUser, $btnAppxImg, $btnCapsGrid, $btnOptGrid))

    $TabControl.Controls.Add($tabApps)
}