# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z4_SERVICES.PS1 - SERVICES & SYSTEM MODULE
# Z4_Services: Symmetrically revertible Office (Light) and Gaming (Heavy) service profiles, Telemetry Scheduled Tasks lockdown, and 3 interactive managers (System Services, Scheduled Tasks, and Deep Startup Manager).
# ==========================================

# ------------------------------------------
# Z4: AUDIT HELPERS
# ------------------------------------------

function Invoke-ServicesAudit {
    param([Parameter(Mandatory=$true)][array]$Rules)
    
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $total   = $Rules.Count
    $current = 0

    $svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
    try {
        foreach ($rule in $Rules) {
            $current++
            if ($null -ne $UltixSync -and $total -gt 0) {
                $UltixSync.Progress = [int](($current / $total) * 100)
            }

            $currentStart = $null
            $svcType      = $null
            $userFlags    = $null
            if ($null -ne $svcRoot) {
                $svcKey = $svcRoot.OpenSubKey($rule.Name, $false)
                if ($null -ne $svcKey) {
                    try {
                        $currentStart = $svcKey.GetValue("Start", $null)
                        $svcType      = $svcKey.GetValue("Type", $null)
                        $userFlags    = $svcKey.GetValue("UserServiceFlags", $null)
                    } finally {
                        $svcKey.Dispose()
                    }
                }
            }

            $isDetected = ($null -ne $currentStart -and [int]$currentStart -ne [int]$rule.ExpectedStart)
            if (-not $isDetected -and [int]$rule.ExpectedStart -eq 4 -and $null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0)) {
                if ($null -ne $userFlags -and [int]$userFlags -ne 0) {
                    $isDetected = $true
                }
            }

            $results.Add([PSCustomObject]@{
                UIDisplayName = $rule.UIDisplayName
                IsDetected    = $isDetected
                OptIn         = [bool]$rule.OptIn
                ActionData    = $rule
            })
        }
    } finally {
        if ($null -ne $svcRoot) { $svcRoot.Dispose() }
    }

    return @($results)
}

function Test-UltixTaskAdminWritable {
    param(
        [Parameter(Mandatory=$true)][string]$TaskPath,
        [Parameter(Mandatory=$true)][string]$TaskName
    )

    $relPath = ($TaskPath.Trim('\') + "\" + $TaskName).TrimStart('\')
    $subPath = "SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree\$relPath"

    try {
        $treeKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($subPath, $false)
        if ($null -ne $treeKey) {
            try {
                [byte[]]$sdBytes = $treeKey.GetValue("SD", $null)
                if ($null -ne $sdBytes -and $sdBytes.Length -ge 20) {
                    $rawSd = New-Object System.Security.AccessControl.RawSecurityDescriptor($sdBytes, 0)
                    if ($null -ne $rawSd.DiscretionaryAcl) {
                        $targetSids    = @("S-1-5-32-544", "S-1-5-32-545", "S-1-5-11", "S-1-1-0")
                        # KEY_SET_VALUE(0x2) | KEY_CREATE_SUB_KEY(0x4) | DELETE(0x10000) | WRITE_DAC(0x40000) | WRITE_OWNER(0x80000) | GENERIC_WRITE(0x40000000) | GENERIC_ALL(0x10000000)
                        $writeDelMask  = 0x500D0006
                        $adminWritable = $false

                        # Pass 1: Honor canonical AccessDenied ACEs (AceQualifier 1) before AccessAllowed
                        foreach ($ace in $rawSd.DiscretionaryAcl) {
                            if ([int]$ace.AceQualifier -eq 1 -and $ace.SecurityIdentifier.Value -in $targetSids) {
                                if (($ace.AccessMask -band $writeDelMask) -ne 0) {
                                    return $false
                                }
                            }
                        }

                        # Pass 2: Verify AccessAllowed ACEs (AceQualifier 0)
                        foreach ($ace in $rawSd.DiscretionaryAcl) {
                            if ([int]$ace.AceQualifier -eq 0 -and $ace.SecurityIdentifier.Value -in $targetSids) {
                                if (($ace.AccessMask -band $writeDelMask) -ne 0) {
                                    $adminWritable = $true
                                    break
                                }
                            }
                        }
                        if (-not $adminWritable) { return $false }
                    }
                }
            } finally {
                $treeKey.Dispose()
            }
        }
    } catch { }

    return $true
}

# ------------------------------------------
# Z4: SERVICES & TASKS AUDITS (RUNSPACE-SAFE WORKERS)
# ------------------------------------------
function Get-TelemetryTasksState { 
    if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }

    $rules = @(
        @{ UIDisplayName = "Task: CEIP (Customer Experience Improvement Program)"; TaskPath = "\Microsoft\Windows\Customer Experience Improvement Program\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Application Experience (CompatTelRunner / Appraiser)"; TaskPath = "\Microsoft\Windows\Application Experience\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Autochk Proxy & Disk Diagnostic Telemetry"; TaskPath = "\Microsoft\Windows\Autochk\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Disk Diagnostic Data Collector"; TaskPath = "\Microsoft\Windows\DiskDiagnostic\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Windows Feedback & Diagnostics (Siuf)"; TaskPath = "\Microsoft\Windows\Feedback\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Windows Performance Trace & WDI Resolution"; TaskPath = "\Microsoft\Windows\PerformanceTrace\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Windows Error Reporting (QueueReporting)"; TaskPath = "\Microsoft\Windows\Windows Error Reporting\*"; ExpectedState = "Disabled" }
        @{ UIDisplayName = "Task: Xbox Live Game Save Background Sync"; TaskPath = "\Microsoft\XblGameSave\*"; ExpectedState = "Disabled"; OptIn = $true }
    )
    
    # Exclude core OS AppCompat Shim Database (sysmain.sdb) maintenance tasks protected by TrustedInstaller
    $protectedSdbTasks = '^(?i)(PcaPatchDbTask|SdbinstMergeDbTask)$'

    # Single COM/CIM query instead of querying Get-ScheduledTask repeatedly in a loop
    $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
    if ($null -ne $UltixSync) { $UltixSync.Progress = 70 }
    
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($rule in $rules) {
        $activeTasks = @($allTasks | Where-Object {
            $_.TaskPath -like $rule.TaskPath -and
            $_.TaskName -notmatch $protectedSdbTasks -and
            ($_.State -eq 'Ready' -or $_.State -eq 'Running') -and
            (Test-UltixTaskAdminWritable -TaskPath $_.TaskPath -TaskName $_.TaskName)
        })
        $isDetected = ($activeTasks.Count -gt 0)

        $results.Add([PSCustomObject]@{
            UIDisplayName = $rule.UIDisplayName
            IsDetected    = $isDetected
            OptIn         = [bool]$rule.OptIn
            ActionData    = $rule
        })
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return @($results)
}

function Get-ServicesState_Light {
    $rules = @(
        @{ UIDisplayName = "Telemetry: Connected User Experiences (DiagTrack)"; Name = "DiagTrack"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Telemetry: WAP Push Message Routing (dmwappushservice)"; Name = "dmwappushservice"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Device Inventory Service (InventorySvc)"; Name = "InventorySvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Windows Error Reporting Service (WerSvc)"; Name = "WerSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Problem Reports Control Panel Support (wercplsupport)"; Name = "wercplsupport"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Program Compatibility Assistant (PcaSvc)"; Name = "PcaSvc"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Telemetry: Windows Insider Service (wisvc)"; Name = "wisvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Updates: Windows Update Medic Service - Re-enabling requires reboot (WaaSMedicSvc)"; Name = "WaaSMedicSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Maps: Downloaded Maps Manager (MapsBroker)"; Name = "MapsBroker"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Retail: Retail Demo Service (RetailDemo)"; Name = "RetailDemo"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Bloat: Microsoft Wallet Service (WalletService)"; Name = "WalletService"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Mobile: Payments and NFC/SE Manager (SEMgrSvc)"; Name = "SEMgrSvc"; ExpectedStart = 4; DefaultStart = 3 }
    )
    return Invoke-ServicesAudit -Rules $rules
}

function Get-ServicesState_Heavy {
    $rules = @(
        # Core Telemetry, Error Reporting & Compatibility Overhead
        @{ UIDisplayName = "Telemetry: Connected User Experiences (DiagTrack)"; Name = "DiagTrack"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Telemetry: WAP Push Message Routing (dmwappushservice)"; Name = "dmwappushservice"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Device Inventory Service (InventorySvc)"; Name = "InventorySvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Program Compatibility Assistant (PcaSvc)"; Name = "PcaSvc"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Telemetry: Windows Error Reporting Service (WerSvc)"; Name = "WerSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Problem Reports Control Panel Support (wercplsupport)"; Name = "wercplsupport"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Telemetry: Windows Insider Service (wisvc)"; Name = "wisvc"; ExpectedStart = 4; DefaultStart = 3 }

        # Diagnostics, Performance Logs & SRUM Disk I/O Elimination
        @{ UIDisplayName = "Diagnostics: Diagnostic Policy Service - Stops SRUM disk logging (DPS)"; Name = "DPS"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Diagnostics: Diagnostic Service Host (WdiServiceHost)"; Name = "WdiServiceHost"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Diagnostics: Diagnostic System Host (WdiSystemHost)"; Name = "WdiSystemHost"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Diagnostics: Performance Logs & Alerts (pla)"; Name = "pla"; ExpectedStart = 4; DefaultStart = 3 }

        # Updates, Edge Updaters & Delivery Optimization
        @{ UIDisplayName = "Updates: Windows Update Medic Service - Re-enabling requires reboot (WaaSMedicSvc)"; Name = "WaaSMedicSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Updates: Delivery Optimization P2P - Used by WinGet/Store; re-enabling requires reboot (DoSvc)"; Name = "DoSvc"; ExpectedStart = 3; DefaultStart = 2; OptIn = $true }
        @{ UIDisplayName = "Edge: Edge Update Service - Required by WinGet for Edge/WebView2 updates (edgeupdate)"; Name = "edgeupdate"; ExpectedStart = 4; DefaultStart = 2; OptIn = $true }
        @{ UIDisplayName = "Edge: Edge Update Service M - Required by WinGet for Edge/WebView2 updates (edgeupdatem)"; Name = "edgeupdatem"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }

        # Memory, Search Indexer, File System & Backup Overhead
        @{ UIDisplayName = "Performance: SysMain / Superfetch - Disables RAM caching (SysMain)"; Name = "SysMain"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Search: Windows Search - Disables file indexing (WSearch)"; Name = "WSearch"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "FileSystem: Distributed Link Tracking Client (TrkWks)"; Name = "TrkWks"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Backup: Windows File History Service (fhsvc)"; Name = "fhsvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Networking: Offline Files (CscService)"; Name = "CscService"; ExpectedStart = 4; DefaultStart = 3 }

        # Per-User Background Sync & Connected Devices Templates (Stops _LUID session spawns)
        @{ UIDisplayName = "Networking: Connected Devices Platform (CDPSvc)"; Name = "CDPSvc"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Per-User: Connected Devices User Service Template (CDPUserSvc)"; Name = "CDPUserSvc"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Per-User: Sync Host Background Mail/Calendar Template (OneSyncSvc)"; Name = "OneSyncSvc"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Per-User: Contact Data Indexer Template (PimIndexMaintenanceSvc)"; Name = "PimIndexMaintenanceSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Per-User: User Data Storage Template (UnistoreSvc)"; Name = "UnistoreSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Per-User: User Data Access Template (UserDataSvc)"; Name = "UserDataSvc"; ExpectedStart = 4; DefaultStart = 3 }

        # AI, Virtualization & Input Bloat
        @{ UIDisplayName = "AI: Windows AI Fabric Service (WSAIFabricSvc)"; Name = "WSAIFabricSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Virtualization: Windows Subsystem for Linux (WSLService)"; Name = "WSLService"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Input: Microsoft GameInput Service - Disables Game Pass/Xbox controller input (GameInputSvc)"; Name = "GameInputSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Logitech: Lamp Array Service RGB (logi_lamparray_service)"; Name = "logi_lamparray_service"; ExpectedStart = 4; DefaultStart = 3 }

        # Printers, Scanner & Fax Subsystem
        @{ UIDisplayName = "Printers: Print Spooler - Disables all printing (Spooler)"; Name = "Spooler"; ExpectedStart = 4; DefaultStart = 2; OptIn = $true }
        @{ UIDisplayName = "Printers: Print Notify Service (PrintNotify)"; Name = "PrintNotify"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Printers: Fax Service (Fax)"; Name = "Fax"; ExpectedStart = 4; DefaultStart = 3 }

        # Remote Access & Smart Cards
        @{ UIDisplayName = "Remote: Remote Desktop Services (TermService)"; Name = "TermService"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Remote: Remote Registry (RemoteRegistry)"; Name = "RemoteRegistry"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Security: Smart Card Reader Service (SCardSvr)"; Name = "SCardSvr"; ExpectedStart = 4; DefaultStart = 3 }

        # Location, Biometrics, Camera & Sensors
        @{ UIDisplayName = "Location: Geolocation Service (lfsvc)"; Name = "lfsvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Location: Auto Time Zone Updater (tzautoupdate)"; Name = "tzautoupdate"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Maps: Downloaded Maps Manager (MapsBroker)"; Name = "MapsBroker"; ExpectedStart = 4; DefaultStart = 2 }
        @{ UIDisplayName = "Biometrics: Windows Biometric Service - Fingerprint/Hello (WbioSrvc)"; Name = "WbioSrvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Camera: Windows Camera Frame Server - Webcams (FrameServer)"; Name = "FrameServer"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Camera: Windows Camera Frame Server Monitor (FrameServerMonitor)"; Name = "FrameServerMonitor"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Sensors: Sensor Data Service (SensorDataService)"; Name = "SensorDataService"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Sensors: Sensor Service (SensorService)"; Name = "SensorService"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Sensors: Sensor Monitoring Service (SensrSvc)"; Name = "SensrSvc"; ExpectedStart = 4; DefaultStart = 3 }

        # Mobile, NFC, Retail & Hotspot Bloat
        @{ UIDisplayName = "Retail: Retail Demo Service (RetailDemo)"; Name = "RetailDemo"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Bloat: Microsoft Wallet Service (WalletService)"; Name = "WalletService"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Mobile: Payments and NFC/SE Manager (SEMgrSvc)"; Name = "SEMgrSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Mobile: Phone Service (PhoneSvc)"; Name = "PhoneSvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Mobile: Cellular Time Synchronization (autotimesvc)"; Name = "autotimesvc"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Network: Windows Mobile Hotspot Service (icssvc)"; Name = "icssvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Network: WWAN Cellular AutoConfig (WwanSvc)"; Name = "WwanSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Network: Internet Connection Sharing (SharedAccess)"; Name = "SharedAccess"; ExpectedStart = 4; DefaultStart = 3 }

        # Legacy Network Discovery (UPnP / SSDP / NetBIOS)
        @{ UIDisplayName = "Network: SSDP Multicast Discovery (SSDPSRV)"; Name = "SSDPSRV"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Network: UPnP Device Host (upnphost)"; Name = "upnphost"; ExpectedStart = 4; DefaultStart = 3 }
        @{ UIDisplayName = "Network: TCP/IP NetBIOS Helper (lmhosts)"; Name = "lmhosts"; ExpectedStart = 4; DefaultStart = 3 }
        
        # Xbox Background Services
        @{ UIDisplayName = "Xbox: Xbox Live Auth Manager (XblAuthManager)"; Name = "XblAuthManager"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Xbox: Xbox Live Game Save (XblGameSave)"; Name = "XblGameSave"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Xbox: Xbox Live Networking Service (XboxNetApiSvc)"; Name = "XboxNetApiSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
        @{ UIDisplayName = "Xbox: Xbox Accessory Management (XboxGipSvc)"; Name = "XboxGipSvc"; ExpectedStart = 4; DefaultStart = 3; OptIn = $true }
    )
    return Invoke-ServicesAudit -Rules $rules
}

# ------------------------------------------
# Z4: SERVICES & TASKS ENGINE
# ------------------------------------------
function Invoke-ApplyTasks { 
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No tasks selected."; return }

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
        param([array]$Items, [string]$Op)
        
        $total = $Items.Count
        $current = 0
        $actionVerb = if ($Op -eq 'Apply') { "Disabling" } else { "Enabling" }
        $protectedSdbTasks = '^(?i)(PcaPatchDbTask|SdbinstMergeDbTask)$'
        $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
        $totalOk     = 0
        $totalFail   = 0
        $totalTiSkip = 0

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
            }

            $taskRule = $item.ActionData
            $branchTasks = @($allTasks | Where-Object {
                $_.TaskPath -like $taskRule.TaskPath -and
                $_.TaskName -notmatch $protectedSdbTasks
            })

            if ($branchTasks.Count -eq 0) { continue }

            $tiSkippedCount = 0
            $tasks = [System.Collections.Generic.List[object]]::new()
            foreach ($bt in $branchTasks) {
                if (Test-UltixTaskAdminWritable -TaskPath $bt.TaskPath -TaskName $bt.TaskName) {
                    $tasks.Add($bt)
                } else {
                    $tiSkippedCount++
                }
            }

            $okCount   = 0
            $failCount = 0
            foreach ($task in $tasks) {
                $fullTaskId = "$($task.TaskPath)$($task.TaskName)"
                try {
                    if ($Op -eq 'Apply') {
                        [void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'; Disable-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'" -Action {
                            Stop-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction SilentlyContinue | Out-Null
                            Disable-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction Stop | Out-Null
                        } -SuccessOutput "Disabled task: $fullTaskId" -Module "Z4_Services")
                    } else {
                        [void](Invoke-UltixStep -Command "Enable-ScheduledTask -TaskPath '$($task.TaskPath)' -TaskName '$($task.TaskName)'" -Action {
                            Enable-ScheduledTask -TaskName $task.TaskName -TaskPath $task.TaskPath -ErrorAction Stop | Out-Null
                        } -SuccessOutput "Enabled task: $fullTaskId" -Module "Z4_Services")
                    }
                    $okCount++
                } catch {
                    $failCount++
                    if ($null -ne $UltixSync) {
                        $UltixSync.Logs.Enqueue("    [!] Failed on ${fullTaskId}: $($_.Exception.Message)")
                    }
                }
            }

            $totalOk     += $okCount
            $totalFail   += $failCount
            $totalTiSkip += $tiSkippedCount

            if ($null -ne $UltixSync) {
                $tiNote = if ($tiSkippedCount -gt 0) { " ($tiSkippedCount TI-protected skipped)" } else { "" }
                if ($okCount -gt 0 -and $failCount -eq 0) {
                    $UltixSync.Logs.Enqueue("    [OK] Updated $okCount task(s) in $($taskRule.TaskPath)$tiNote")
                } elseif ($okCount -gt 0 -and $failCount -gt 0) {
                    $UltixSync.Logs.Enqueue("    [!] Updated $okCount task(s), failed $failCount task(s) in $($taskRule.TaskPath)$tiNote")
                } elseif ($failCount -gt 0) {
                    $UltixSync.Logs.Enqueue("    [!] Failed $failCount task(s) in $($taskRule.TaskPath)$tiNote")
                } elseif ($tiSkippedCount -gt 0) {
                    $UltixSync.Logs.Enqueue("    [*] Skipped $tiSkippedCount OS-protected task(s) in $($taskRule.TaskPath)")
                }
            }
        }

        return [PSCustomObject]@{
            UltixApplyTasksSummary = $true
            Ok      = $totalOk
            Failed  = $totalFail
            TiSkip  = $totalTiSkip
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixApplyTasksSummary").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $sum) {
            $skipPart = if ($sum.TiSkip -gt 0) { ", $($sum.TiSkip) TI-skipped" } else { "" }
            if ($sum.Failed -gt 0) {
                Write-GUI " -> [!] Telemetry tasks lockdown finished with errors ($Operation): $($sum.Ok) updated, $($sum.Failed) failed$skipPart.`n"
            } else {
                Write-GUI " -> [OK] Telemetry tasks lockdown completed ($Operation): $($sum.Ok) updated$skipPart.`n"
            }
        } else {
            Write-GUI " -> Telemetry tasks lockdown completed ($Operation).`n"
        }
    }.GetNewClosure())
}

function Invoke-ApplyServices {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [Parameter(Mandatory=$true)][string]$ProfileName,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )

    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No services selected."; return }

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $ProfileName, $Operation) -ScriptBlock {
        param([array]$Items, [string]$ProfName, [string]$Op)

        $total       = $Items.Count
        $current     = 0
        $okCount     = 0
        $skipCount   = 0
        $failCount   = 0
        $livePending = 0
        $actionVerb  = if ($Op -eq 'Apply') { "Configuring" } else { "Reverting" }

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
            }

            $svc = $item.ActionData
            $svcRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$($svc.Name)"

            if (-not (Test-Path -LiteralPath $svcRegPath)) {
                if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> Skipping absent service: $($svc.Name)") }
                $skipCount++
                continue
            }

            if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)") }
            $targetValue = if ($Op -eq 'Apply') { $svc.ExpectedStart } else { $svc.DefaultStart }

            if ($null -eq $targetValue -and $Op -eq 'Revert') {
                if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue("    [!] Missing 'DefaultStart' property. Skipping.") }
                $skipCount++
                continue
            }

            try {
                $svcType = (Get-ItemProperty -LiteralPath $svcRegPath -Name "Type" -ErrorAction SilentlyContinue).Type
                $isPerUserTemplate = ($null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0))
                $isPplService      = ($svc.Name -match '^(?i)(WaaSMedicSvc|DoSvc)$')

                # On Revert, restore UserServiceFlags=3 before SCM config sync so Per-User templates can spawn instances
                if ($isPerUserTemplate -and $Op -eq 'Revert') {
                    try {
                        Set-UltixRegValue -Path $svcRegPath -Name "UserServiceFlags" -Value 3 -Type DWord -Module "Z4_Services"
                    } catch {
                        if ($null -ne $UltixSync) {
                            $UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on $($svc.Name): $($_.Exception.Message)")
                        }
                    }
                }

                # Never pass -StartService for 0x40 Per-User templates (SCM does not start templates directly)
                $shouldAutoStart = ($Op -eq 'Revert' -and $targetValue -eq 2 -and -not $isPerUserTemplate)
                Set-ProtectedServiceStart -ServiceName $svc.Name -StartValue $targetValue -StartService:$shouldAutoStart -Module "Z4_Services"

                if ($Op -eq 'Revert' -and $isPplService) {
                    Set-UltixRebootRequired -Reason "Services (TI)"
                }

                # On Apply, lock UserServiceFlags=0 after Start=4 to prevent new per-session spawns
                if ($isPerUserTemplate -and $Op -eq 'Apply') {
                    try {
                        Set-UltixRegValue -Path $svcRegPath -Name "UserServiceFlags" -Value 0 -Type DWord -Module "Z4_Services"
                    } catch {
                        if ($null -ne $UltixSync) {
                            $UltixSync.Logs.Enqueue("    [!] Failed to clear UserServiceFlags on $($svc.Name): $($_.Exception.Message)")
                        }
                    }
                }

                if ($isPerUserTemplate) {
                    $subSvcs = @(Get-Service -Name "$($svc.Name)_*" -ErrorAction SilentlyContinue)
                    try {
                        foreach ($sub in $subSvcs) {
                            Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue $targetValue -Module "Z4_Services"
                        }
                    } finally {
                        foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
                    }
                }

                if ($Op -eq 'Apply') {
                    $stopped = Stop-UltixService -ServiceName $svc.Name -IncludePerUserInstances:$isPerUserTemplate -Module "Z4_Services" -PassThru
                    if (-not $stopped) {
                        $livePending++
                        if ($isPplService) {
                            Set-UltixRebootRequired -Reason "Services (TI)"
                            if ($null -ne $UltixSync) {
                                $UltixSync.Logs.Enqueue("    [!] $($svc.Name) is PPL-protected and could not be stopped live; registry Start=$targetValue saved (reboot required).")
                            }
                        } else {
                            if ($null -ne $UltixSync) {
                                $UltixSync.Logs.Enqueue("    [!] $($svc.Name) could not be stopped live; registry Start=$targetValue saved.")
                            }
                        }
                    }
                }
                $okCount++
            } catch {
                $failCount++
                if ($null -ne $UltixSync) {
                    $UltixSync.Logs.Enqueue("    [!] Failed to modify service $($svc.Name): $($_.Exception.Message)")
                }
            }
        }

        return [PSCustomObject]@{
            UltixApplyServicesSummary = $true
            Ok          = $okCount
            Skipped     = $skipCount
            Failed      = $failCount
            LivePending = $livePending
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixApplyServicesSummary").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $sum) {
            $skipPart = if ($sum.Skipped -gt 0) { ", $($sum.Skipped) skipped" } else { "" }
            $pendPart = if ($sum.LivePending -gt 0) { ", $($sum.LivePending) active until reboot" } else { "" }
            if ($sum.Failed -gt 0) {
                Write-GUI " -> [!] $ProfileName services enforcement finished with errors ($Operation): $($sum.Ok) updated, $($sum.Failed) failed$skipPart$pendPart.`n"
            } else {
                Write-GUI " -> [OK] $ProfileName services enforcement completed ($Operation): $($sum.Ok) updated$skipPart$pendPart.`n"
            }
        } else {
            Write-GUI " -> $ProfileName services enforcement completed ($Operation).`n"
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z4: INTERACTIVE SERVICES, TASKS & STARTUP MANAGERS
# ------------------------------------------
function Get-SystemServicesTable_Worker {
    # Critical kernel/SCM/RPC/Storage/Shell/Security/AppX services protected from modification
    $criticalServices = "^(?i)(RpcSs|DcomLaunch|RpcEptMapper|LSM|SamSs|PlugPlay|EventLog|BFE|mpssvc|nsi|ProfSvc|gpsvc|CryptSvc|TrustedInstaller|WinDefend|WdNisSvc|MpDefenderCoreService|SecurityHealthService|wscsvc|Dhcp|Dnscache|Winmgmt|Schedule|UserManager|CoreMessagingRegistrar|SystemEventsBroker|Power|BrokerInfrastructure|Appinfo|AppXSvc|StateRepository|TextInputManagementService|TimeBrokerSvc|ClipSVC|AppIDSvc|KeyIso|VaultSvc|Netlogon|LanmanWorkstation|LanmanServer|Wcmsvc|NlaSvc|AudioSrv|AudioEndpointBuilder|MMCSS|FontCache|StorSvc|vds|volmgr|partmgr|mountmgr|stornvme|storahci|Ntfs|FltMgr|Tcpip|AFD)$"
    $tiScmProtected   = "^(?i)(WaaSMedicSvc|DoSvc|UsoSvc|wuauserv|BITS|uhssvc)$"

    $svcRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Services", $false)
    $rawServices = @(Get-Service -ErrorAction SilentlyContinue)
    $total = [math]::Max(1, $rawServices.Count)
    $idx = 0
    $svcs = [System.Collections.Generic.List[PSCustomObject]]::new($total)

    try {
        foreach ($s in $rawServices) {
            $idx++
            if ($null -ne $UltixSync -and ($idx % 40 -eq 0 -or $idx -eq $total)) {
                $UltixSync.Progress = [int](($idx / $total) * 100)
            }

            $sName  = $s.Name
            $isCrit = ($sName -match $criticalServices)

            # Fast registry read (~0.01ms) instead of slow Win32 QueryServiceConfig via $s.StartType
            $startCode = $null
            $delayed   = 0
            if ($null -ne $svcRoot) {
                $sKey = $svcRoot.OpenSubKey($sName, $false)
                if ($null -eq $sKey -and $sName -match '^(.+)_[0-9a-fA-F]{2,}$') {
                    $sKey = $svcRoot.OpenSubKey($matches[1], $false)
                }
                if ($null -ne $sKey) {
                    try {
                        $startCode = $sKey.GetValue("Start", $null)
                        $delayed   = $sKey.GetValue("DelayedAutostart", 0)
                    } finally {
                        $sKey.Dispose()
                    }
                }
            }

            $startLabel = switch ($startCode) {
                0 { "Boot" }
                1 { "System" }
                2 { if ($delayed -eq 1) { "Automatic (Delayed)" } else { "Automatic" } }
                3 { "Manual" }
                4 { "Disabled" }
                default { [string]$s.StartType }
            }

            if ($startCode -in @(0, 1)) { $isCrit = $true }
            $isTiProtected = (-not $isCrit) -and ($sName -match $tiScmProtected)
            $startDisp = if ($isCrit) {
                "$startLabel [CRITICAL - LOCKED]"
            } elseif ($isTiProtected) {
                "$startLabel [TI-Protected / Reboot to re-enable]"
            } else {
                $startLabel
            }

            $svcs.Add([PSCustomObject]@{
                Name        = $sName
                DisplayName = $s.DisplayName
                Status      = [string]$s.Status
                StartType   = $startDisp
                RawStart    = if ($null -ne $startCode) { [int]$startCode } else { 3 }
                IsLocked    = $isCrit
            })
        }
    } finally {
        foreach ($s in $rawServices) { if ($null -ne $s) { $s.Dispose() } }
        if ($null -ne $svcRoot) { $svcRoot.Dispose() }
    }

    return @($svcs | Sort-Object Status, Name)
}

function Show-ServicesGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Generating complete system services table (Background Thread)..."
    Update-Progress 20

    $sb = (Get-Command -Name Get-SystemServicesTable_Worker).ScriptBlock
    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$initialSvcs = @($output | Where-Object { $null -ne $_ })

        $modal = New-Object System.Windows.Forms.Form
        $modal.Text = "WinUltix - System Services Manager"
        $modal.Size = New-Object System.Drawing.Size(980, 700)
        $modal.MinimumSize = New-Object System.Drawing.Size(980, 580)
        $modal.StartPosition = "CenterParent"
        $modal.FormBorderStyle = "Sizable"
        $modal.KeyPreview = $true
        $modal.BackColor = [System.Drawing.Color]::FromArgb(255, 26, 27, 30)
        $modal.ForeColor = [System.Drawing.Color]::White
        $modal.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })

        $lblDesc = New-Object System.Windows.Forms.Label
        $lblDesc.Text = "Full live control over Windows Services. 'Start' unlocks Disabled services (TI-Protected services like WaaSMedicSvc/DoSvc require a reboot after re-enabling). Critical OS services (Red) are locked."
        $lblDesc.UseMnemonic = $false
        $lblDesc.Location = New-Object System.Drawing.Point(15, 10)
        $lblDesc.Size = New-Object System.Drawing.Size(935, 38)
        $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
        $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
        $lblDesc.Anchor = 'Top, Left, Right'

        $localFonts   = [System.Collections.Generic.List[System.Drawing.Font]]::new()
        $fntSearchLbl = New-Object System.Drawing.Font("Segoe UI", 10.0, [System.Drawing.FontStyle]::Bold)
        $fntSearchTxt = New-Object System.Drawing.Font("Segoe UI", 10.5)
        $fntCountLbl  = New-Object System.Drawing.Font("Consolas", 10.0, [System.Drawing.FontStyle]::Bold)
        $localFonts.AddRange([System.Drawing.Font[]]@($fntSearchLbl, $fntSearchTxt, $fntCountLbl))

        $lblSearch = New-Object System.Windows.Forms.Label
        $lblSearch.Text = "Filter:"
        $lblSearch.Location = New-Object System.Drawing.Point(15, 55)
        $lblSearch.Size = New-Object System.Drawing.Size(52, 22)
        $lblSearch.Font = $fntSearchLbl
        $lblSearch.ForeColor = [System.Drawing.Color]::LightSkyBlue

        $txtSearch = New-Object System.Windows.Forms.TextBox
        $txtSearch.Location = New-Object System.Drawing.Point(68, 52)
        $txtSearch.Size = New-Object System.Drawing.Size(255, 26)
        $txtSearch.BackColor = [System.Drawing.Color]::FromArgb(255, 38, 40, 45)
        $txtSearch.ForeColor = [System.Drawing.Color]::White
        $txtSearch.BorderStyle = "FixedSingle"
        $txtSearch.Font = $fntSearchTxt

        $btnSelVis = New-Object System.Windows.Forms.Button
        $btnSelVis.Text = "Select Visible"
        $btnSelVis.UseMnemonic = $false
        $btnSelVis.Location = New-Object System.Drawing.Point(332, 50)
        $btnSelVis.Size = New-Object System.Drawing.Size(120, 30)
        $btnSelVis.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
        $btnSelVis.ForeColor = [System.Drawing.Color]::White
        $btnSelVis.FlatStyle = "Flat"
        $btnSelVis.Font = Get-UltixFittedFont -Control $btnSelVis -Role "ToolbarButton"

        $btnSelNone = New-Object System.Windows.Forms.Button
        $btnSelNone.Text = "Deselect All"
        $btnSelNone.UseMnemonic = $false
        $btnSelNone.Location = New-Object System.Drawing.Point(459, 50)
        $btnSelNone.Size = New-Object System.Drawing.Size(120, 30)
        $btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
        $btnSelNone.ForeColor = [System.Drawing.Color]::White
        $btnSelNone.FlatStyle = "Flat"
        $btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"

        $btnRefresh = New-Object System.Windows.Forms.Button
        $btnRefresh.Text = "Refresh Table"
        $btnRefresh.UseMnemonic = $false
        $btnRefresh.Location = New-Object System.Drawing.Point(586, 50)
        $btnRefresh.Size = New-Object System.Drawing.Size(120, 30)
        $btnRefresh.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        $btnRefresh.ForeColor = [System.Drawing.Color]::White
        $btnRefresh.FlatStyle = "Flat"
        $btnRefresh.Font = Get-UltixFittedFont -Control $btnRefresh -Role "ToolbarButton"

        $lblCount = New-Object System.Windows.Forms.Label
        $lblCount.Location = New-Object System.Drawing.Point(710, 55)
        $lblCount.Size = New-Object System.Drawing.Size(240, 22)
        $lblCount.Font = $fntCountLbl
        $lblCount.ForeColor = [System.Drawing.Color]::LightGray
        $lblCount.TextAlign = "MiddleRight"
        $lblCount.Anchor = 'Top, Right'

        $listView = New-Object System.Windows.Forms.ListView
        $listView.Location = New-Object System.Drawing.Point(15, 88)
        $listView.Size = New-Object System.Drawing.Point(935, 500)
        $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
        $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
        $listView.BorderStyle = "FixedSingle"
        $listView.Font = Get-UltixFont -Role "GridText"
        $listView.View = [System.Windows.Forms.View]::Details
        $listView.CheckBoxes = $true
        $listView.FullRowSelect = $true
        $listView.GridLines = $false
        $listView.Anchor = 'Top, Bottom, Left, Right'
        Enable-UltixDoubleBuffer -Control $listView

        $sorter = New-Object WinUltix.ListViewColumnSorter
        $listView.ListViewItemSorter = $sorter

        [void]$listView.Columns.Add("Service Name", 200)
        [void]$listView.Columns.Add("Status", 95)
        [void]$listView.Columns.Add("Start Type", 185)
        [void]$listView.Columns.Add("Display Name", 425)

        $bgEven    = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
        $bgOdd     = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
        $bgLocked  = [System.Drawing.Color]::FromArgb(255, 54, 26, 28)

        $fgRunning = [System.Drawing.Color]::FromArgb(255, 155, 235, 175)
        $fgLocked  = [System.Drawing.Color]::FromArgb(255, 255, 155, 155)
        $fgStopped = [System.Drawing.Color]::FromArgb(255, 170, 188, 208)
        $fgMuted   = [System.Drawing.Color]::FromArgb(255, 125, 134, 145)

        # 5 Dedicated Service Control Buttons + Close
        $btnStart = New-Object System.Windows.Forms.Button
        $btnStart.Text = "Start"
        $btnStart.UseMnemonic = $false
        $btnStart.Location = New-Object System.Drawing.Point(15, 602)
        $btnStart.Size = New-Object System.Drawing.Size(140, 38)
        $btnStart.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 95, 60)
        $btnStart.ForeColor = [System.Drawing.Color]::White
        $btnStart.FlatStyle = "Flat"
        $btnStart.Font = Get-UltixFittedFont -Control $btnStart -Role "ModalAction"
        $btnStart.Anchor = 'Bottom, Left'

        $btnStop = New-Object System.Windows.Forms.Button
        $btnStop.Text = "Stop"
        $btnStop.UseMnemonic = $false
        $btnStop.Location = New-Object System.Drawing.Point(163, 602)
        $btnStop.Size = New-Object System.Drawing.Size(140, 38)
        $btnStop.BackColor = [System.Drawing.Color]::FromArgb(255, 140, 85, 40)
        $btnStop.ForeColor = [System.Drawing.Color]::White
        $btnStop.FlatStyle = "Flat"
        $btnStop.Font = Get-UltixFittedFont -Control $btnStop -Role "ModalAction"
        $btnStop.Anchor = 'Bottom, Left'

        $btnSetAuto = New-Object System.Windows.Forms.Button
        $btnSetAuto.Text = "Set Automatic"
        $btnSetAuto.UseMnemonic = $false
        $btnSetAuto.Location = New-Object System.Drawing.Point(311, 602)
        $btnSetAuto.Size = New-Object System.Drawing.Size(155, 38)
        $btnSetAuto.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        $btnSetAuto.ForeColor = [System.Drawing.Color]::White
        $btnSetAuto.FlatStyle = "Flat"
        $btnSetAuto.Font = Get-UltixFittedFont -Control $btnSetAuto -Role "ModalAction"
        $btnSetAuto.Anchor = 'Bottom, Left'

        $btnSetManual = New-Object System.Windows.Forms.Button
        $btnSetManual.Text = "Set Manual"
        $btnSetManual.UseMnemonic = $false
        $btnSetManual.Location = New-Object System.Drawing.Point(474, 602)
        $btnSetManual.Size = New-Object System.Drawing.Size(155, 38)
        $btnSetManual.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
        $btnSetManual.ForeColor = [System.Drawing.Color]::White
        $btnSetManual.FlatStyle = "Flat"
        $btnSetManual.Font = Get-UltixFittedFont -Control $btnSetManual -Role "ModalAction"
        $btnSetManual.Anchor = 'Bottom, Left'

        $btnSetDisabled = New-Object System.Windows.Forms.Button
        $btnSetDisabled.Text = "Set Disabled"
        $btnSetDisabled.UseMnemonic = $false
        $btnSetDisabled.Location = New-Object System.Drawing.Point(637, 602)
        $btnSetDisabled.Size = New-Object System.Drawing.Size(155, 38)
        $btnSetDisabled.BackColor = [System.Drawing.Color]::FromArgb(255, 135, 50, 50)
        $btnSetDisabled.ForeColor = [System.Drawing.Color]::White
        $btnSetDisabled.FlatStyle = "Flat"
        $btnSetDisabled.Font = Get-UltixFittedFont -Control $btnSetDisabled -Role "ModalAction"
        $btnSetDisabled.Anchor = 'Bottom, Left'

        $btnClose = New-Object System.Windows.Forms.Button
        $btnClose.Text = "Close"
        $btnClose.UseMnemonic = $false
        $btnClose.Location = New-Object System.Drawing.Point(800, 602)
        $btnClose.Size = New-Object System.Drawing.Size(150, 38)
        $btnClose.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
        $btnClose.ForeColor = [System.Drawing.Color]::White
        $btnClose.FlatStyle = "Flat"
        $btnClose.Font = Get-UltixFittedFont -Control $btnClose -Role "ModalAction"
        $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $btnClose.Anchor = 'Bottom, Right'

        $modalButtons = [System.Windows.Forms.Control[]]@($btnStart, $btnStop, $btnSetAuto, $btnSetManual, $btnSetDisabled, $btnSelVis, $btnSelNone, $btnRefresh)

        $state = @{
            Modal          = $modal
            ListView       = $listView
            TxtSearch      = $txtSearch
            LblCount       = $lblCount
            Sorter         = $sorter
            ModalButtons   = $modalButtons
            BgEven         = $bgEven
            BgOdd          = $bgOdd
            BgLocked       = $bgLocked
            FgRunning      = $fgRunning
            FgLocked       = $fgLocked
            FgStopped      = $fgStopped
            FgMuted        = $fgMuted
            AllServices    = $initialSvcs
            ServiceMap     = @{}
            CheckedNames   = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            SuppressEvents = $false
        }

        $state.RebuildMap = ({
            $state.ServiceMap.Clear()
            foreach ($s in $state.AllServices) {
                $state.ServiceMap[$s.Name] = $s
            }
        }.GetNewClosure())

        $state.UpdateCounter = ({
            $state.LblCount.Text = "Selected: $($state.CheckedNames.Count) / $($state.AllServices.Count) (Shown: $($state.ListView.Items.Count))"
        }.GetNewClosure())

        $state.StyleRow = ({
            param([System.Windows.Forms.ListViewItem]$It, [int]$RowIdx)
            $obj = $state.ServiceMap[[string]$It.Tag]
            if ($null -eq $obj) { return }
            if ($obj.IsLocked) {
                $It.BackColor = $state.BgLocked
                $It.ForeColor = $state.FgLocked
            } else {
                $It.BackColor = if (($RowIdx % 2) -eq 0) { $state.BgEven } else { $state.BgOdd }
                if ($obj.StartType -match "^Disabled") {
                    $It.ForeColor = $state.FgMuted
                } elseif ($obj.Status -eq "Running") {
                    $It.ForeColor = $state.FgRunning
                } else {
                    $It.ForeColor = $state.FgStopped
                }
            }
        }.GetNewClosure())

        $state.ApplyRowShading = ({
            for ($r = 0; $r -lt $state.ListView.Items.Count; $r++) {
                & $state.StyleRow $state.ListView.Items[$r] $r
            }
        }.GetNewClosure())

        $state.PopulateList = ({
            param([string]$FilterText = "")
            $state.SuppressEvents = $true
            $lv = $state.ListView
            $lv.BeginUpdate()
            $lv.ListViewItemSorter = $null
            $lv.Items.Clear()

            $cleanFilter = $FilterText.Trim()
            $visIdx = 0
            foreach ($obj in $state.AllServices) {
                if ($cleanFilter.Length -gt 0) {
                    $matched = (
                        $obj.Name.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                        $obj.DisplayName.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                        $obj.Status.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                        $obj.StartType.IndexOf($cleanFilter, [System.StringComparison]::OrdinalIgnoreCase) -ge 0
                    )
                    if (-not $matched) { continue }
                }

                $lvItem = New-Object System.Windows.Forms.ListViewItem([string]$obj.Name)
                [void]$lvItem.SubItems.Add([string]$obj.Status)
                [void]$lvItem.SubItems.Add([string]$obj.StartType)
                [void]$lvItem.SubItems.Add([string]$obj.DisplayName)
                $lvItem.Tag = $obj.Name
                $lvItem.Checked = (-not $obj.IsLocked) -and $state.CheckedNames.Contains($obj.Name)

                & $state.StyleRow $lvItem $visIdx
                [void]$lv.Items.Add($lvItem)
                $visIdx++
            }

            $lv.ListViewItemSorter = $state.Sorter
            if ($state.Sorter.OrderOfSort -ne [System.Windows.Forms.SortOrder]::None) {
                $lv.Sort()
                & $state.ApplyRowShading
            }
            $lv.EndUpdate()
            $state.SuppressEvents = $false
            & $state.UpdateCounter
        }.GetNewClosure())

        $state.RefreshLiveTable = ({
            $st = $state
            $workerSb = (Get-Command -Name Get-SystemServicesTable_Worker).ScriptBlock
            Invoke-AsyncTask -ControlsToDisable $st.ModalButtons -ScriptBlock $workerSb -OnComplete ({
                param($freshOut)
                Update-Progress 0
                if ($st.Modal.IsDisposed -or $st.ListView.IsDisposed) { return }
                $st.AllServices = @($freshOut | Where-Object { $null -ne $_ })
                & $st.RebuildMap
                & $st.PopulateList $st.TxtSearch.Text
            }.GetNewClosure())
        }.GetNewClosure())

        $state.InvokeServiceAction = ({
            param([ValidateSet("Start", "Stop", "Auto", "Manual", "Disabled")][string]$Mode)
            $st = $state

            if ($st.CheckedNames.Count -eq 0) {
                [System.Windows.Forms.MessageBox]::Show("Check at least one service in the table first.", "WinUltix - System Services Manager") | Out-Null
                return
            }

            $selectedItems = [System.Collections.Generic.List[object]]::new()
            foreach ($sName in $st.CheckedNames) {
                if ($st.ServiceMap.ContainsKey($sName)) {
                    $obj = $st.ServiceMap[$sName]
                    if (-not $obj.IsLocked) { $selectedItems.Add($obj) }
                }
            }
            if ($selectedItems.Count -eq 0) { return }

            Invoke-AsyncTask -ControlsToDisable $st.ModalButtons -Arguments @(@($selectedItems), $Mode) -ScriptBlock {
                param([array]$Selected, [string]$OpMode)

                function Get-LocalServiceStatus {
                    param([Parameter(Mandatory=$true)][string]$Name)
                    $sc = Get-Service -Name $Name -ErrorAction SilentlyContinue
                    if ($null -eq $sc) { return "Unknown" }
                    try {
                        return [string]$sc.Status
                    } finally {
                        $sc.Dispose()
                    }
                }

                $total   = $Selected.Count
                $current = 0

                foreach ($svc in $Selected) {
                    $current++
                    $UltixSync.Progress = [int](($current / $total) * 100)
                    if ($svc.IsLocked) { continue }

                    $sName       = $svc.Name
                    $baseSvcName = if ($sName -match '^(.+)_[0-9a-fA-F]{2,}$') { $matches[1] } else { $sName }
                    $svcRegPath  = "HKLM:\SYSTEM\CurrentControlSet\Services\$sName"
                    $baseRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$baseSvcName"
                    $isPplSvc    = ($baseSvcName -match '^(?i)(WaaSMedicSvc|DoSvc)$')

                    $svcType = if (Test-Path -LiteralPath $baseRegPath) {
                        (Get-ItemProperty -LiteralPath $baseRegPath -Name "Type" -ErrorAction SilentlyContinue).Type
                    } else {
                        $null
                    }
                    $isPerUserTemplate = ($null -ne $svcType -and (([int]$svcType -band 0x40) -ne 0))

                    try {
                        switch ($OpMode) {
                            "Start" {
                                $curStart  = (Get-ItemProperty -LiteralPath $svcRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
                                $baseStart = (Get-ItemProperty -LiteralPath $baseRegPath -Name "Start" -ErrorAction SilentlyContinue).Start

                                if ($curStart -eq 4 -or $baseStart -eq 4) {
                                    $UltixSync.Logs.Enqueue(" -> Auto-unlocking Disabled service '$sName' to Manual (Start=3) & Starting...")
                                    if ($isPplSvc) {
                                        Set-UltixRebootRequired -Reason "Services (TI)"
                                    }
                                    if ($isPerUserTemplate) {
                                        try {
                                            Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value 3 -Type DWord -Module "Z4_Services"
                                        } catch {
                                            $UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
                                        }
                                    }
                                    if ($baseSvcName -ne $sName -and (Test-Path -LiteralPath $baseRegPath)) {
                                        # Unlock Per-User template without calling StartService directly on the template
                                        Set-ProtectedServiceStart -ServiceName $baseSvcName -StartValue 3 -Module "Z4_Services"
                                    }
                                    Set-ProtectedServiceStart -ServiceName $sName -StartValue 3 -StartService:(-not ($isPerUserTemplate -and $baseSvcName -eq $sName)) -Module "Z4_Services"
                                    if ($isPerUserTemplate -and $baseSvcName -eq $sName) {
                                        $subSvcs = @(Get-Service -Name "${baseSvcName}_*" -ErrorAction SilentlyContinue)
                                        try {
                                            foreach ($sub in $subSvcs) {
                                                Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue 3 -Module "Z4_Services"
                                            }
                                        } finally {
                                            foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
                                        }
                                    }
                                } elseif ($isPerUserTemplate -and $baseSvcName -eq $sName) {
                                    $UltixSync.Logs.Enqueue("    [!] ${sName} is a Per-User template (0x40) and cannot be started directly; start its per-session instance instead.")
                                    continue
                                } else {
                                    $syncStart = if ($curStart -in @(2, 3)) { [int]$curStart } else { -1 }
                                    $UltixSync.Logs.Enqueue(" -> Starting service: $sName ($($svc.DisplayName))")
                                    [void](Invoke-UltixStep -Command "[WinUltix.PrivilegeEnabler]::SetServiceConfigLive('$sName', $syncStart, `$true); Start-Service -Name '$sName'" -Action {
                                        if ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("SetServiceConfigLive"))) {
                                            [void][WinUltix.PrivilegeEnabler]::SetServiceConfigLive($sName, $syncStart, $true)
                                        }
                                        Start-Service -Name $sName -WarningAction SilentlyContinue -ErrorAction Stop
                                        $liveSt = Get-LocalServiceStatus -Name $sName
                                        "$sName -> Status: $liveSt"
                                    } -Module "Z4_Services")
                                }

                                $curStatus = Get-LocalServiceStatus -Name $sName
                                if ($isPerUserTemplate -and $baseSvcName -eq $sName) {
                                    $UltixSync.Logs.Enqueue("    [OK] ${sName} (Per-User template) unlocked (Status: $curStatus; session instances spawn on demand).")
                                } elseif ($curStatus -in @("Running", "StartPending")) {
                                    $UltixSync.Logs.Enqueue("    [OK] ${sName} -> Status: $curStatus.")
                                } else {
                                    $UltixSync.Logs.Enqueue("    [!] ${sName} did not reach Running state (Status: $curStatus).")
                                }
                            }
                            "Stop" {
                                $UltixSync.Logs.Enqueue(" -> Stopping service: $sName ($($svc.DisplayName))")
                                $stopped = Stop-UltixService -ServiceName $sName -IncludePerUserInstances:($isPerUserTemplate -and $baseSvcName -eq $sName) -Module "Z4_Services" -PassThru
                                $afterStop = Get-LocalServiceStatus -Name $sName
                                if ($stopped -and $afterStop -eq "Stopped") {
                                    $UltixSync.Logs.Enqueue("    [OK] ${sName} -> Status: $afterStop.")
                                } elseif ($isPplSvc) {
                                    $UltixSync.Logs.Enqueue("    [!] ${sName} is PPL-protected and cannot be stopped live (Status: $afterStop). Use 'Set Disabled' and reboot to stop it.")
                                } else {
                                    $UltixSync.Logs.Enqueue("    [!] ${sName} could not be stopped live (Status: $afterStop).")
                                }
                            }
                            default {
                                $targetStart = switch ($OpMode) {
                                    "Auto"     { 2 }
                                    "Manual"   { 3 }
                                    "Disabled" { 4 }
                                }
                                $flagVal   = if ($targetStart -eq 4) { 0 } else { 3 }
                                $modeLabel = if ($targetStart -eq 2) { "Automatic (2)" } elseif ($targetStart -eq 3) { "Manual (3)" } else { "Disabled (4)" }

                                $UltixSync.Logs.Enqueue(" -> Setting StartType [$modeLabel]: $sName ($($svc.DisplayName))")

                                if ($isPerUserTemplate -and $targetStart -ne 4 -and (Test-Path -LiteralPath $baseRegPath)) {
                                    try {
                                        Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value $flagVal -Type DWord -Module "Z4_Services"
                                    } catch {
                                        $UltixSync.Logs.Enqueue("    [!] Failed to restore UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
                                    }
                                }

                                Set-ProtectedServiceStart -ServiceName $sName -StartValue $targetStart -Module "Z4_Services"

                                if (Test-Path -LiteralPath $baseRegPath) {
                                    if ($baseSvcName -ne $sName) {
                                        Set-ProtectedServiceStart -ServiceName $baseSvcName -StartValue $targetStart -Module "Z4_Services"
                                    }
                                    if ($isPerUserTemplate -and $targetStart -eq 4) {
                                        try {
                                            Set-UltixRegValue -Path $baseRegPath -Name "UserServiceFlags" -Value $flagVal -Type DWord -Module "Z4_Services"
                                        } catch {
                                            $UltixSync.Logs.Enqueue("    [!] Failed to clear UserServiceFlags on ${baseSvcName}: $($_.Exception.Message)")
                                        }
                                    }
                                    if ($targetStart -in @(3, 4)) {
                                        try {
                                            Remove-UltixRegItem -Path $baseRegPath -Name "DelayedAutostart" -IgnoreMissing -Module "Z4_Services"
                                        } catch {
                                            $UltixSync.Logs.Enqueue("    [!] Failed to remove DelayedAutostart on ${baseSvcName}: $($_.Exception.Message)")
                                        }
                                    }
                                }

                                if ($isPerUserTemplate) {
                                    $subSvcs = @(Get-Service -Name "${baseSvcName}_*" -ErrorAction SilentlyContinue)
                                    try {
                                        foreach ($sub in $subSvcs) {
                                            if ($sub.Name -ne $sName) {
                                                Set-ProtectedServiceStart -ServiceName $sub.Name -StartValue $targetStart -Module "Z4_Services"
                                            }
                                        }
                                    } finally {
                                        foreach ($sub in $subSvcs) { if ($null -ne $sub) { $sub.Dispose() } }
                                    }
                                }

                                if ($targetStart -eq 4) {
                                    $stopped = Stop-UltixService -ServiceName $baseSvcName -IncludePerUserInstances:($isPerUserTemplate -or $baseSvcName -ne $sName) -Module "Z4_Services" -PassThru
                                    $afterDis = Get-LocalServiceStatus -Name $sName
                                    if ($stopped -and ($afterDis -eq "Stopped" -or $afterDis -eq "Unknown")) {
                                        $UltixSync.Logs.Enqueue("    [OK] $sName locked to Disabled (Start=4) and stopped.")
                                    } elseif ($isPplSvc) {
                                        Set-UltixRebootRequired -Reason "Services (TI)"
                                        $UltixSync.Logs.Enqueue("    [!] $sName locked to Disabled (Start=4), but PPL service is still active (Status: $afterDis; reboot required).")
                                    } else {
                                        $UltixSync.Logs.Enqueue("    [!] $sName locked to Disabled (Start=4), but could not be stopped live (Status: $afterDis).")
                                    }
                                } else {
                                    if ($isPplSvc) {
                                        Set-UltixRebootRequired -Reason "Services (TI)"
                                    }
                                    $UltixSync.Logs.Enqueue("    [OK] $sName StartType updated to $modeLabel in Registry & live SCM.")
                                }
                            }
                        }
                    } catch {
                        $UltixSync.Logs.Enqueue("    [!] Failed on ${sName}: $($_.Exception.Message)")
                    }
                }
            } -OnComplete ({
                param($nullOut)
                if ($st.Modal.IsDisposed -or $st.ListView.IsDisposed) {
                    Update-Progress 0
                    return
                }
                & $st.RefreshLiveTable
            }.GetNewClosure())
        }.GetNewClosure())

        & $state.RebuildMap

        $listView.Add_ItemCheck({
            param($src, $e)
            if ($state.SuppressEvents) { return }
            $lvItem = $src.Items[$e.Index]
            if ($null -ne $lvItem -and $null -ne $lvItem.Tag) {
                $obj = $state.ServiceMap[[string]$lvItem.Tag]
                if ($null -ne $obj -and $obj.IsLocked) {
                    $e.NewValue = [System.Windows.Forms.CheckState]::Unchecked
                }
            }
        }.GetNewClosure())

        $listView.Add_ItemChecked({
            param($src, $e)
            if ($state.SuppressEvents) { return }
            $sName = [string]$e.Item.Tag
            $obj   = $state.ServiceMap[$sName]
            if ($null -ne $obj -and $obj.IsLocked) {
                if ($e.Item.Checked) {
                    $state.SuppressEvents = $true
                    $e.Item.Checked = $false
                    $state.SuppressEvents = $false
                }
                [void]$state.CheckedNames.Remove($sName)
                return
            }
            if ($e.Item.Checked) {
                [void]$state.CheckedNames.Add($sName)
            } else {
                [void]$state.CheckedNames.Remove($sName)
            }
            & $state.UpdateCounter
        }.GetNewClosure())

        $listView.Add_ColumnClick({
            param($src, $e)
            $state.ListView.BeginUpdate()
            if ($e.Column -eq $state.Sorter.ColumnToSort) {
                if ($state.Sorter.OrderOfSort -eq [System.Windows.Forms.SortOrder]::Ascending) {
                    $state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Descending
                } else {
                    $state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
                }
            } else {
                $state.Sorter.ColumnToSort = $e.Column
                $state.Sorter.OrderOfSort = [System.Windows.Forms.SortOrder]::Ascending
            }
            $state.ListView.Sort()
            & $state.ApplyRowShading
            $state.ListView.EndUpdate()
        }.GetNewClosure())

        $txtSearch.Add_TextChanged({ & $state.PopulateList $state.TxtSearch.Text }.GetNewClosure())

        $txtSearch.Add_KeyDown({
            param($src, $e)
            if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
                $e.SuppressKeyPress = $true
                [void]$state.ListView.Focus()
            }
        }.GetNewClosure())

        $copySelectedServices = ({
            if ($state.ListView.SelectedItems.Count -eq 0) { return }
            $buf = [System.Collections.Generic.List[string]]::new()
            foreach ($sel in $state.ListView.SelectedItems) {
                $buf.Add("$($sel.Text) | $($sel.SubItems[1].Text) | $($sel.SubItems[2].Text) | $($sel.SubItems[3].Text)")
            }
            if ($buf.Count -gt 0) {
                try { [System.Windows.Forms.Clipboard]::SetText($buf -join "`r`n") } catch { }
            }
        }.GetNewClosure())

        $svcCtxMenu = New-Object System.Windows.Forms.ContextMenuStrip
        $miCopySvcRow = $svcCtxMenu.Items.Add("Copy Selected Row   [Ctrl+C]")
        $miCopySvcRow.Add_Click({ & $copySelectedServices }.GetNewClosure())
        $miCopySvcName = $svcCtxMenu.Items.Add("Copy Service Name")
        $miCopySvcName.Add_Click({
            if ($state.ListView.SelectedItems.Count -gt 0) {
                try { [System.Windows.Forms.Clipboard]::SetText([string]$state.ListView.SelectedItems[0].Text) } catch { }
            }
        }.GetNewClosure())
        $svcCtxMenu.Add_Opening({
            param($src, $e)
            $hasSel = ($state.ListView.SelectedItems.Count -gt 0)
            $miCopySvcRow.Enabled  = $hasSel
            $miCopySvcName.Enabled = $hasSel
        }.GetNewClosure())
        $listView.ContextMenuStrip = $svcCtxMenu

        $modal.Add_KeyDown({
            param($src, $e)
            if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::F) {
                [void]$state.TxtSearch.Focus()
                $state.TxtSearch.SelectAll()
                $e.SuppressKeyPress = $true
            } elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C) {
                if ($state.ListView.Focused -and $state.ListView.SelectedItems.Count -gt 0) {
                    & $copySelectedServices
                    $e.SuppressKeyPress = $true
                }
            }
        }.GetNewClosure())

        $btnSelVis.Add_Click({
            $state.SuppressEvents = $true
            $state.ListView.BeginUpdate()
            foreach ($lvItem in $state.ListView.Items) {
                $sName = [string]$lvItem.Tag
                $obj   = $state.ServiceMap[$sName]
                if ($null -ne $obj -and $obj.IsLocked) {
                    $lvItem.Checked = $false
                    continue
                }
                $lvItem.Checked = $true
                [void]$state.CheckedNames.Add($sName)
            }
            $state.ListView.EndUpdate()
            $state.SuppressEvents = $false
            & $state.UpdateCounter
        }.GetNewClosure())

        $btnSelNone.Add_Click({
            $state.SuppressEvents = $true
            $state.CheckedNames.Clear()
            $state.ListView.BeginUpdate()
            foreach ($lvItem in $state.ListView.Items) { $lvItem.Checked = $false }
            $state.ListView.EndUpdate()
            $state.SuppressEvents = $false
            & $state.UpdateCounter
        }.GetNewClosure())

        $btnRefresh.Add_Click({ & $state.RefreshLiveTable }.GetNewClosure())
        $btnStart.Add_Click({ & $state.InvokeServiceAction "Start" }.GetNewClosure())
        $btnStop.Add_Click({ & $state.InvokeServiceAction "Stop" }.GetNewClosure())
        $btnSetAuto.Add_Click({ & $state.InvokeServiceAction "Auto" }.GetNewClosure())
        $btnSetManual.Add_Click({ & $state.InvokeServiceAction "Manual" }.GetNewClosure())
        $btnSetDisabled.Add_Click({ & $state.InvokeServiceAction "Disabled" }.GetNewClosure())

        & $state.PopulateList ""

        $modal.Controls.AddRange(@(
            $lblDesc, $lblSearch, $txtSearch, $btnSelVis, $btnSelNone, $btnRefresh, $lblCount,
            $listView, $btnStart, $btnStop, $btnSetAuto, $btnSetManual, $btnSetDisabled, $btnClose
        ))
        $modal.CancelButton = $btnClose

        try {
            [void]$modal.ShowDialog($global:form)
        } finally {
            $svcCtxMenu.Dispose()
            $modal.Dispose()
            foreach ($f in $localFonts) {
                if ($null -ne $f) { $f.Dispose() }
            }
        }
    }.GetNewClosure())
}

function Get-StartupState_Worker {
    $startupItems  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $approvedCache = @{}

    function Resolve-StartupApprovedState {
        param([string]$ApprovedRegPath, [string]$EntryName)
        if ([string]::IsNullOrWhiteSpace($ApprovedRegPath)) { return "Enabled" }

        if (-not $approvedCache.ContainsKey($ApprovedRegPath)) {
            $valMap = @{}
            if (Test-Path -LiteralPath $ApprovedRegPath) {
                $key = Get-Item -LiteralPath $ApprovedRegPath -ErrorAction SilentlyContinue
                if ($null -ne $key) {
                    try {
                        foreach ($vName in $key.Property) {
                            $valMap[$vName] = $key.GetValue($vName, $null)
                        }
                    } finally {
                        $key.Dispose()
                    }
                }
            }
            $approvedCache[$ApprovedRegPath] = $valMap
        }

        $cachedMap = $approvedCache[$ApprovedRegPath]
        if (-not $cachedMap.ContainsKey($EntryName)) { return "Enabled" }

        [byte[]]$bin = $cachedMap[$EntryName]
        if ($null -eq $bin -or $bin.Length -lt 1) { return "Enabled" }

        # In Windows Task Manager, byte[0] == 0x02 or 0x06 indicates Enabled; odd/other bytes (0x03, 0x01) mean Disabled
        $header = [int]$bin[0]
        if ($header -eq 2 -or $header -eq 6) {
            return "Enabled"
        } else {
            if ($bin.Length -ge 12) {
                try {
                    $ft = [BitConverter]::ToInt64($bin, 4)
                    if ($ft -gt 0) {
                        $dt = [DateTime]::FromFileTimeUtc($ft).ToLocalTime().ToString("yyyy-MM-dd")
                        return "Disabled ($dt)"
                    }
                } catch { }
            }
            return "Disabled (TaskMgr)"
        }
    }

    $regTargets = [System.Collections.Generic.List[hashtable]]::new()
    $regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run";                   Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKLM Run (x64)" })
    $regTargets.Add(@{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";       Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"; Label = "HKLM Run (x86)" })
    $regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                               Label = "HKLM RunOnce (x64)" })
    $regTargets.Add(@{ Path = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce";   Approved = "";                                                                               Label = "HKLM RunOnce (x86)" })
    $regTargets.Add(@{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                               Label = "GPO Run (HKLM)" })

    $folderTargets = [System.Collections.Generic.List[hashtable]]::new()
    $folderTargets.Add(@{ Path = "$env:ALLUSERSPROFILE\Microsoft\Windows\Start Menu\Programs\Startup"; Approved = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder (All Users)" })

    $userProfiles = @(Get-UltixUserProfiles)
    $loadedHives  = @($userProfiles | Where-Object { $_.IsHiveLoaded -and -not [string]::IsNullOrWhiteSpace($_.HiveRoot) })

    if ($loadedHives.Count -gt 0) {
        foreach ($prof in $loadedHives) {
            $uName = $prof.UserName
            $hRoot = $prof.HiveRoot
            $regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Run";                   Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKU Run ($uName)" })
            $regTargets.Add(@{ Path = "$hRoot\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run";       Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32"; Label = "HKU Run x86 ($uName)" })
            $regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                                Label = "HKU RunOnce ($uName)" })
            $regTargets.Add(@{ Path = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                                Label = "GPO Run ($uName)" })

            if (-not [string]::IsNullOrWhiteSpace($prof.LocalPath)) {
                $uStartupDir = Join-Path -Path $prof.LocalPath -ChildPath "AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"
                $folderTargets.Add(@{ Path = $uStartupDir; Approved = "$hRoot\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder ($uName)" })
            }
        }
    } else {
        $regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run";                   Approved = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";   Label = "HKCU Run" })
        $regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce";               Approved = "";                                                                               Label = "HKCU RunOnce" })
        $regTargets.Add(@{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run"; Approved = "";                                                                               Label = "GPO Run (HKCU)" })
        $folderTargets.Add(@{ Path = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup";         Approved = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"; Label = "Folder (Current User)" })
    }

    foreach ($reg in $regTargets) {
        if (Test-Path -LiteralPath $reg.Path) {
            $keyObj = Get-Item -LiteralPath $reg.Path -ErrorAction SilentlyContinue
            if ($null -ne $keyObj) {
                try {
                    foreach ($valName in $keyObj.Property) {
                        $lookupName = if ($valName -eq "(Default)") { "" } else { $valName }
                        $valData    = [string]$keyObj.GetValue($lookupName, "")
                        $state = if ($reg.Approved -ne "") {
                            Resolve-StartupApprovedState -ApprovedRegPath $reg.Approved -EntryName $valName
                        } else {
                            "Enabled (Always)"
                        }
                        $startupItems.Add([PSCustomObject]@{
                            Name         = $valName
                            State        = $state
                            Location     = $reg.Label
                            Command      = $valData
                            RegPath      = $reg.Path
                            ApprovedPath = $reg.Approved
                            Type         = "Registry"
                        })
                    }
                } finally {
                    $keyObj.Dispose()
                }
            }
        }
    }

    foreach ($fld in $folderTargets) {
        if (Test-Path -LiteralPath $fld.Path) {
            Get-ChildItem -LiteralPath $fld.Path -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
                if ($_.Name -ne "desktop.ini") {
                    $state = Resolve-StartupApprovedState -ApprovedRegPath $fld.Approved -EntryName $_.Name
                    $startupItems.Add([PSCustomObject]@{
                        Name         = $_.Name
                        State        = $state
                        Location     = $fld.Label
                        Command      = $_.FullName
                        RegPath      = $null
                        ApprovedPath = $fld.Approved
                        Type         = "File"
                    })
                }
            }
        }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return @($startupItems | Sort-Object Location, Name)
}

function Show-StartupGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Auditing Run, RunOnce, GPO Run, Startup Folders, and StartupApproved binary states..."
    Update-Progress 20

    $sb = (Get-Command -Name Get-StartupState_Worker).ScriptBlock
    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$items = @($output | Where-Object { $null -ne $_ })
        if ($items.Count -eq 0) {
            Write-GUI " -> No startup items detected across registry or folders.`n"
            return
        }

        $cols = @(
            @{ Header = "Entry Name"; Property = "Name";     Width = 210 }
            @{ Header = "State";      Property = "State";    Width = 145 }
            @{ Header = "Location";   Property = "Location"; Width = 155 }
            @{ Header = "Command";    Property = "Command";  Width = 340 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Deep Startup Inspector" `
            -Description "Inspect Run, RunOnce, GPO, and StartupApproved states across all loaded profiles. Permanently delete entries or toggle their TaskMgr state." `
            -Data $items -Columns $cols -PrimaryButtonText "Remove Selected (Permanent)" `
            -SecondaryButtonText "Toggle State (Enable / Disable)"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Startup modification cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
            param([array]$Selected, [string]$Action)
            $total     = $Selected.Count
            $current   = 0
            $okCount   = 0
            $skipCount = 0
            $failCount = 0

            foreach ($item in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)

                if ($Action -eq "Primary") {
                    $UltixSync.Logs.Enqueue(" -> Deleting startup entry: $($item.Name) [$($item.Location)]")
                    try {
                        if ($item.Type -eq "Registry") {
                            Remove-UltixRegItem -Path $item.RegPath -Name $item.Name -Module "Z4_Services"
                        } else {
                            [void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$($item.Command)' -Force" -Action {
                                Remove-Item -LiteralPath $item.Command -Force -ErrorAction Stop
                            } -SuccessOutput "Removed startup shortcut: $($item.Name)" -Module "Z4_Services")
                        }
                        if (-not [string]::IsNullOrWhiteSpace($item.ApprovedPath) -and (Test-Path -LiteralPath $item.ApprovedPath)) {
                            Remove-UltixRegItem -Path $item.ApprovedPath -Name $item.Name -IgnoreMissing -Module "Z4_Services"
                        }
                        $UltixSync.Logs.Enqueue("    [OK] Permanently removed $($item.Name).")
                        $okCount++
                    } catch {
                        $UltixSync.Logs.Enqueue("    [!] Failed to remove $($item.Name): $($_.Exception.Message)")
                        $failCount++
                    }
                } else {
                    if ([string]::IsNullOrWhiteSpace($item.ApprovedPath)) {
                        $UltixSync.Logs.Enqueue("    [!] $($item.Name) [$($item.Location)] does not support TaskMgr StartupApproved toggling.")
                        $skipCount++
                        continue
                    }
                    try {
                        if ($item.State -match "^Disabled") {
                            [byte[]]$enableBytes = @(0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
                            Set-UltixRegValue -Path $item.ApprovedPath -Name $item.Name -Value $enableBytes -Type Binary -Module "Z4_Services"
                            $UltixSync.Logs.Enqueue(" -> [ENABLED]  $($item.Name) [$($item.Location)]")
                        } else {
                            [byte[]]$headerBytes  = @(0x03, 0x00, 0x00, 0x00)
                            [byte[]]$timeBytes    = [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc())
                            [byte[]]$disableBytes = $headerBytes + $timeBytes
                            Set-UltixRegValue -Path $item.ApprovedPath -Name $item.Name -Value $disableBytes -Type Binary -Module "Z4_Services"
                            $UltixSync.Logs.Enqueue(" -> [DISABLED] $($item.Name) [$($item.Location)]")
                        }
                        $okCount++
                    } catch {
                        $UltixSync.Logs.Enqueue("    [!] Failed to toggle $($item.Name): $($_.Exception.Message)")
                        $failCount++
                    }
                }
            }

            return [PSCustomObject]@{
                UltixStartupSummary = $true
                Ok      = $okCount
                Skipped = $skipCount
                Failed  = $failCount
            }
        } -OnComplete ({
            param($taskOut)
            Update-Progress 0
            $sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixStartupSummary").Count -gt 0 }) | Select-Object -Last 1
            if ($null -ne $sum) {
                $skipNote = if ($sum.Skipped -gt 0) { ", $($sum.Skipped) unsupported/skipped" } else { "" }
                if ($sum.Failed -gt 0) {
                    Write-GUI " -> [!] Startup configuration finished with errors ($($sum.Ok) succeeded, $($sum.Failed) failed$skipNote).`n"
                } elseif ($sum.Ok -eq 0 -and $sum.Skipped -gt 0) {
                    Write-GUI " -> [*] Startup configuration completed with no changes ($($sum.Skipped) unsupported/skipped).`n"
                } else {
                    Write-GUI " -> [OK] Startup configuration updated ($($sum.Ok) succeeded$skipNote).`n"
                }
            } else {
                Write-GUI " -> Startup configuration updated.`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}

function Get-ScheduledTasks_Worker {
    $taskItems = [System.Collections.Generic.List[PSCustomObject]]::new()

    $readyDrives = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($drv in ([System.IO.DriveInfo]::GetDrives())) {
        if ($drv.IsReady) { [void]$readyDrives.Add($drv.Name.Substring(0, 1)) }
    }

    $searchDirs = [System.Collections.Generic.List[string]]::new()
    foreach ($baseDir in @(
        "$env:windir\System32",
        $env:windir,
        "$env:windir\SysWOW64",
        "$env:windir\System32\wbem",
        "$env:windir\System32\WindowsPowerShell\v1.0",
        "$env:windir\System32\OpenSSH"
    )) {
        if (-not [string]::IsNullOrWhiteSpace($baseDir) -and [System.IO.Directory]::Exists($baseDir)) {
            $searchDirs.Add($baseDir)
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
        foreach ($pDir in ($env:PATH -split ';')) {
            $trimmed = $pDir.Trim().Trim('"')
            if (-not [string]::IsNullOrWhiteSpace($trimmed) -and [System.IO.Directory]::Exists($trimmed) -and -not $searchDirs.Contains($trimmed)) {
                $searchDirs.Add($trimmed)
            }
        }
    }

    function Test-TaskExecutableExists {
        param(
            [string]$RawExecute,
            [string]$WorkingDirectory = ""
        )
        if ([string]::IsNullOrWhiteSpace($RawExecute)) { return $true }

        $clean = [System.Environment]::ExpandEnvironmentVariables($RawExecute.Trim()).Trim()
        if ($clean -match '^"([^"]+)"') {
            $clean = $matches[1].Trim()
        } elseif ($clean -match '(?i)^(.+?\.(?:exe|bat|cmd|vbs|ps1|msc|com|scr|hta|js|wsf))(?:$|\s)') {
            $clean = $matches[1].Trim()
        } elseif (-not [System.IO.File]::Exists($clean.Trim('"')) -and -not [System.IO.File]::Exists(($clean.Trim('"') + ".exe"))) {
            $clean = ($clean.Trim('"') -split '\s+')[0]
        } else {
            $clean = $clean.Trim('"')
        }

        # Ignore Task Scheduler runtime tokens $(Arg0) and URI protocol handlers
        if ([string]::IsNullOrWhiteSpace($clean) -or $clean -match '^\$\(' -or $clean -match '^[a-zA-Z][a-zA-Z0-9+\-.]*://') {
            return $true
        }

        # Normalize \SystemRoot\ and relative system32 prefixes
        $clean = $clean -replace '(?i)^\\?SystemRoot\\', "$env:windir\"
        $clean = $clean -replace '(?i)^\\?System32\\', "$env:windir\System32\"
        $clean = $clean -replace '(?i)^\\?SysWOW64\\', "$env:windir\SysWOW64\"

        if ([System.IO.Path]::IsPathRooted($clean)) {
            # Shield tasks located on currently unplugged removable/external drives
            if ($clean -match '^([a-zA-Z]):\\' -and -not $readyDrives.Contains($matches[1])) {
                return $true
            }
            if ([System.IO.File]::Exists($clean)) { return $true }
            if ([string]::IsNullOrEmpty([System.IO.Path]::GetExtension($clean)) -and [System.IO.File]::Exists("$clean.exe")) {
                return $true
            }
            return $false
        } else {
            # Ignore pure shell built-ins
            if ($clean -match '^(?i)(cmd|powershell|pwsh|wscript|cscript|mshta|rundll32|regsvr32|conhost|explorer)$') {
                return $true
            }

            $candidates = if ([string]::IsNullOrEmpty([System.IO.Path]::GetExtension($clean))) {
                @("$clean.exe", "$clean.cmd", "$clean.bat", "$clean.com", $clean)
            } else {
                @($clean)
            }

            # 1. Check Task WorkingDirectory if specified
            if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
                $expWorkDir = [System.Environment]::ExpandEnvironmentVariables($WorkingDirectory.Trim().Trim('"')).Trim()
                if ([System.IO.Directory]::Exists($expWorkDir)) {
                    foreach ($cand in $candidates) {
                        if ([System.IO.File]::Exists((Join-Path $expWorkDir $cand))) { return $true }
                    }
                }
            }

            # 2. Check standard Windows directories and $env:PATH
            foreach ($dir in $searchDirs) {
                foreach ($cand in $candidates) {
                    if ([System.IO.File]::Exists((Join-Path $dir $cand))) { return $true }
                }
            }

            return $false
        }
    }

    function ConvertTo-TriggerSummary {
        param([array]$Triggers)
        if ($null -eq $Triggers -or $Triggers.Count -eq 0) { return "OnDemand" }
        $tags = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($t in $Triggers) {
            $className = [string]$t.CimClass.CimClassName
            switch -Wildcard ($className) {
                "*LogonTrigger*"              { [void]$tags.Add("AtLogon") }
                "*BootTrigger*"               { [void]$tags.Add("AtStartup") }
                "*DailyTrigger*"              { [void]$tags.Add("Daily") }
                "*WeeklyTrigger*"             { [void]$tags.Add("Weekly") }
                "*TimeTrigger*"               { [void]$tags.Add("Time/Once") }
                "*IdleTrigger*"               { [void]$tags.Add("OnIdle") }
                "*EventTrigger*"              { [void]$tags.Add("OnEvent") }
                "*SessionStateChangeTrigger*" { [void]$tags.Add("SessionChange") }
                "*RegistrationTrigger*"       { [void]$tags.Add("OnRegister") }
                default                       { [void]$tags.Add("Custom") }
            }
            if ($null -ne $t.Repetition -and -not [string]::IsNullOrWhiteSpace($t.Repetition.Interval)) {
                [void]$tags.Add("Periodic")
            }
        }
        return ($tags -join ", ")
    }

    $protectedTaskNames = "^(?i)(WinUltix_CPPC_Failsafe|MpIdleTask|Windows Defender.*|BitLocker.*|PcaPatchDbTask|SdbinstMergeDbTask)$"
    $msTelemetryPaths   = "(?i)^\\Microsoft\\Windows\\(Application Experience|Autochk|Customer Experience Improvement Program|DiskDiagnostic|Feedback|Location|Maps|Mobile Broadband Accounts|NetTrace|PerformanceTrace|Power Efficiency Diagnostics|PushToInstall|RetailDemo|CloudExperienceHost|Windows Error Reporting|WaaSMedic)\\"

    $allTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
    $total = [math]::Max(1, $allTasks.Count)
    $idx = 0

    foreach ($task in $allTasks) {
        $idx++
        if ($null -ne $UltixSync -and ($idx % 15 -eq 0 -or $idx -eq $total)) {
            $UltixSync.Progress = [int](($idx / $total) * 100)
        }

        $tName  = [string]$task.TaskName
        $tPath  = [string]$task.TaskPath
        $tState = [string]$task.State

        if ($tName -match $protectedTaskNames) { continue }

        # Skip core Windows OS folders that are outside the telemetry/bloat scope (e.g. UpdateOrchestrator, Servicing)
        $isCoreWindowsFolder = ($tPath -like "\Microsoft\Windows\*")
        $isTelemetryFolder   = ($tPath -match $msTelemetryPaths -or $tPath -like "\Microsoft\XblGameSave\*")
        if ($isCoreWindowsFolder -and -not $isTelemetryFolder) { continue }

        # Hide tasks locked exclusively by TrustedInstaller/SYSTEM that cannot be modified by Administrators
        if (-not (Test-UltixTaskAdminWritable -TaskPath $tPath -TaskName $tName)) { continue }

        $execAction = $task.Actions | Where-Object { $null -ne $_.Execute -and $_.Execute -ne "" } | Select-Object -First 1
        $cmdLine = ""
        $isGhost = $false

        if ($null -ne $execAction) {
            $rawExe  = [string]$execAction.Execute
            $rawArgs = [string]$execAction.Arguments
            $workDir = [string]$execAction.WorkingDirectory
            $cmdLine = "$rawExe $rawArgs".Trim()
            if (-not (Test-TaskExecutableExists -RawExecute $rawExe -WorkingDirectory $workDir)) {
                $isGhost = $true
            }
        } else {
            $comAction = $task.Actions | Where-Object { $null -ne $_.ClassId } | Select-Object -First 1
            if ($null -ne $comAction) {
                $cmdLine = "[COM Handler] $($comAction.ClassId)"
            } else {
                $cmdLine = "[Internal Handler]"
            }
        }

        $category = ""
        if ($isGhost) {
            $category = "[GHOST / Missing Exe]"
        } elseif (-not $isCoreWindowsFolder) {
            if ($tPath -like "\Microsoft\*") {
                $category = "[MS App / Updater]"
            } else {
                $category = "[3rd-Party / Root]"
            }
        } elseif ($isTelemetryFolder) {
            $category = "[MS Telemetry / Bloat]"
        } else {
            continue
        }

        $trigSummary = ConvertTo-TriggerSummary -Triggers @($task.Triggers)

        $taskItems.Add([PSCustomObject]@{
            Name     = $tName
            Category = $category
            State    = $tState
            Triggers = $trigSummary
            TaskPath = $tPath
            Command  = $cmdLine
        })
    }

    return @($taskItems | Sort-Object Category, TaskPath, Name)
}

function Show-TasksGrid {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI " -> Auditing Task Scheduler for 3rd-party updaters, telemetry, and orphaned ghost tasks..."
    Update-Progress 10

    $sb = (Get-Command -Name Get-ScheduledTasks_Worker).ScriptBlock
    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock $sb -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$items = @($output | Where-Object { $null -ne $_ })
        if ($items.Count -eq 0) {
            Write-GUI " -> No third-party, telemetry, or orphaned scheduled tasks found.`n"
            return
        }

        $cols = @(
            @{ Header = "Task Name"; Property = "Name";     Width = 195 }
            @{ Header = "Category";  Property = "Category"; Width = 155 }
            @{ Header = "State";     Property = "State";    Width = 80  }
            @{ Header = "Triggers";  Property = "Triggers"; Width = 120 }
            @{ Header = "Folder";    Property = "TaskPath"; Width = 140 }
            @{ Header = "Action";    Property = "Command";  Width = 280 }
        )

        $res = Show-UltixGridModal -Title "WinUltix - Scheduled Tasks Inspector (3rd-Party, Telemetry & Ghosts)" `
            -Description "Core Windows tasks are hidden. Inspect 3rd-party updaters, MS bloat, and [GHOST] tasks with missing binaries." `
            -Data $items -Columns $cols -PrimaryButtonText "Remove Selected (Unregister)" `
            -SecondaryButtonText "Toggle State (Enable / Disable)"

        if ($null -eq $res -or $res.Items.Count -eq 0) {
            Write-GUI " -> Scheduled tasks operation cancelled.`n"
            return
        }

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($res.Items, $res.Action) -ScriptBlock {
            param([array]$Selected, [string]$Action)
            $total     = $Selected.Count
            $current   = 0
            $okCount   = 0
            $failCount = 0

            foreach ($item in $Selected) {
                $current++
                $UltixSync.Progress = [int](($current / $total) * 100)

                $fullTaskId = "$($item.TaskPath)$($item.Name)"
                if ($Action -eq "Primary") {
                    $UltixSync.Logs.Enqueue(" -> Unregistering task: $fullTaskId")
                    try {
                        [void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'; Unregister-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)' -Confirm:`$false" -Action {
                            Stop-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction SilentlyContinue | Out-Null
                            Unregister-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -Confirm:$false -ErrorAction Stop | Out-Null
                        } -SuccessOutput "Unregistered task: $fullTaskId" -Module "Z4_Services")
                        $UltixSync.Logs.Enqueue("    [OK] Permanently removed $($item.Name).")
                        $okCount++
                    } catch {
                        $UltixSync.Logs.Enqueue("    [!] Failed to remove $($item.Name): $($_.Exception.Message)")
                        $failCount++
                    }
                } else {
                    try {
                        if ($item.State -eq "Disabled") {
                            [void](Invoke-UltixStep -Command "Enable-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'" -Action {
                                Enable-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction Stop | Out-Null
                            } -SuccessOutput "Enabled task: $fullTaskId" -Module "Z4_Services")
                            $UltixSync.Logs.Enqueue(" -> [ENABLED]  $fullTaskId")
                        } else {
                            [void](Invoke-UltixStep -Command "Stop-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'; Disable-ScheduledTask -TaskPath '$($item.TaskPath)' -TaskName '$($item.Name)'" -Action {
                                Stop-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction SilentlyContinue | Out-Null
                                Disable-ScheduledTask -TaskName $item.Name -TaskPath $item.TaskPath -ErrorAction Stop | Out-Null
                            } -SuccessOutput "Disabled task: $fullTaskId" -Module "Z4_Services")
                            $UltixSync.Logs.Enqueue(" -> [DISABLED] $fullTaskId")
                        }
                        $okCount++
                    } catch {
                        $UltixSync.Logs.Enqueue("    [!] Failed to toggle $($item.Name): $($_.Exception.Message)")
                        $failCount++
                    }
                }
            }

            return [PSCustomObject]@{
                UltixTasksSummary = $true
                Ok     = $okCount
                Failed = $failCount
            }
        } -OnComplete ({
            param($taskOut)
            Update-Progress 0
            $sum = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixTasksSummary").Count -gt 0 }) | Select-Object -Last 1
            if ($null -ne $sum) {
                if ($sum.Failed -gt 0) {
                    Write-GUI " -> [!] Scheduled Tasks operations finished with errors ($($sum.Ok) succeeded, $($sum.Failed) failed).`n"
                } else {
                    Write-GUI " -> [OK] Scheduled Tasks operations completed ($($sum.Ok) succeeded, 0 failed).`n"
                }
            } else {
                Write-GUI " -> Scheduled Tasks operations completed.`n"
            }
        }.GetNewClosure())
    }.GetNewClosure())
}

# ------------------------------------------
# Z4: UI INITIALIZATION (SERVICES, SCHEDULER & AUTORUNS)
# ------------------------------------------
function Initialize-Z4UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tabServices = New-Object System.Windows.Forms.TabPage
    $tabServices.Text = "Services"
    $tabServices.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    # 1. Office Services Profile (Light)
    $rowSvcLight = New-UltixActionRow -Parent $tabServices -Y 20 -MainRGB @(45, 85, 125) `
        -Text "Background Services: OFFICE PROFILE" `
        -Description "OFFICE PROFILE (Light): Symmetrically disables 12 telemetry and diagnostics services while keeping Printing, Windows Search, and LAN sharing 100% intact." `
        -AuditDescription "AUDIT: Verifies 12 standard telemetry and background bloat services." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Light" -AuditLabel "Services (Office Profile)" -ModalTitle "WinUltix - Office Services Profile" -ModalDescription "Select services to configure. Unoptimized services are checked by default." -ExecutorFunction "Invoke-ApplyServices" -ExecutorExtraParams @{ ProfileName = "Office Profile" } -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Light" -AuditLabel "Services (Office Profile)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "To Disable"
        }.GetNewClosure())

    # 2. Gaming Services Profile (Heavy)
    $rowSvcHeavy = New-UltixActionRow -Parent $tabServices -Y 70 -MainRGB @(135, 50, 50) `
        -Text "Background Services: GAMING PROFILE" `
        -Description "GAMING PROFILE (Heavy): Symmetrically disables up to 60 background services (SysMain, WSearch, Spooler, DPS/SRUM disk logging, Per-User Sync templates, GameInputSvc, Xbox)." `
        -AuditDescription "AUDIT: Verifies 60 heavy background services including indexer, SRUM, Per-User templates, and print spooler." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Heavy" -AuditLabel "Services (Gaming Profile)" -ModalTitle "WinUltix - Gaming Services Profile" -ModalDescription "Select services to configure. Unoptimized services are checked by default." -ExecutorFunction "Invoke-ApplyServices" -ExecutorExtraParams @{ ProfileName = "Gaming Profile" } -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-ServicesState_Heavy" -AuditLabel "Services (Gaming Profile)" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "To Configure"
        }.GetNewClosure())

    # 3. Telemetry Scheduled Tasks Preset
    $rowTelemetry = New-UltixActionRow -Parent $tabServices -Y 120 -MainRGB @(55, 58, 64) `
        -Text "Disable Telemetry Tasks (Scheduler)" `
        -Description "Disables 8 core Microsoft telemetry task branches in Task Scheduler: CEIP, CompatTelRunner/Appraiser, Autochk, DiskDiagnostic, Feedback, PerformanceTrace, WER, and XblGameSave." `
        -AuditDescription "AUDIT: Verifies if Microsoft telemetry scheduled tasks are active in Task Scheduler." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-TelemetryTasksState" -AuditLabel "Scheduled Tasks" -ModalTitle "WinUltix - Scheduled Tasks Lockdown" -ModalDescription "Select tasks to modify (Apply = Disable, Revert = Enable)." -ExecutorFunction "Invoke-ApplyTasks" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-TelemetryTasksState" -AuditLabel "Scheduled Tasks" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Active"
        }.GetNewClosure())

    # 4. Interactive Service, Task & Startup Inspectors (Sortable Grids)
    $lblManagers = New-Object System.Windows.Forms.Label
    $lblManagers.Text = "Interactive Service, Task & Startup Inspectors"
    $lblManagers.UseMnemonic = $false
    $lblManagers.AccessibleName = "SectionHeader"
    $lblManagers.Location = New-Object System.Drawing.Point(15, 172)
    $lblManagers.Size = New-Object System.Drawing.Size(370, 18)
    $lblManagers.ForeColor = [System.Drawing.Color]::DarkGray
    $lblManagers.Font = Get-UltixFont -Role "SectionHeader"

    $lblWarnMgr = New-Object System.Windows.Forms.Label
    $lblWarnMgr.Text = "[!] MANUAL INSPECTORS ONLY -- DO NOT SELECT ALL!`r`nUse to inspect remaining services/tasks after running profiles."
    $lblWarnMgr.UseMnemonic = $false
    $lblWarnMgr.Location = New-Object System.Drawing.Point(15, 193)
    $lblWarnMgr.Size = New-Object System.Drawing.Size(370, 40)
    $lblWarnMgr.BackColor = [System.Drawing.Color]::FromArgb(255, 58, 35, 20)
    $lblWarnMgr.ForeColor = [System.Drawing.Color]::Gold
    $lblWarnMgr.BorderStyle = "FixedSingle"
    $lblWarnMgr.TextAlign = "MiddleCenter"
    $lblWarnMgr.Font = Get-UltixFont -Role "SectionHeader" -CustomSize 9.0
    $tabServices.Controls.AddRange(@($lblManagers, $lblWarnMgr))

    $btnSvcGrid = New-UltixButton -Parent $tabServices -X 15 -Y 242 -Width 370 -Height 40 -RGB @(45, 85, 125) `
        -Text "System Services Manager (Interactive Grid)" `
        -Description "MANUAL INSPECTOR: Sortable dark Services Manager with instant live search. Inspect remaining services (Critical OS services are locked in Red)." `
        -OnClick ({ Show-ServicesGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    $btnTasksGrid = New-UltixButton -Parent $tabServices -X 15 -Y 292 -Width 370 -Height 40 -RGB @(45, 85, 125) `
        -Text "Scheduled Tasks Inspector (3rd-Party / Ghosts)" `
        -Description "MANUAL INSPECTOR: Exposes 3rd-party updaters, Microsoft telemetry bloat, and orphaned [GHOST] tasks pointing to missing .exe files." `
        -OnClick ({ Show-TasksGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    $btnStartupGrid = New-UltixButton -Parent $tabServices -X 15 -Y 342 -Width 370 -Height 40 -RGB @(45, 85, 125) `
        -Text "Deep Startup Manager (Run / StartupApproved)" `
        -Description "MANUAL INSPECTOR: Audits Run, RunOnce, GPO Run, and Startup folders across x64/x86 hives, and decodes Task Manager StartupApproved binary states." `
        -OnClick ({ Show-StartupGrid -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    foreach ($row in @($rowSvcLight, $rowSvcHeavy, $rowTelemetry)) {
        $allTabButtons.AddRange($row.Controls)
    }
    $allTabButtons.AddRange([System.Windows.Forms.Control[]]@($btnSvcGrid, $btnTasksGrid, $btnStartupGrid))

    $TabControl.Controls.Add($tabServices)
}