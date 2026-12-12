# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z5_UTILITIES.PS1 - SECURITY, PRIVACY & CONTROL MODULE
# Z5_Utilities: Security & Control module. Privacy & UWP AppPrivacy, Boot & UEFI WPBT block, 4-Layer USB Storage & BadUSB/DMA Perimeter Guard, Dual-Layer SRP+IFEO Execution Locks, Hardened DNS + Native DoH Enforcer, and classic Win32 applets.
# ==========================================

# ------------------------------------------
# Z5: PRIVACY & SYSTEM BOOT REGISTRY AUDITS
# ------------------------------------------
function Get-RegState_Privacy {
    $rules = @()
    $rules += @{ UIDisplayName = "Privacy: Suppress UX Experience Reporting (Telemetry)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\ExperienceReporting"; Name = "SuppressExperienceReporting"; Expected = 1; Default = 0; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Block OS Telemetry & Data Collection"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection"; Name = "AllowTelemetry"; Expected = 0; Default = 3; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Disable App Advertising ID"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo"; Name = "Enabled"; Expected = 0; Default = 1; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Disable Timeline & Activity History tracking"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"; Name = "PublishUserActivities"; Expected = 0; Default = 1; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Disable Tailored Experiences"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy"; Name = "TailoredExperiencesWithDiagnosticDataEnabled"; Expected = 0; Default = 1; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Disable Cloud Speech Recognition"; Path = "HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy"; Name = "HasAccepted"; Expected = 0; Default = 1; Type = "DWord" }
    $rules += @{ UIDisplayName = "Privacy: Restrict Implicit Ink/Text Collection"; Path = "HKCU:\Software\Microsoft\InputPersonalization"; Name = "RestrictImplicitInkCollection"; Expected = 1; Default = 0; Type = "DWord" }
    $rules += @{ UIDisplayName = "Background Apps: Block UWP apps from running globally (Optional)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications"; Name = "GlobalUserDisabled"; Expected = 1; Default = 0; Type = "DWord"; OptIn = $true }
    
    $uwpBlocks = @("LetAppsRunInBackground", "LetAppsAccessSync", "LetAppsActivateWithVoice", "LetAppsAccessCallHistory", "LetAppsAccessPhone", "LetAppsAccessMessaging", "LetAppsAccessEmail", "LetAppsAccessContacts", "LetAppsAccessDocuments", "LetAppsAccessDownloads", "LetAppsAccessMusic", "LetAppsAccessPictures", "LetAppsAccessVideos", "LetAppsAccessFileSystem", "LetAppsAccessLocation", "LetAppsAccessMotion", "LetAppsAccessTrustedDevices", "LetAppsSyncWithDevices", "LetAppsAccessDiagnostics", "LetAppsAccessTasks", "LetAppsAccessCalendar")
    foreach ($app in $uwpBlocks) { $rules += @{ UIDisplayName = "UWP Permissions: Block $app"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = $app; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord" } }

    $uwpOptInBlocks = @("LetAppsAccessIdentity", "LetAppsAccessAccountInfo", "LetAppsAccessBluetooth", "LetAppsAccessRadios", "LetAppsAccessNotifications")
    foreach ($optApp in $uwpOptInBlocks) { $rules += @{ UIDisplayName = "UWP Permissions: Block $optApp (Optional - May affect Xbox/BT apps)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = $optApp; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true } }

    $rules += @{ UIDisplayName = "UWP Permissions: Block LetAppsAccessCamera (Warning: Blocks Webcams globally)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = "LetAppsAccessCamera"; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
    $rules += @{ UIDisplayName = "UWP Permissions: Block LetAppsAccessMicrophone (Warning: Blocks Mics globally)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy"; Name = "LetAppsAccessMicrophone"; Expected = 2; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }

    $rules += @{ UIDisplayName = "Edge: Disable Startup Boost (Background Process)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"; Name = "StartupBoostEnabled"; Expected = 0; Default = 1; Type = "DWord" }
    $rules += @{ UIDisplayName = "Edge: Disable Background Mode"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"; Name = "BackgroundModeEnabled"; Expected = 0; Default = 1; Type = "DWord" }
    
    $cdm = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
    $cdmKeys = @("OemPreInstalledAppsEnabled", "PreInstalledAppsEnabled", "SilentInstalledAppsEnabled", "ContentDeliveryAllowed", "FeatureManagementEnabled", "PreInstalledAppsEverEnabled", "SoftLandingEnabled", "SubscribedContentEnabled", "SystemPaneSuggestionsEnabled", "SubscribedContent-310093Enabled", "SubscribedContent-338388Enabled", "SubscribedContent-338389Enabled", "SubscribedContent-338393Enabled", "SubscribedContent-353694Enabled", "SubscribedContent-353696Enabled")
    foreach ($k in $cdmKeys) { $rules += @{ UIDisplayName = "Junk Blocker: Disable Content Delivery ($k)"; Path = $cdm; Name = $k; Expected = 0; Default = 1; Type = "DWord" } }
    
    return Invoke-RegistryAudit -Rules $rules
}

function Get-RegState_SystemBoot {
    $ramKB = [WinUltix.NativeMethods]::GetTotalPhysicalMemoryKB()

    $rules = @(
        @{ UIDisplayName = "Boot: Disable Fast Startup (Prevents kernel hibernation bugs)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"; Name = "HiberbootEnabled"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Boot: Disable Explorer Startup Delay (Instant Desktop Load)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize"; Name = "StartupDelayInMSec"; Expected = 0; Default = "DELETE_KEY"; Type = "DWord" }
        @{ UIDisplayName = "Kernel: Consolidate SvcHost Processes (Dynamic RAM Threshold)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control"; Name = "SvcHostSplitThresholdInKB"; Expected = $ramKB; Default = 3670016; ValidValues = @($ramKB, ($ramKB + 1048576)); Type = "DWord" }
        @{ UIDisplayName = "Security: Block BIOS/UEFI Software Injections (WPBT)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager"; Name = "DisableWpbtExecution"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "System: Block OneDrive File Sync Integration"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive"; Name = "DisableFileSyncNGSC"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "System: Block OneDrive Network Traffic Pre-Sign-In"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive"; Name = "PreventNetworkTrafficPreUserSignIn"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Security: Disable Remote Desktop (RDP) access"; Path = "HKLM:\System\CurrentControlSet\Control\Terminal Server"; Name = "fDenyTSConnections"; Expected = 1; Default = 0; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "System: Disable Insider Preview Builds"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\PreviewBuilds"; Name = "AllowBuildPreview"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Boot: Enable Verbose Status Messages"; Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"; Name = "verbosestatus"; Expected = 1; Default = 0; Type = "DWord" }
    )
    return Invoke-RegistryAudit -Rules $rules
}

# ------------------------------------------
# Z5: USB MASS STORAGE, WPD/MTP & BADUSB / DMA PERIMETER GUARD
# ------------------------------------------
function Get-UsbSecurityState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 20 }
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    $remGuidKey = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"

    # 1. USB & WPD/MTP Write-Protection (Read-Only Mode for Pendrives, External Disks & Smartphones)
    $wpVal = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\StorageDevicePolicies" -Name "WriteProtect" -ErrorAction SilentlyContinue).WriteProtect
    $denyWritePol = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Write" -ErrorAction SilentlyContinue).Deny_Write
    $isReadOnlyActive = ($wpVal -eq 1 -and $denyWritePol -eq 1)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "USB Read-Only Guard: Block Writing to USB Drives & MTP Phones (Prevents Data Leak)"
        IsDetected    = (-not $isReadOnlyActive)
        OptIn         = $true
        ActionData    = @{ Layer = "WriteProtect"; OptIn = $true }
    })

    # 2. USB Execute-Deny Policy (Blocks launching .exe payloads from USB sticks)
    $denyExecPol = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Execute" -ErrorAction SilentlyContinue).Deny_Execute
    $results.Add([PSCustomObject]@{
        UIDisplayName = "USB Execution Guard: Block Running Executables (.exe) from Removable Drives"
        IsDetected    = ($denyExecPol -ne 1)
        OptIn         = $true
        ActionData    = @{ Layer = "DenyExecute"; OptIn = $true }
    })

    # 3. Hard Lock: Disable USBSTOR & UASPStor Kernel Drivers + Full Removable Storage & WPD Policy
    $usbstorStart   = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\USBSTOR" -Name "Start" -ErrorAction SilentlyContinue).Start
    $uaspKeyExists  = Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor"
    $uaspstorStart  = if ($uaspKeyExists) { (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor" -Name "Start" -ErrorAction SilentlyContinue).Start } else { 4 }
    $denyReadPol    = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Read" -ErrorAction SilentlyContinue).Deny_Read
    $isHardLocked   = ($usbstorStart -eq 4 -and $uaspstorStart -eq 4 -and $denyReadPol -eq 1)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "USB Total Blackout: Disable USBSTOR + UASPStor Drivers (Blocks all USB Sticks & SSDs)"
        IsDetected    = (-not $isHardLocked)
        OptIn         = $true
        ActionData    = @{ Layer = "TotalBlock"; OptIn = $true }
    })

    # 4. Anti-BadUSB / Lock-Screen Enumeration & Kernel DMA Guard
    $dmaLock = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Policies\Microsoft\FVE" -Name "DisableExternalDMAUnderLock" -ErrorAction SilentlyContinue).DisableExternalDMAUnderLock
    $usbLock = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power" -Name "DisableUsbEnumerationOnLock" -ErrorAction SilentlyContinue).DisableUsbEnumerationOnLock
    $isBadUsbLocked = ($dmaLock -eq 1 -and $usbLock -eq 1)
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Anti-BadUSB & DMA Guard: Block New USB/PCIe Device Enumeration While Screen is Locked"
        IsDetected    = (-not $isBadUsbLocked)
        ActionData    = @{ Layer = "LockScreenGuard" }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return @($results)
}

function Invoke-ApplyUsbSecurity {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { return }

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
        param([array]$Items, [string]$Op)
        $remBase    = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\RemovableStorageDevices"
        $remGuidKey = "$remBase\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"
        $wpdGuids   = @(
            "$remBase\{6ac27878-a6fa-4155-ba85-f98f491d4f33}",
            "$remBase\{f33fdc04-d1ac-4e8e-9a30-19bbd4b108ae}"
        )
        $storPolKey = "HKLM:\SYSTEM\CurrentControlSet\Control\StorageDevicePolicies"
        $fveKey     = "HKLM:\SOFTWARE\Policies\Microsoft\FVE"
        $pwrKey     = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power"

        $verb           = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }
        $total          = [math]::Max(1, $Items.Count)
        $current        = 0
        $errorCount     = 0
        $succeededCount = 0

        # Ensure WriteProtect is processed before TotalBlock during Revert so StorageDevicePolicies reflects the final state
        $orderedItems = if ($Op -eq 'Revert') {
            @($Items | Sort-Object { if ($_.ActionData.Layer -eq 'WriteProtect') { 0 } else { 1 } })
        } else {
            $Items
        }

        foreach ($item in $orderedItems) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> $verb USB Security Layer: $($item.UIDisplayName)")
            } else {
                Update-Progress ([int](($current / $total) * 100))
                Write-GUI " -> $verb USB Security Layer: $($item.UIDisplayName)"
            }

            $layer = [string]$item.ActionData.Layer

            try {
                switch ($layer) {
                    "WriteProtect" {
                        if ($Op -eq 'Apply') {
                            Set-UltixRegValue -Path $storPolKey -Name "WriteProtect" -Value 1 -Type DWord -Module "Z5_Utilities"
                            Set-UltixRegValue -Path $remGuidKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
                            foreach ($wpdKey in $wpdGuids) {
                                Set-UltixRegValue -Path $wpdKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
                            }
                        } else {
                            Set-UltixRegValue -Path $storPolKey -Name "WriteProtect" -Value 0 -Type DWord -Module "Z5_Utilities"
                            # Only remove Deny_Write if TotalBlock (Deny_Read) is not currently active
                            $denyReadActive = (Get-ItemProperty -LiteralPath $remGuidKey -Name "Deny_Read" -ErrorAction SilentlyContinue).Deny_Read
                            if ($denyReadActive -ne 1) {
                                Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
                                foreach ($wpdKey in $wpdGuids) {
                                    if (Test-Path -LiteralPath $wpdKey) {
                                        Remove-UltixRegItem -Path $wpdKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
                                    }
                                }
                            }
                        }
                    }
                    "DenyExecute" {
                        if ($Op -eq 'Apply') {
                            Set-UltixRegValue -Path $remGuidKey -Name "Deny_Execute" -Value 1 -Type DWord -Module "Z5_Utilities"
                        } else {
                            Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Execute" -IgnoreMissing -Module "Z5_Utilities"
                        }
                    }
                    "TotalBlock" {
                        if ($Op -eq 'Apply') {
                            Set-ProtectedServiceStart -ServiceName "USBSTOR" -StartValue 4 -Module "Z5_Utilities"
                            if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor") {
                                Set-ProtectedServiceStart -ServiceName "UASPStor" -StartValue 4 -Module "Z5_Utilities"
                            }
                            Set-UltixRegValue -Path $remGuidKey -Name "Deny_Read" -Value 1 -Type DWord -Module "Z5_Utilities"
                            Set-UltixRegValue -Path $remGuidKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
                            foreach ($wpdKey in $wpdGuids) {
                                Set-UltixRegValue -Path $wpdKey -Name "Deny_Read" -Value 1 -Type DWord -Module "Z5_Utilities"
                                Set-UltixRegValue -Path $wpdKey -Name "Deny_Write" -Value 1 -Type DWord -Module "Z5_Utilities"
                            }
                        } else {
                            Set-ProtectedServiceStart -ServiceName "USBSTOR" -StartValue 3 -Module "Z5_Utilities"
                            if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\UASPStor") {
                                Set-ProtectedServiceStart -ServiceName "UASPStor" -StartValue 3 -Module "Z5_Utilities"
                            }
                            Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Read" -IgnoreMissing -Module "Z5_Utilities"
                            foreach ($wpdKey in $wpdGuids) {
                                if (Test-Path -LiteralPath $wpdKey) {
                                    Remove-UltixRegItem -Path $wpdKey -Name "Deny_Read" -IgnoreMissing -Module "Z5_Utilities"
                                }
                            }

                            # Symmetric check: only delete Deny_Write if Layer 1 (WriteProtect) is 0 or not set
                            $wpActive = (Get-ItemProperty -LiteralPath $storPolKey -Name "WriteProtect" -ErrorAction SilentlyContinue).WriteProtect
                            if ($null -eq $wpActive -or $wpActive -eq 0) {
                                Remove-UltixRegItem -Path $remGuidKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
                                foreach ($wpdKey in $wpdGuids) {
                                    if (Test-Path -LiteralPath $wpdKey) {
                                        Remove-UltixRegItem -Path $wpdKey -Name "Deny_Write" -IgnoreMissing -Module "Z5_Utilities"
                                    }
                                }
                            }
                        }
                        Set-UltixRebootRequired -Reason "USB Guard"
                    }
                    "LockScreenGuard" {
                        if ($Op -eq 'Apply') {
                            Set-UltixRegValue -Path $fveKey -Name "DisableExternalDMAUnderLock" -Value 1 -Type DWord -Module "Z5_Utilities"
                            Set-UltixRegValue -Path $pwrKey -Name "DisableUsbEnumerationOnLock" -Value 1 -Type DWord -Module "Z5_Utilities"
                        } else {
                            Remove-UltixRegItem -Path $fveKey -Name "DisableExternalDMAUnderLock" -IgnoreMissing -Module "Z5_Utilities"
                            Remove-UltixRegItem -Path $pwrKey -Name "DisableUsbEnumerationOnLock" -IgnoreMissing -Module "Z5_Utilities"
                        }
                        Set-UltixRebootRequired -Reason "USB Guard"
                    }
                    default {
                        throw "Unsupported USB security layer '$layer'."
                    }
                }
                $succeededCount++
            } catch {
                $errorCount++
                Write-GUI "    [ERROR] Failed on USB Security Layer '$layer' ($($item.UIDisplayName)): $($_.Exception.Message)"
            }
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
        return [PSCustomObject]@{
            UltixUsbResult = $true
            ErrorCount     = $errorCount
            SucceededCount = $succeededCount
            TotalCount     = $orderedItems.Count
            Operation      = $Op
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $trail    = if ($null -eq $UltixSync) { "`n" } else { "" }
        $res      = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixUsbResult"
        $errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }

        if ($errCount -gt 0) {
            Write-GUI " -> [!] USB Perimeter Security configuration finished with $errCount error(s) ($Operation).$trail"
        } else {
            Write-GUI " -> USB Perimeter Security configuration completed ($Operation).$trail"
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z5: SRP & IFEO (DUAL-LAYER EXECUTION LOCKS)
# ------------------------------------------
function Get-DeterministicSrpGuid {
    param([Parameter(Mandatory=$true)][string]$InputString)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $hashBytes = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($InputString.ToLowerInvariant()))
        return "{" + ([guid]::new($hashBytes)).ToString().ToUpper() + "}"
    } finally {
        if ($null -ne $md5) { $md5.Dispose() }
    }
}

function Get-RegState_SRP {
    $targets = @(
        @{ UIDisplayName = "SRP+IFEO Lock: Windows Widgets (Widgets.exe)"; TargetPath = "$env:ProgramFiles\WindowsApps\MicrosoftWindows.Client.WebExperience*\Dashboard\Widgets.exe"; ExeName = "Widgets.exe"; IsCustom = $false }
        @{ UIDisplayName = "SRP+IFEO Lock: Compatibility Telemetry (CompatTelRunner.exe)"; TargetPath = "$env:windir\System32\CompatTelRunner.exe"; ExeName = "CompatTelRunner.exe"; IsCustom = $false }
        @{ UIDisplayName = "SRP+IFEO Lock: Hardware Telemetry (DeviceCensus.exe)"; TargetPath = "$env:windir\System32\DeviceCensus.exe"; ExeName = "DeviceCensus.exe"; IsCustom = $false }
        @{ UIDisplayName = "SRP+IFEO Lock: GameBar Telemetry (GameBarPresenceWriter.exe)"; TargetPath = "$env:windir\System32\GameBarPresenceWriter.exe"; ExeName = "GameBarPresenceWriter.exe"; IsCustom = $false }
        @{ UIDisplayName = "SRP+IFEO Lock: Edge Background Updater - Blocks WinGet Edge/WebView2 updates (MicrosoftEdgeUpdate.exe)"; TargetPath = "${env:ProgramFiles(x86)}\Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe"; ExeName = "MicrosoftEdgeUpdate.exe"; IsCustom = $false; OptIn = $true }
    )
    
    $customKey = "HKLM:\SOFTWARE\WinUltix\SRP"
    $customMap = Get-UltixRegValueMap -Path $customKey
    foreach ($kvp in $customMap.GetEnumerator()) {
        $customPath = [string]$kvp.Value
        if (-not [string]::IsNullOrWhiteSpace($kvp.Key) -and -not [string]::IsNullOrWhiteSpace($customPath)) {
            $exeLeaf = [System.IO.Path]::GetFileName($customPath)
            $targets += @{ UIDisplayName = "SRP+IFEO Lock (Custom): $($kvp.Key)"; TargetPath = $customPath; ExeName = $exeLeaf; IsCustom = $true }
        }
    }

    $results  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $srpRoot  = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
    $srpBase  = "$srpRoot\0\Paths"
    $ifeoBase = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
    
    $srpRootProps = Get-ItemProperty -LiteralPath $srpRoot -Name "DefaultLevel", "TransparentEnabled" -ErrorAction SilentlyContinue
    $saferMasterActive = ($null -ne $srpRootProps -and $srpRootProps.DefaultLevel -eq 262144 -and $srpRootProps.TransparentEnabled -eq 1)

    foreach ($target in $targets) {
        $guid = Get-DeterministicSrpGuid -InputString $target.TargetPath
        $ruleKey = "$srpBase\$guid"
        
        $srpRuleProps = Get-ItemProperty -LiteralPath $ruleKey -Name "SaferFlags", "ItemData" -ErrorAction SilentlyContinue
        $srpLocked = ($saferMasterActive -and $null -ne $srpRuleProps -and $srpRuleProps.SaferFlags -eq 0)

        $ifeoKey = "$ifeoBase\$($target.ExeName)"
        $ifeoLocked = $false

        if (Test-Path -LiteralPath $ifeoKey) {
            $ifeoProps = Get-ItemProperty -LiteralPath $ifeoKey -Name "Debugger", "UseFilter" -ErrorAction SilentlyContinue
            if ($target.IsCustom -and $target.TargetPath -notmatch '[\*\?]') {
                $filterSubKey = "$ifeoKey\$guid"
                $subProps = Get-ItemProperty -LiteralPath $filterSubKey -Name "Debugger", "FilterFullPath" -ErrorAction SilentlyContinue
                $ifeoLocked = (
                    ($null -ne $ifeoProps -and $ifeoProps.UseFilter -eq 1 -and $null -ne $subProps -and $subProps.Debugger -match "systray\.exe" -and $subProps.FilterFullPath -eq $target.TargetPath) -or
                    ($null -ne $ifeoProps -and $ifeoProps.Debugger -match "systray\.exe")
                )
            } else {
                $ifeoLocked = ($null -ne $ifeoProps -and $ifeoProps.Debugger -match "systray\.exe")
            }
        }

        $isDetected = -not ($srpLocked -and $ifeoLocked)
        
        $results.Add([PSCustomObject]@{
            UIDisplayName = $target.UIDisplayName
            IsDetected    = $isDetected
            OptIn         = [bool]$target.OptIn
            ActionData    = $target
        })
    }
    return @($results)
}

function Invoke-ApplySRP {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [switch]$ClearCustomRosterOnSuccess
    )

    if ($SelectedItems.Count -eq 0) {
        Write-GUI " -> No execution locks selected."
        return
    }

    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation, $ClearCustomRosterOnSuccess.IsPresent) -ScriptBlock {
        param([array]$Items, [string]$Op, [bool]$ClearCustomRoster)

        $total               = $Items.Count
        $current             = 0
        $errorCount          = 0
        $gpUpdateFailed      = $false
        $customRosterCleared = $false

        $srpRoot  = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Safer\CodeIdentifiers"
        $srpPaths = "$srpRoot\0\Paths"
        $ifeoBase = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options"
        $nullStub = "$env:SystemRoot\System32\systray.exe"

        $getHklmSubKeyNames = {
            param([string]$PsRegPath)
            $relPath   = $PsRegPath -replace '^HKLM:\\', ''
            $parentKey = $null
            try {
                $parentKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($relPath, $false)
                if ($null -eq $parentKey) { return $null }
                return ,([string[]]$parentKey.GetSubKeyNames())
            } catch {
                return $null
            } finally {
                if ($null -ne $parentKey) { $parentKey.Dispose() }
            }
        }

        if ($Op -eq 'Apply') {
            $srpSettings = [ordered]@{
                "AuthenticodeEnabled" = 0
                "DefaultLevel"        = 262144
                "TransparentEnabled"  = 1
                "PolicyScope"         = 0
            }
            foreach ($kvp in $srpSettings.GetEnumerator()) {
                Set-UltixRegValue -Path $srpRoot -Name $kvp.Key -Value $kvp.Value -Type DWord -Module "Z5_Utilities"
            }

            $exeTypes = [string[]]@("BAT","CMD","COM","EXE","HTA","LNK","MSI","OCX","PIF","REG","SCR","VBS","WSF")
            Set-UltixRegValue -Path $srpRoot -Name "ExecutableTypes" -Value $exeTypes -Type MultiString -Module "Z5_Utilities"

            foreach ($srpContainer in @("$srpRoot\0", "$srpRoot\262144", $srpPaths)) {
                if (-not (Test-Path -LiteralPath $srpContainer)) {
                    [void](Invoke-UltixStep -Command "New-Item -Path '$srpContainer' -Force" -Action {
                        New-Item -Path $srpContainer -Force -ErrorAction Stop | Out-Null
                        "Created registry container: $srpContainer"
                    } -Module "Z5_Utilities")
                }
            }
        }

        $actionVerb    = if ($Op -eq 'Apply') { "Enforcing" } else { "Removing" }
        $policyChanged = $false

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 75)
                $UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
            } else {
                Update-Progress ([int](($current / $total) * 75))
                Write-GUI " -> $($actionVerb): $($item.UIDisplayName)"
            }

            $target       = $item.ActionData
            $guid         = Get-DeterministicSrpGuid -InputString $target.TargetPath
            $ruleKey      = "$srpPaths\$guid"
            $ifeoKey      = "$ifeoBase\$($target.ExeName)"
            $filterSubKey = "$ifeoKey\$guid"

            try {
                if ($Op -eq 'Apply') {
                    $srpSubNames = & $getHklmSubKeyNames $srpPaths
                    if ($null -ne $srpSubNames) {
                        foreach ($subChild in $srpSubNames) {
                            $subPath      = Join-Path -Path $srpPaths -ChildPath $subChild
                            $existingData = (Get-ItemProperty -LiteralPath $subPath -Name "ItemData" -ErrorAction SilentlyContinue).ItemData
                            if ($existingData -eq $target.TargetPath -and $subChild -ne $guid) {
                                Remove-UltixRegItem -Path $subPath -IgnoreMissing -Module "Z5_Utilities"
                            }
                        }
                    }

                    Set-UltixRegValue -Path $ruleKey -Name "Description" -Value "WinUltix SRP Lockdown" -Type String -Module "Z5_Utilities"
                    Set-UltixRegValue -Path $ruleKey -Name "ItemData" -Value $target.TargetPath -Type String -Module "Z5_Utilities"
                    Set-UltixRegValue -Path $ruleKey -Name "SaferFlags" -Value 0 -Type DWord -Module "Z5_Utilities"

                    if ($target.IsCustom -and $target.TargetPath -notmatch '[\*\?]') {
                        # Scoped kernel filter (FilterFullPath) so custom .exe blocks do not collide with other apps sharing the same filename
                        Set-UltixRegValue -Path $ifeoKey -Name "UseFilter" -Value 1 -Type DWord -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $ifeoKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $filterSubKey -Name "FilterFullPath" -Value $target.TargetPath -Type String -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $filterSubKey -Name "Debugger" -Value $nullStub -Type String -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $filterSubKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z5_Utilities"
                    } else {
                        # Global kernel image lock (intercepts wildcard paths such as WindowsApps\...\Widgets.exe across updates)
                        Remove-UltixRegItem -Path $ifeoKey -Name "UseFilter" -IgnoreMissing -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $ifeoKey -Name "Debugger" -Value $nullStub -Type String -Module "Z5_Utilities"
                        Set-UltixRegValue -Path $ifeoKey -Name "WinUltixManaged" -Value 1 -Type DWord -Module "Z5_Utilities"
                    }

                    $procName = [System.IO.Path]::GetFileNameWithoutExtension($target.ExeName)
                    $killRes  = Stop-UltixProcess -Name $procName -Module "Z5_Utilities" -PassThru
                    if ($killRes.Killed -gt 0) {
                        Write-GUI "    [OK] Flushed active process ($procName) from memory."
                    }
                    if ($killRes.Failed -gt 0) {
                        Write-GUI "    [!] Active process ($procName) could not be terminated ($($killRes.Failed) denied); lock will apply on next launch."
                    }
                    $policyChanged = $true
                } else {
                    $itemRemoved = $false

                    $srpSubNames = & $getHklmSubKeyNames $srpPaths
                    if ($null -ne $srpSubNames) {
                        foreach ($subChild in $srpSubNames) {
                            $subPath  = Join-Path -Path $srpPaths -ChildPath $subChild
                            $itemData = (Get-ItemProperty -LiteralPath $subPath -Name "ItemData" -ErrorAction SilentlyContinue).ItemData
                            if ($subChild -eq $guid -or $itemData -eq $target.TargetPath) {
                                Remove-UltixRegItem -Path $subPath -Module "Z5_Utilities"
                                $itemRemoved   = $true
                                $policyChanged = $true
                            }
                        }
                    }

                    if (Test-Path -LiteralPath $ifeoKey) {
                        if (Test-Path -LiteralPath $filterSubKey) {
                            Remove-UltixRegItem -Path $filterSubKey -IgnoreMissing -Module "Z5_Utilities"
                            $itemRemoved   = $true
                            $policyChanged = $true
                        }

                        $isManaged = (Get-ItemProperty -LiteralPath $ifeoKey -Name "WinUltixManaged" -ErrorAction SilentlyContinue).WinUltixManaged
                        $dbgVal    = (Get-ItemProperty -LiteralPath $ifeoKey -Name "Debugger" -ErrorAction SilentlyContinue).Debugger
                        if ($isManaged -eq 1 -or $dbgVal -match "systray\.exe") {
                            if (-not $target.IsCustom -or $dbgVal -match "systray\.exe") {
                                Remove-UltixRegItem -Path $ifeoKey -Name "Debugger" -IgnoreMissing -Module "Z5_Utilities"
                            }
                            $remainingSubNames = & $getHklmSubKeyNames $ifeoKey
                            $remSubCount       = if ($null -ne $remainingSubNames) { $remainingSubNames.Count } else { -1 }

                            if ($remSubCount -eq 0) {
                                Remove-UltixRegItem -Path $ifeoKey -Name "UseFilter" -IgnoreMissing -Module "Z5_Utilities"
                                Remove-UltixRegItem -Path $ifeoKey -Name "WinUltixManaged" -IgnoreMissing -Module "Z5_Utilities"
                            }

                            $remainingProps = Get-UltixRegValueMap -Path $ifeoKey
                            if ($remSubCount -eq 0 -and $remainingProps.Count -eq 0) {
                                Remove-UltixRegItem -Path $ifeoKey -IgnoreMissing -Module "Z5_Utilities"
                            }
                            $itemRemoved   = $true
                            $policyChanged = $true
                        }
                    }

                    if ($itemRemoved) {
                        Write-GUI "    [OK] SRP & IFEO restriction rules purged from registry."
                    } else {
                        Write-GUI "    [SKIPPED] No active SRP/IFEO lock found for this target (already unlocked)."
                    }
                }
            } catch {
                $errorCount++
                Write-GUI "    [ERROR] Failed to modify execution lock ($($item.UIDisplayName)): $($_.Exception.Message)"
            }
        }

        if ($Op -eq 'Revert' -and (Test-Path -LiteralPath $srpPaths)) {
            $remainingSrpNames = & $getHklmSubKeyNames $srpPaths
            if ($null -ne $remainingSrpNames -and $remainingSrpNames.Count -eq 0) {
                try {
                    Remove-UltixRegItem -Path $srpRoot -IgnoreMissing -Module "Z5_Utilities"
                } catch {
                    $errorCount++
                    Write-GUI "    [ERROR] Failed to remove empty Safer root key: $($_.Exception.Message)"
                }
            }
        }

        if ($Op -eq 'Revert' -and $ClearCustomRoster) {
            if ($errorCount -eq 0) {
                $customSrpKey = "HKLM:\SOFTWARE\WinUltix\SRP"
                if (Test-Path -LiteralPath $customSrpKey) {
                    try {
                        Remove-UltixRegItem -Path $customSrpKey -IgnoreMissing -Module "Z5_Utilities"
                        $customRosterCleared = $true
                    } catch {
                        $errorCount++
                        Write-GUI "    [ERROR] Failed to purge custom SRP roster ($customSrpKey): $($_.Exception.Message)"
                    }
                }
            } else {
                Write-GUI "    [!] Retained custom SRP roster (HKLM:\SOFTWARE\WinUltix\SRP) because $errorCount revert error(s) occurred."
            }
        }

        $exitCode = $null
        if ($policyChanged) {
            Write-GUI " -> Refreshing Safer API policy tokens (gpupdate.exe /force in background)..."
            if ($null -ne $UltixSync) { $UltixSync.Progress = 85 }
            try {
                $exitCode = Invoke-UltixExe -FilePath "gpupdate.exe" -Arguments @("/force") -Module "Z5_Utilities"
                if ($exitCode -ne 0) {
                    $gpUpdateFailed = $true
                    $errorCount++
                    Write-GUI "    [ERROR] gpupdate.exe /force failed (ExitCode: $exitCode). Safer API tokens may require sign-out or reboot."
                }
            } catch {
                $gpUpdateFailed = $true
                $errorCount++
                Write-GUI "    [ERROR] Failed to execute gpupdate.exe /force: $($_.Exception.Message)"
            }
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
        return [PSCustomObject]@{
            UltixSrpResult      = $true
            PolicyChanged       = $policyChanged
            ExitCode            = $exitCode
            GpUpdateFailed      = $gpUpdateFailed
            ErrorCount          = $errorCount
            CustomRosterCleared = $customRosterCleared
            Operation           = $Op
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $res = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixSrpResult"
        if ($null -ne $res) {
            if ($res.PolicyChanged -and -not $res.GpUpdateFailed -and $res.ExitCode -eq 0) {
                Write-GUI "    [OK] Kernel IFEO and AuthZ policy tokens updated (ExitCode: $($res.ExitCode))."
            }
            if ($res.CustomRosterCleared) {
                Write-GUI "    [OK] Custom SRP+IFEO tracking roster (HKLM:\SOFTWARE\WinUltix\SRP) purged."
            }
            if ($res.ErrorCount -gt 0) {
                Write-GUI " -> [!] Execution lock operation finished with $($res.ErrorCount) error(s) ($Operation)."
            } elseif ($res.PolicyChanged) {
                Write-GUI " -> Execution lock operation completed ($Operation)."
            } else {
                Write-GUI " -> [SKIPPED] Execution lock operation finished ($Operation - no active locks changed)."
            }
        } else {
            Write-GUI " -> Execution lock operation completed ($Operation)."
        }
        if ($null -eq $UltixSync) {
            Write-GUI ""
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z5: DNS ENFORCER (ZERO-WMI .NET ADAPTER DISCOVERY + IPV4/IPV6 + NATIVE DOH)
# ------------------------------------------
function Set-CustomDNS {
    param(
        [Parameter(Mandatory=$true)][string]$Provider,
        [bool]$EnableDoH = $true,
        [bool]$EnableIPv6 = $true,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )

    Write-GUI " -> Applying DNS profile '$Provider' (DoH: $EnableDoH, IPv6: $EnableIPv6)..."
    Update-Progress 20

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($Provider, $EnableDoH, $EnableIPv6) -ScriptBlock {
        param([string]$TargetProvider, [bool]$UseDoH, [bool]$UseIPv6)

        $normIp = {
            param([string]$Addr)
            $parsed = $null
            if ([System.Net.IPAddress]::TryParse($Addr, [ref]$parsed)) { return $parsed.ToString() }
            return $Addr.Trim().ToLowerInvariant()
        }

        $dnsCatalog = Get-UltixDnsCatalog
        $isDhcp     = ($TargetProvider -eq "Default (DHCP)")
        $cfg        = if (-not $isDhcp -and $dnsCatalog.Contains($TargetProvider)) { $dnsCatalog[$TargetProvider] } else { $null }
        if (-not $isDhcp -and $null -eq $cfg) {
            Write-GUI " [ERROR] Unknown DNS provider profile '$TargetProvider'. Aborting without changes."
            if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
            return [PSCustomObject]@{
                UltixDnsResult     = $true
                Aborted            = $true
                AbortReason        = "Unknown DNS provider '$TargetProvider'"
                AdapterCount       = 0
                ConfiguredAdapters = 0
                ErrorCount         = 1
                IPv4Errors         = 0
                IPv6Errors         = 0
                DoHErrors          = 0
                CacheErrors        = 0
                CacheFlushed       = $false
            }
        }

        # Canonical Zero-WMI routed NIC discovery shared with Update-DNSLabel & Export/Import-WinUltixProfile
        $routedAdapters = @(Get-UltixActiveNetworkAdapters)
        if ($routedAdapters.Count -eq 0) {
            Write-GUI " [ERROR] No active network adapters with a default gateway found. DNS changes aborted."
            if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
            return [PSCustomObject]@{
                UltixDnsResult     = $true
                Aborted            = $true
                AbortReason        = "No active network adapters detected"
                AdapterCount       = 0
                ConfiguredAdapters = 0
                ErrorCount         = 1
                IPv4Errors         = 0
                IPv6Errors         = 0
                DoHErrors          = 0
                CacheErrors        = 0
                CacheFlushed       = $false
            }
        }

        $wellKnownBase = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters\DohWellKnownServers"
        $ifSpecBase    = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters"
        $hasDohCmd     = (
            $null -ne (Get-Command Add-DnsClientDohServerAddress -ErrorAction SilentlyContinue) -and
            $null -ne (Get-Command Set-DnsClientDohServerAddress -ErrorAction SilentlyContinue) -and
            $null -ne (Get-Command Get-DnsClientDohServerAddress -ErrorAction SilentlyContinue)
        )

        $totalErrors        = 0
        $ipv4Errors         = 0
        $ipv6Errors         = 0
        $dohErrors          = 0
        $cacheErrors        = 0
        $configuredAdapters = 0
        $cacheFlushed       = $false

        $existingDohSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        if (-not $isDhcp -and $UseDoH -and $hasDohCmd) {
            try {
                foreach ($dohEntry in @(Get-DnsClientDohServerAddress -ErrorAction Stop)) {
                    if (-not [string]::IsNullOrWhiteSpace($dohEntry.ServerAddress)) {
                        [void]$existingDohSet.Add((& $normIp ([string]$dohEntry.ServerAddress)))
                    }
                }
            } catch {
                $dohErrors++
                $totalErrors++
                Write-GUI " [ERROR] Failed to query existing DnsClient DoH server table: $($_.Exception.Message)"
            }
        }

        $totalNics = $routedAdapters.Count
        $nicIdx    = 0

        foreach ($nicInfo in $routedAdapters) {
            $nicIdx++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = 20 + [int](($nicIdx / $totalNics) * 70)
            }

            $ifIndex     = $nicInfo.InterfaceIndex
            $ifGuid      = $nicInfo.InterfaceGuid
            $ifName      = $nicInfo.InterfaceName
            $nicErrCount = 0

            $dohV4Root = "$ifSpecBase\$ifGuid\DohInterfaceSettings\Doh"
            $dohV6Root = "$ifSpecBase\$ifGuid\DohInterfaceSettings\Doh6"

            foreach ($dohRoot in @($dohV4Root, $dohV6Root)) {
                try {
                    Remove-UltixRegItem -Path $dohRoot -IgnoreMissing -Module "Z5_Utilities"
                } catch {
                    $nicErrCount++
                    $dohErrors++
                    Write-GUI " [ERROR] [$ifName]: Failed to clear previous DoH interface settings ($dohRoot): $($_.Exception.Message)"
                }
            }

            if ($isDhcp) {
                try {
                    [void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses" -Action {
                        Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses -ErrorAction Stop
                    } -SuccessOutput "Reset DNS to DHCP on [$ifName]" -Module "Z5_Utilities")
                    Write-GUI " -> [$ifName]: Reverted IPv4/IPv6 DNS to DHCP and cleared DoH locks."
                } catch {
                    $nicErrCount++
                    $ipv4Errors++
                    Write-GUI " [ERROR] [$ifName]: Failed to reset DNS to DHCP: $($_.Exception.Message)"
                }

                if ($nicErrCount -eq 0) {
                    $configuredAdapters++
                } else {
                    $totalErrors += $nicErrCount
                }
                continue
            }

            $allServers = [System.Collections.Generic.List[string]]::new()
            $v4List     = @($cfg.IPv4)
            $v6List     = @($cfg.IPv6)
            $v4Literal  = ($v4List | ForEach-Object { "'$_'" }) -join ","

            # Flush live NSI IPv6 static DNS before applying IPv4-only targets so Dnscache drops old IPv6 resolvers immediately
            if ((-not $UseIPv6 -or $v6List.Count -eq 0) -and -not [string]::IsNullOrWhiteSpace($nicInfo.StaticNameServerV6)) {
                try {
                    [void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses" -Action {
                        Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ResetServerAddresses -ErrorAction Stop
                    } -SuccessOutput "Cleared live static IPv6 DNS in NSI on [$ifName]" -Module "Z5_Utilities")
                } catch {
                    $nicErrCount++
                    $ipv6Errors++
                    Write-GUI " [ERROR] [$ifName]: Failed to clear live static IPv6 DNS in NSI: $($_.Exception.Message)"
                }
            }

            try {
                [void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses @($v4Literal)" -Action {
                    Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $v4List -ErrorAction Stop
                } -SuccessOutput "Enforced IPv4 DNS ($($v4List -join ', ')) on [$ifName]" -Module "Z5_Utilities")
                foreach ($ip4 in $v4List) { $allServers.Add($ip4) }
            } catch {
                $nicErrCount++
                $ipv4Errors++
                Write-GUI " [ERROR] [$ifName]: Failed to set IPv4 DNS servers: $($_.Exception.Message)"
            }

            if ($UseIPv6 -and $v6List.Count -gt 0) {
                $v6Literal = ($v6List | ForEach-Object { "'$_'" }) -join ","
                try {
                    [void](Invoke-UltixStep -Command "Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses @($v6Literal)" -Action {
                        Set-DnsClientServerAddress -InterfaceIndex $ifIndex -ServerAddresses $v6List -ErrorAction Stop
                    } -SuccessOutput "Enforced IPv6 DNS ($($v6List -join ', ')) on [$ifName]" -Module "Z5_Utilities")
                    foreach ($ip6 in $v6List) { $allServers.Add($ip6) }
                } catch {
                    $nicErrCount++
                    $ipv6Errors++
                    Write-GUI " [ERROR] [$ifName]: Failed to set IPv6 DNS servers (IPv6 stack unbound or unavailable): $($_.Exception.Message)"
                }
            } else {
                if ($UseIPv6 -and $v6List.Count -eq 0) {
                    Write-GUI " [*] [$ifName]: '$TargetProvider' is IPv4-only (no native IPv6 DNS). Cleared static IPv6 override to prevent filter bypass."
                }
                # Fallback: ensure Tcpip6 static NameServer registry value is empty if NSI reset did not reach an unbound IPv6 stack
                $tcp6IfKey = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$ifGuid"
                if (Test-Path -LiteralPath $tcp6IfKey) {
                    $curV6Ns = (Get-ItemProperty -LiteralPath $tcp6IfKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
                    if (-not [string]::IsNullOrWhiteSpace($curV6Ns)) {
                        try {
                            Set-UltixRegValue -Path $tcp6IfKey -Name "NameServer" -Value "" -Type String -Module "Z5_Utilities"
                        } catch {
                            $nicErrCount++
                            $ipv6Errors++
                            Write-GUI " [ERROR] [$ifName]: Failed to clear Tcpip6 static NameServer registry fallback: $($_.Exception.Message)"
                        }
                    }
                }
            }

            if ($allServers.Count -gt 0) {
                Write-GUI " -> [$ifName]: Enforced servers: $($allServers -join ', ')"
            }

            if ($UseDoH) {
                if ($allServers.Count -eq 0) {
                    $nicErrCount++
                    $dohErrors++
                    Write-GUI " [ERROR] [$ifName]: Skipped DoH activation because no DNS servers were enforced on this adapter."
                } else {
                    $nicDohErrors    = 0
                    $dohAppliedCount = 0

                    foreach ($ip in $allServers) {
                        $ipDohFailed = $false
                        $normTarget  = & $normIp $ip

                        if ($hasDohCmd) {
                            $isExistingDoh = $existingDohSet.Contains($normTarget)
                            $dohCmdText    = if ($isExistingDoh) {
                                "Set-DnsClientDohServerAddress -ServerAddress '$ip' -DohTemplate '$($cfg.Template)' -AllowFallbackToUdp `$true -AutoUpgrade `$true"
                            } else {
                                "Add-DnsClientDohServerAddress -ServerAddress '$ip' -DohTemplate '$($cfg.Template)' -AllowFallbackToUdp `$true -AutoUpgrade `$true"
                            }
                            try {
                                [void](Invoke-UltixStep -Command $dohCmdText -Action {
                                    if ($isExistingDoh) {
                                        [void](Set-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $cfg.Template -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop)
                                        "Updated DoH template for $ip"
                                    } else {
                                        [void](Add-DnsClientDohServerAddress -ServerAddress $ip -DohTemplate $cfg.Template -AllowFallbackToUdp $true -AutoUpgrade $true -ErrorAction Stop)
                                        "Added DoH template for $ip"
                                    }
                                } -SuccessOutput "Configured DoH template for $ip" -Module "Z5_Utilities")
                                [void]$existingDohSet.Add($normTarget)
                            } catch {
                                $ipDohFailed = $true
                                $nicDohErrors++
                                $nicErrCount++
                                $dohErrors++
                                Write-GUI " [ERROR] [$ifName]: Failed to register DoH template via DnsClient cmdlet for ${ip}: $($_.Exception.Message)"
                            }
                        }

                        $wkKey = "$wellKnownBase\$ip"
                        try {
                            Set-UltixRegValue -Path $wkKey -Name "Template" -Value $cfg.Template -Type String -Module "Z5_Utilities"
                        } catch {
                            $ipDohFailed = $true
                            $nicDohErrors++
                            $nicErrCount++
                            $dohErrors++
                            Write-GUI " [ERROR] [$ifName]: Failed to write DohWellKnownServers template for ${ip}: $($_.Exception.Message)"
                        }

                        $isV6         = ($ip -match ":")
                        $targetDohKey = if ($isV6) { "$dohV6Root\$ip" } else { "$dohV4Root\$ip" }
                        try {
                            Set-UltixRegValue -Path $targetDohKey -Name "DohFlags" -Value ([uint64]1) -Type QWord -Module "Z5_Utilities"
                        } catch {
                            $ipDohFailed = $true
                            $nicDohErrors++
                            $nicErrCount++
                            $dohErrors++
                            Write-GUI " [ERROR] [$ifName]: Failed to enforce DohFlags for ${ip}: $($_.Exception.Message)"
                        }

                        if (-not $ipDohFailed) {
                            $dohAppliedCount++
                        }
                    }

                    if ($nicDohErrors -eq 0 -and $dohAppliedCount -eq $allServers.Count) {
                        if ($hasDohCmd) {
                            Write-GUI "    [+] Native DoH encryption activated ($($cfg.Template))."
                        } else {
                            Write-GUI "    [*] [$ifName]: Native DoH cmdlets unavailable on this Windows build (Win11+ required); wrote DoH registry policies only."
                        }
                    } else {
                        Write-GUI "    [!] Native DoH activation incomplete on [$ifName] ($dohAppliedCount/$($allServers.Count) server(s) configured; $nicDohErrors error(s))."
                    }
                }
            }

            if ($nicErrCount -eq 0 -and $allServers.Count -gt 0) {
                $configuredAdapters++
            } else {
                $totalErrors += $nicErrCount
            }
        }

        try {
            [void](Invoke-UltixStep -Command "Clear-DnsClientCache" -Action {
                Clear-DnsClientCache -ErrorAction Stop
            } -SuccessOutput "Flushed DNS resolver cache" -Module "Z5_Utilities")
            $cacheFlushed = $true
        } catch {
            $cacheErrors++
            $totalErrors++
            Write-GUI " [ERROR] Failed to flush DNS resolver cache: $($_.Exception.Message)"
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
        return [PSCustomObject]@{
            UltixDnsResult     = $true
            Aborted            = $false
            AbortReason        = ""
            AdapterCount       = $totalNics
            ConfiguredAdapters = $configuredAdapters
            ErrorCount         = $totalErrors
            IPv4Errors         = $ipv4Errors
            IPv6Errors         = $ipv6Errors
            DoHErrors          = $dohErrors
            CacheErrors        = $cacheErrors
            CacheFlushed       = $cacheFlushed
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        if ($null -eq $UltixSync) { Update-DNSLabel }
        $trail = if ($null -eq $UltixSync) { "`n" } else { "" }
        $res = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixDnsResult"
        if ($null -eq $res) {
            Write-GUI " -> [!] DNS configuration finished with an unknown result state.$trail"
            return
        }
        if ($res.Aborted) {
            Write-GUI " -> [!] DNS configuration aborted: $($res.AbortReason).$trail"
            return
        }
        if ($res.ErrorCount -gt 0) {
            $layerParts = [System.Collections.Generic.List[string]]::new()
            if ($res.IPv4Errors -gt 0)  { $layerParts.Add("IPv4: $($res.IPv4Errors)") }
            if ($res.IPv6Errors -gt 0)  { $layerParts.Add("IPv6: $($res.IPv6Errors)") }
            if ($res.DoHErrors -gt 0)   { $layerParts.Add("DoH: $($res.DoHErrors)") }
            if ($res.CacheErrors -gt 0) { $layerParts.Add("Cache: $($res.CacheErrors)") }
            $breakdown = if ($layerParts.Count -gt 0) { " [$($layerParts -join ', ')]" } else { "" }
            Write-GUI " -> [!] DNS configuration finished with $($res.ErrorCount) error(s) across $($res.AdapterCount) adapter(s)$breakdown.$trail"
        } else {
            Write-GUI " -> DNS configuration completed across $($res.ConfiguredAdapters)/$($res.AdapterCount) adapter(s) and resolver cache flushed.$trail"
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z5: CLASSIC APPLETS
# ------------------------------------------
function Start-ClassicNet {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'ncpa.cpl'" -Action {
            Start-Process "ncpa.cpl" -ErrorAction Stop
        } -SuccessOutput "Launched Network Connections (ncpa.cpl)" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Network Connections (ncpa.cpl): $($_.Exception.Message)`n"
    }
}
function Start-ClassicApps {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'appwiz.cpl'" -Action {
            Start-Process "appwiz.cpl" -ErrorAction Stop
        } -SuccessOutput "Launched Programs and Features (appwiz.cpl)" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Programs and Features (appwiz.cpl): $($_.Exception.Message)`n"
    }
}
function Start-ClassicSound {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'mmsys.cpl'" -Action {
            Start-Process "mmsys.cpl" -ErrorAction Stop
        } -SuccessOutput "Launched Sound Properties (mmsys.cpl)" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Sound Properties (mmsys.cpl): $($_.Exception.Message)`n"
    }
}
function Start-ClassicPrinters {
    $shellUri = "shell:::{26EE0668-A00A-44D7-9371-BEB064C98683}\0\::{A8A91A66-3A7D-4424-8D24-04E180695C7A}"
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'explorer.exe' -ArgumentList '$shellUri'" -Action {
            Start-Process "explorer.exe" -ArgumentList $shellUri -ErrorAction Stop
        } -SuccessOutput "Launched Win32 Devices and Printers" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Win32 Devices and Printers: $($_.Exception.Message)`n"
    }
}
function Start-ClassicSysProp {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'SystemPropertiesAdvanced.exe'" -Action {
            Start-Process "SystemPropertiesAdvanced.exe" -ErrorAction Stop
        } -SuccessOutput "Launched Advanced System Properties" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Advanced System Properties: $($_.Exception.Message)`n"
    }
}
function Start-ClassicPower {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'powercfg.cpl'" -Action {
            Start-Process "powercfg.cpl" -ErrorAction Stop
        } -SuccessOutput "Launched Power Options (powercfg.cpl)" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Power Options (powercfg.cpl): $($_.Exception.Message)`n"
    }
}
function Start-ClassicGpoOrReg {
    try {
        if ([System.IO.File]::Exists("$env:windir\System32\gpedit.msc")) {
            $gpoPath = "$env:windir\System32\gpedit.msc"
            [void](Invoke-UltixStep -Command "Start-Process 'mmc.exe' -ArgumentList '`"$gpoPath`"'" -Action {
                Start-Process "mmc.exe" -ArgumentList "`"$gpoPath`"" -ErrorAction Stop
            } -SuccessOutput "Launched Local Group Policy Editor (gpedit.msc)" -Module "Z5_Utilities")
        } else {
            [void](Invoke-UltixStep -Command "Start-Process 'regedit.exe'" -Action {
                Start-Process "regedit.exe" -ErrorAction Stop
            } -SuccessOutput "Launched Registry Editor (regedit.exe)" -Module "Z5_Utilities")
        }
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Group Policy / Registry Editor: $($_.Exception.Message)`n"
    }
}
function Start-ClassicCompMgmt {
    try {
        [void](Invoke-UltixStep -Command "Start-Process 'compmgmt.msc'" -Action {
            Start-Process "compmgmt.msc" -ErrorAction Stop
        } -SuccessOutput "Launched Computer Management (compmgmt.msc)" -Module "Z5_Utilities")
    } catch {
        Write-GUI " -> [ERROR] Failed to launch Computer Management (compmgmt.msc): $($_.Exception.Message)`n"
    }
}

# ------------------------------------------
# Z5: UI INITIALIZATION (SECURITY, PRIVACY, DNS & APPLETS)
# ------------------------------------------
function Initialize-Z5UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tabSec = New-Object System.Windows.Forms.TabPage
    $tabSec.Text = "Security"
    $tabSec.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    $invokeSecReg = ({
        param(
            [string]$ScannerFn,
            [string]$CategoryName,
            [string]$ModalTitle,
            [string]$AuditHeader,
            [switch]$AuditOnly
        )
        Invoke-UltixAuditFlow `
            -ScannerFunction $ScannerFn `
            -AuditLabel $AuditHeader `
            -ModalTitle $ModalTitle `
            -ModalDescription "Select security & privacy policies to apply or revert." `
            -ExecutorFunction "Invoke-ApplyRegistry" `
            -ExecutorExtraParams @{
                CategoryName = $CategoryName
                Module       = "Z5_Utilities"
            } `
            -ControlsToDisable $allTabButtons.ToArray() `
            -AuditOnly:$AuditOnly.IsPresent `
            -AuditPrefix "To Optimize" `
            -EnableRevert
    }.GetNewClosure())

    # 1. Privacy & Background Apps (AppPrivacy)
    $rowPrivacy = New-UltixActionRow -Parent $tabSec -Y 20 -MainRGB @(55, 58, 64) `
        -Text "Privacy & Background Apps (AppPrivacy)" `
        -Description "Blocks OS telemetry, locks 28 UWP background permissions (Camera, Mic, Location, Contacts), disables Edge background boost, and stops ContentDeliveryManager." `
        -AuditDescription "AUDIT: Checks the registry for telemetry, UWP AppPrivacy, Edge, and ContentDeliveryManager blocks." `
        -OnClick ({ & $invokeSecReg "Get-RegState_Privacy" "Privacy" "WinUltix - Privacy & AppPrivacy Policies" "Privacy Policies" }.GetNewClosure()) `
        -OnAudit ({ & $invokeSecReg "Get-RegState_Privacy" "Privacy" "WinUltix - Privacy & AppPrivacy Policies" "Privacy Policies" -AuditOnly }.GetNewClosure())

    # 2. Boot, SvcHost & WPBT (BIOS/UEFI Block)
    $rowBoot = New-UltixActionRow -Parent $tabSec -Y 70 -MainRGB @(55, 58, 64) `
        -Text "Boot, SvcHost & WPBT (BIOS Block)" `
        -Description "Blocks motherboard BIOS/UEFI binary injection (DisableWpbtExecution), disables Fast Startup hibernation bugs, blocks RDP, and consolidates SvcHost processes." `
        -AuditDescription "AUDIT: Verifies WPBT BIOS block, Fast Startup, SvcHost RAM threshold, and RDP locks." `
        -OnClick ({ & $invokeSecReg "Get-RegState_SystemBoot" "SystemBoot" "WinUltix - Boot & Kernel Security" "Boot & Kernel Security" }.GetNewClosure()) `
        -OnAudit ({ & $invokeSecReg "Get-RegState_SystemBoot" "SystemBoot" "WinUltix - Boot & Kernel Security" "Boot & Kernel Security" -AuditOnly }.GetNewClosure())

    # 3. USB Storage & BadUSB Perimeter Guard
    $rowUsbGuard = New-UltixActionRow -Parent $tabSec -Y 120 -MainRGB @(135, 50, 50) `
        -Text "USB Storage & BadUSB Guard (Lockdown)" `
        -Description "4-Layer USB & MTP perimeter defense: Read-Only Write Protection, Execute-Deny (.exe), Full USBSTOR + UASPStor driver blackout, and Lock-Screen BadUSB/DMA guard." `
        -AuditDescription "AUDIT: Checks USB/MTP Write-Protect, USBSTOR/UASPStor driver states, and Lock-Screen DMA/BadUSB policies." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-UsbSecurityState" -AuditLabel "USB Perimeter Security" -ModalTitle "WinUltix - USB Storage & BadUSB Guard" -ModalDescription "Select USB protection layers to enforce (Apply = Lock, Revert = Unlock to Windows Defaults)." -ExecutorFunction "Invoke-ApplyUsbSecurity" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-UsbSecurityState" -AuditLabel "USB Perimeter Security" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Unlocked"
        }.GetNewClosure())

    # 4. Dual-Layer Execution Blocks (SRP + IFEO Kernel Lock) - Aligned to X = 345 for [?]
    $btnRegSRP = New-UltixButton -Parent $tabSec -X 15 -Y 170 -Width 235 -Height 40 -RGB @(135, 50, 50) `
        -Text "Execution Blocks (SRP + IFEO)" `
        -Description "DUAL-LAYER KERNEL LOCK: Combines Software Restriction Policies (Safer API) with Image File Execution Options (IFEO) to permanently block telemetry or custom .exe files." `
        -OnClick ({
            Invoke-UltixAuditFlow `
                -ScannerFunction "Get-RegState_SRP" `
                -AuditLabel "Dual-Layer Execution Locks (SRP + IFEO)" `
                -ModalTitle "WinUltix - SRP & IFEO Lockdown" `
                -ModalDescription "Select executables to permanently block via OS policies (Apply = Lock, Revert = Unlock)." `
                -ExecutorFunction "Invoke-ApplySRP" `
                -ControlsToDisable $allTabButtons.ToArray() `
                -EnableRevert
        }.GetNewClosure())

    $btnAddSRP = New-UltixButton -Parent $tabSec -X 255 -Y 170 -Width 40 -Height 40 -RGB @(45, 95, 60) `
        -Text "+" `
        -Description "ADD CUSTOM TARGET: Browse for an .exe file to add to your custom SRP+IFEO block list." `
        -OnClick ({
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Filter = "Executables (*.exe)|*.exe"
            $dlg.Title = "Select Executable to Block (SRP+IFEO)"
            $dlg.InitialDirectory = "$env:ProgramFiles"
            try {
                if ($dlg.ShowDialog($global:form) -eq [System.Windows.Forms.DialogResult]::OK) {
                    $fullPath = [System.IO.Path]::GetFullPath($dlg.FileName)
                    $exeName  = [System.IO.Path]::GetFileName($fullPath)
                    $protectedCoreBins = '^(?i)(ntoskrnl|winload|bootmgr|explorer|svchost|lsass|csrss|smss|wininit|winlogon|userinit|logonui|consent|credentialuibroker|services|dwm|fontdrvhost|sihost|taskhostw|runtimebroker|startmenuexperiencehost|shellexperiencehost|conhost|cmd|powershell|pwsh|regedit|mmc|taskmgr|systray|gpupdate|rundll32|dllhost|msiexec|dism|sfc|sc|net|net1|icacls|bcdedit|msmpeng|nissrv|securityhealthservice|smartscreen|WinUltix)\.exe$'
                    if ($exeName -match $protectedCoreBins) {
                        [System.Windows.Forms.MessageBox]::Show("Blocking core Windows shell, security, or kernel binary '$exeName' is forbidden to prevent OS lockout.", "WinUltix - Safety Guard", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        return
                    }

                    $regKey   = "HKLM:\SOFTWARE\WinUltix\SRP"
                    $valLabel = $exeName

                    $existingMap = Get-UltixRegValueMap -Path $regKey
                    if ($existingMap.Count -gt 0) {
                        foreach ($kvp in $existingMap.GetEnumerator()) {
                            if ([string]::Equals([string]$kvp.Value, $fullPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                                Write-GUI " -> Custom SRP+IFEO target already registered: $($kvp.Key) ($fullPath)`n"
                                return
                            }
                        }
                        $existingNames = @($existingMap.Keys)
                        if ($existingNames -contains $valLabel) {
                            $parentFolder = [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($fullPath))
                            $baseAlias    = if (-not [string]::IsNullOrWhiteSpace($parentFolder)) { "$exeName ($parentFolder)" } else { "$exeName #2" }
                            $valLabel     = $baseAlias
                            $suffixIdx    = 2
                            while ($existingNames -contains $valLabel) {
                                $valLabel = "$baseAlias #$suffixIdx"
                                $suffixIdx++
                            }
                        }
                    }

                    Set-UltixRegValue -Path $regKey -Name $valLabel -Value $fullPath -Type String -Module "Z5_Utilities"
                    Write-GUI " -> Added custom SRP+IFEO target: $valLabel ($fullPath)`n"
                }
            } catch {
                Write-GUI " -> [ERROR] Failed to register custom SRP+IFEO target: $($_.Exception.Message)`n"
            } finally {
                $dlg.Dispose()
            }
        }.GetNewClosure())

    $btnClrSRP = New-UltixButton -Parent $tabSec -X 300 -Y 170 -Width 40 -Height 40 -RGB @(55, 58, 64) `
        -Text "-" `
        -Description "CLEAR CUSTOM TARGETS: Unlocks any active custom SRP+IFEO blocks and purges the custom tracking list." `
        -OnClick ({
            $regKey = "HKLM:\SOFTWARE\WinUltix\SRP"
            if (-not (Test-Path -LiteralPath $regKey)) {
                Write-GUI " -> Custom SRP+IFEO roster is already empty.`n"
                return
            }

            # Keep HKLM:\SOFTWARE\WinUltix\SRP intact until Invoke-ApplySRP completes Revert with 0 errors
            $customItems = @(Get-RegState_SRP | Where-Object { $_.ActionData.IsCustom -eq $true })

            if ($customItems.Count -gt 0) {
                Write-GUI " -> Reverting $($customItems.Count) custom SRP+IFEO rule(s) before purging custom roster..."
                Invoke-ApplySRP -SelectedItems $customItems -Operation "Revert" -ControlsToDisable $allTabButtons.ToArray() -ClearCustomRosterOnSuccess
            } else {
                try {
                    Remove-UltixRegItem -Path $regKey -IgnoreMissing -Module "Z5_Utilities"
                    Write-GUI " -> Empty custom SRP+IFEO tracking database purged.`n"
                } catch {
                    Write-GUI " -> [ERROR] Failed to purge empty custom SRP+IFEO tracking key: $($_.Exception.Message)`n"
                }
            }
        }.GetNewClosure())

    $btnAudSRP = New-UltixButton -Parent $tabSec -X 345 -Y 170 -Width 40 -Height 40 -RGB @(72, 76, 82) `
        -Text "?" `
        -Description "AUDIT: Verifies active Software Restriction Policies (SRP) and IFEO kernel locks." `
        -OnClick ({
            Invoke-UltixAuditFlow `
                -ScannerFunction "Get-RegState_SRP" `
                -AuditLabel "Dual-Layer Execution Locks (SRP + IFEO)" `
                -ControlsToDisable $allTabButtons.ToArray() `
                -AuditOnly `
                -AuditPrefix "To Block"
        }.GetNewClosure())

    # 5. Hardened DNS, Parental Control & Native DoH Enforcer (IPv4 + IPv6)
    $dnsCatalogRef = Get-UltixDnsCatalog
    $dnsUiState    = @{ LastPreview = "" }

    $z5LocalFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
    $dnsComboFont = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $dnsBadgeFont = New-Object System.Drawing.Font("Consolas", 8.5, [System.Drawing.FontStyle]::Bold)
    $dnsCheckFont = New-Object System.Drawing.Font("Segoe UI", 9.0)
    $dnsLabelFont = New-Object System.Drawing.Font("Consolas", 8.75, [System.Drawing.FontStyle]::Bold)
    $z5LocalFonts.AddRange([System.Drawing.Font[]]@($dnsComboFont, $dnsBadgeFont, $dnsCheckFont, $dnsLabelFont))

    $tabSec.Add_Disposed({
        foreach ($f in $z5LocalFonts) {
            if ($null -ne $f) { $f.Dispose() }
        }
    }.GetNewClosure())

    $lblDNS = New-Object System.Windows.Forms.Label
    $lblDNS.Text = "Hardened DNS, Parental Control & Native DoH"
    $lblDNS.AccessibleName = "SectionHeader"
    $lblDNS.UseMnemonic = $false
    $lblDNS.Location = New-Object System.Drawing.Point(15, 224)
    $lblDNS.Size = New-Object System.Drawing.Size(370, 20)
    $lblDNS.ForeColor = [System.Drawing.Color]::DarkGray
    $lblDNS.Font = Get-UltixFont -Role "SectionHeader"

    $comboDNS = New-Object System.Windows.Forms.ComboBox
    $comboDNS.Location = New-Object System.Drawing.Point(15, 247)
    $comboDNS.Size = New-Object System.Drawing.Size(260, 28)
    $comboDNS.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
    $comboDNS.ForeColor = [System.Drawing.Color]::White
    $comboDNS.DropDownStyle = "DropDownList"
    $comboDNS.DrawMode = [System.Windows.Forms.DrawMode]::OwnerDrawFixed
    $comboDNS.ItemHeight = 22
    $comboDNS.IntegralHeight = $false
    $comboDNS.MaxDropDownItems = $dnsCatalogRef.Count
    $comboDNS.DropDownHeight = [math]::Min(410, ($dnsCatalogRef.Count * 22) + 8)
    $comboDNS.DropDownWidth = 480
    $comboDNS.Font = $dnsComboFont
    $comboDNS.Items.AddRange([object[]]@($dnsCatalogRef.Keys))
    $comboDNS.SelectedIndex = 0

    $comboDNS.Add_DrawItem({
        param($src, $e)
        if ($e.Index -lt 0 -or $e.Index -ge $src.Items.Count) { return }

        $itemName   = [string]$src.Items[$e.Index]
        $isEditBox  = (($e.State -band [System.Windows.Forms.DrawItemState]::ComboBoxEdit) -ne 0)
        $isSelected = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)

        if (-not $isEditBox -and $isSelected -and $dnsUiState.LastPreview -ne $itemName) {
            $dnsUiState.LastPreview = $itemName
            Show-Description (Format-UltixDnsDescription -Provider $itemName)
        }

        $bgColor = if ($isSelected -and -not $isEditBox) {
            [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        } elseif ($isEditBox) {
            [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
        } elseif (($e.Index % 2) -eq 1) {
            [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
        } else {
            [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
        }

        $bgBrush = New-Object System.Drawing.SolidBrush($bgColor)
        try {
            $e.Graphics.FillRectangle($bgBrush, $e.Bounds)
        } finally {
            $bgBrush.Dispose()
        }

        $cfg = if ($dnsCatalogRef.Contains($itemName)) { $dnsCatalogRef[$itemName] } else { $null }
        $nameColor = if ($null -ne $cfg -and $cfg.Category -eq "Parental" -and -not $isEditBox) {
            [System.Drawing.Color]::FromArgb(255, 255, 232, 165)
        } else {
            [System.Drawing.Color]::White
        }

        if ($isEditBox) {
            $editRect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 2), $e.Bounds.Y, [math]::Max(10, $e.Bounds.Width - 4), $e.Bounds.Height)
            [System.Windows.Forms.TextRenderer]::DrawText(
                $e.Graphics, $itemName, $src.Font, $editRect, $nameColor,
                ([System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
            )
            return
        }

        $badgeText  = if ($null -ne $cfg) { [string]$cfg.Badge } else { "" }
        $badgeColor = [System.Drawing.Color]::Silver
        if ($null -ne $cfg) {
            switch ($cfg.Category) {
                "Parental" { $badgeColor = [System.Drawing.Color]::Gold }
                "AdBlock"  { $badgeColor = [System.Drawing.Color]::LightGreen }
                "Security" { $badgeColor = [System.Drawing.Color]::LightSkyBlue }
                "Standard" { $badgeColor = [System.Drawing.Color]::FromArgb(255, 190, 200, 212) }
            }
        }

        $badgeWidth = 175
        $nameRect   = New-Object System.Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, [math]::Max(10, $e.Bounds.Width - $badgeWidth - 12), $e.Bounds.Height)
        $badgeRect  = New-Object System.Drawing.Rectangle(($e.Bounds.Right - $badgeWidth - 6), $e.Bounds.Y, $badgeWidth, $e.Bounds.Height)

        [System.Windows.Forms.TextRenderer]::DrawText(
            $e.Graphics, $itemName, $src.Font, $nameRect, $nameColor,
            ([System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
        )
        if (-not [string]::IsNullOrWhiteSpace($badgeText)) {
            [System.Windows.Forms.TextRenderer]::DrawText(
                $e.Graphics, $badgeText, $dnsBadgeFont, $badgeRect, $badgeColor,
                ([System.Windows.Forms.TextFormatFlags]::Right -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::SingleLine -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
            )
        }
    }.GetNewClosure())

    $chkDoH = New-Object System.Windows.Forms.CheckBox
    $chkDoH.Text = "Enforce Native DNS-over-HTTPS (DoH)"
    $chkDoH.Location = New-Object System.Drawing.Point(15, 280)
    $chkDoH.Size = New-Object System.Drawing.Size(235, 22)
    $chkDoH.Font = $dnsCheckFont
    $chkDoH.ForeColor = [System.Drawing.Color]::LightGray
    $chkDoH.Checked = $true

    $chkIPv6 = New-Object System.Windows.Forms.CheckBox
    $chkIPv6.Text = "Configure IPv6 DNS"
    $chkIPv6.Location = New-Object System.Drawing.Point(255, 280)
    $chkIPv6.Size = New-Object System.Drawing.Size(135, 22)
    $chkIPv6.Font = $dnsCheckFont
    $chkIPv6.ForeColor = [System.Drawing.Color]::LightGray
    $chkIPv6.Checked = $false

    $syncDnsControls = ({
        $selName    = [string]$comboDNS.SelectedItem
        $isStatic   = ($selName -ne "Default (DHCP)")
        $cfg        = if ($dnsCatalogRef.Contains($selName)) { $dnsCatalogRef[$selName] } else { $null }
        $supportsV6 = ($null -ne $cfg -and @($cfg.IPv6).Count -gt 0)

        $chkDoH.Enabled  = $isStatic
        $chkIPv6.Enabled = ($isStatic -and $supportsV6)
        if (-not $supportsV6) { $chkIPv6.Checked = $false }
    }.GetNewClosure())

    $comboDNS.Add_SelectedIndexChanged({
        & $syncDnsControls
        $dnsUiState.LastPreview = [string]$comboDNS.SelectedItem
        Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
    }.GetNewClosure())

    $comboDNS.Add_DropDownClosed({
        $dnsUiState.LastPreview = [string]$comboDNS.SelectedItem
        Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
    }.GetNewClosure())

    $comboDNS.Add_MouseEnter({
        Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
    }.GetNewClosure())

    $comboDNS.Add_MouseLeave({
        if (-not $comboDNS.DroppedDown) { Restore-Log }
    }.GetNewClosure())

    $btnApplyDNS = New-UltixButton -Parent $tabSec -X 285 -Y 247 -Width 100 -Height 28 -RGB @(45, 85, 125) `
        -Text "Apply DNS" `
        -OnClick ({
            Set-CustomDNS -Provider ([string]$comboDNS.SelectedItem) -EnableDoH $chkDoH.Checked -EnableIPv6 $chkIPv6.Checked -ControlsToDisable $allTabButtons.ToArray()
        }.GetNewClosure())

    $btnApplyDNS.Add_MouseEnter({
        Show-Description (Format-UltixDnsDescription -Provider ([string]$comboDNS.SelectedItem))
    }.GetNewClosure())
    $btnApplyDNS.Add_MouseLeave({ Restore-Log })

    $lblCurrentDNS = New-Object System.Windows.Forms.Label
    $lblCurrentDNS.Text = "Current DNS: Reading from active route..."
    $lblCurrentDNS.UseMnemonic = $false
    $lblCurrentDNS.Location = New-Object System.Drawing.Point(15, 305)
    $lblCurrentDNS.Size = New-Object System.Drawing.Size(370, 34)
    $lblCurrentDNS.Font = $dnsLabelFont
    $lblCurrentDNS.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblCurrentDNS.Add_MouseEnter({
        if (-not [string]::IsNullOrWhiteSpace($this.AccessibleDescription)) {
            Show-Description $this.AccessibleDescription
        }
    })
    $lblCurrentDNS.Add_MouseLeave({ Restore-Log })
    Register-UltixDnsLabel -Label $lblCurrentDNS

    # 6. Classic Windows Control Applets (8 Tools)
    $lblClassic = New-Object System.Windows.Forms.Label
    $lblClassic.Text = "Classic Win32 Control & Admin Applets"
    $lblClassic.AccessibleName = "SectionHeader"
    $lblClassic.UseMnemonic = $false
    $lblClassic.Location = New-Object System.Drawing.Point(15, 345)
    $lblClassic.Size = New-Object System.Drawing.Size(370, 20)
    $lblClassic.ForeColor = [System.Drawing.Color]::DarkGray
    $lblClassic.Font = Get-UltixFont -Role "SectionHeader"

    $btnNetCpl = New-UltixButton -Parent $tabSec -X 15 -Y 370 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Network Adapters (ncpa)" `
        -Description "Direct launch of the classic Win32 Network Connections applet (ncpa.cpl)." `
        -OnClick { Start-ClassicNet }

    $btnSndCpl = New-UltixButton -Parent $tabSec -X 205 -Y 370 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Sound Devices (mmsys)" `
        -Description "Direct launch of playback/recording devices and sample rate properties (mmsys.cpl)." `
        -OnClick { Start-ClassicSound }

    $btnAppCpl = New-UltixButton -Parent $tabSec -X 15 -Y 420 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Programs & Features" `
        -Description "Direct launch of the classic Win32 MSI/InstallShield software uninstaller (appwiz.cpl)." `
        -OnClick { Start-ClassicApps }

    $btnPrnCpl = New-UltixButton -Parent $tabSec -X 205 -Y 420 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Devices and Printers" `
        -Description "Bypasses Windows 11 Settings redirect to open the raw Win32 Devices and Printers shell folder." `
        -OnClick { Start-ClassicPrinters }

    $btnSysCpl = New-UltixButton -Parent $tabSec -X 15 -Y 470 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "System Properties (Env)" `
        -Description "Opens Advanced System Properties (Pagefile, Performance Flags, and Environment Variables)." `
        -OnClick { Start-ClassicSysProp }

    $btnPwrCpl = New-UltixButton -Parent $tabSec -X 205 -Y 470 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Power Plans (powercfg)" `
        -Description "Opens the classic Power Options applet to inspect unhidden CPPC parameters." `
        -OnClick { Start-ClassicPower }

    $btnGpoCpl = New-UltixButton -Parent $tabSec -X 15 -Y 520 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Group Policy / RegEdit" `
        -Description "Opens Local Group Policy Editor (gpedit.msc) or falls back to Registry Editor (regedit.exe) on Home SKUs." `
        -OnClick { Start-ClassicGpoOrReg }

    $btnMgmtCpl = New-UltixButton -Parent $tabSec -X 205 -Y 520 -Width 180 -Height 40 -RGB @(55, 58, 64) `
        -Text "Computer Mgmt (MSC)" `
        -Description "Opens Computer Management (compmgmt.msc) for Disk Management, Local Users, Event Viewer, and Device Manager." `
        -OnClick { Start-ClassicCompMgmt }

    foreach ($row in @($rowPrivacy, $rowBoot, $rowUsbGuard)) {
        $allTabButtons.AddRange($row.Controls)
    }
    $allTabButtons.AddRange([System.Windows.Forms.Control[]]@(
        $btnRegSRP, $btnAddSRP, $btnClrSRP, $btnAudSRP,
        $comboDNS, $chkDoH, $chkIPv6, $btnApplyDNS,
        $btnNetCpl, $btnSndCpl, $btnAppCpl, $btnPrnCpl, $btnSysCpl, $btnPwrCpl, $btnGpoCpl, $btnMgmtCpl
    ))

    $tabSec.Controls.AddRange(@(
        $lblDNS, $comboDNS, $chkDoH, $chkIPv6, $lblCurrentDNS, $lblClassic
    ))
    $TabControl.Controls.Add($tabSec)
}