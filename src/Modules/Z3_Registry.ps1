# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z3_REGISTRY.PS1 - REGISTRY ENGINE MODULE
# Z3_Registry: OS Tweaks, Taskbar (with UCPD.sys bypass), native 3-icon Start Menu compiler (with 26H2 Classic List view), File Explorer, Modern Standby S0, 7-Point Power & Display Optimizer, 1:1 Raw Mouse Input, and Extreme Gaming Registry.
# ==========================================

# ------------------------------------------
# Z3: REGISTRY AUDITS
# ------------------------------------------
function Get-RegState_Taskbar {
    $rules = @(
        @{ UIDisplayName = "Taskbar: Align to Left (Disables Windows 11 center alignment)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "TaskbarAl"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Taskbar: Show Seconds in Clock"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "ShowSecondsInSystemClock"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Taskbar: Hide Search Box (Saves space)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"; Name = "SearchboxTaskbarMode"; Expected = 0; Default = 2; Type = "DWord" }
        @{ UIDisplayName = "Taskbar: Disable Dynamic Search Box"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings"; Name = "IsDynamicSearchBoxEnabled"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
        @{
            UIDisplayName  = "Taskbar: Hide Task View Button"
            Path           = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"
            Name           = "HideTaskViewButton"
            Expected       = 1
            Default        = 0
            Type           = "DWord"
            RestartShell   = $true
            CompanionRules = @(
                @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "ShowTaskViewButton"; Expected = 0; Default = 1; Type = "DWord" }
            )
        }
        @{ UIDisplayName = "Taskbar: Enable 'End Task' on right-click (Dev feature)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings"; Name = "TaskbarEndTask"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Start Menu: Enforce Classic Layout"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_Layout"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Start Menu: Disable Web Search (Forces local-only, faster search)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "DisableSearchBoxSuggestions"; Expected = 1; Default = 0; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Start Menu: Hide Recommended Section"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "HideRecommendedSection"; Expected = 1; Default = 0; Type = "DWord"; RestartShell = $true }
        @{ UIDisplayName = "Start Menu: Disable Recent Docs History"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"; Name = "NoRecentDocsHistory"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Start Menu: Force Classic Alphabetical List (Disables 26H2 Category Tiles)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start"; Name = "AllAppsViewMode"; Expected = 2; Default = 0; Type = "DWord"; RestartShell = $true }
        @{ UIDisplayName = "Start Menu: Hide Recently Opened Files & Jump Lists"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_TrackDocs"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Start Menu: Hide Recently Added & Most Used Apps"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Start_TrackProgs"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Start Menu: Disable Search Highlights (Bing bloat)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "EnableSearchBoxSearchHighlights"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Start Menu: Disable Tailored Search Suggestions"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "AllowTailoredSearch"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Widgets: Disable News & Interests (Saves RAM/Network)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Dsh"; Name = "AllowNewsAndInterests"; Expected = 0; Default = 1; AltName = "DisableWidgetsBoard"; AltExpected = 1; Type = "DWord"; RestartShell = $true }
        @{ UIDisplayName = "Bloat: Disable Consumer Features (Stops auto-installing apps)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent"; Name = "DisableWindowsConsumerFeatures"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "UI: Disable Toast Notifications (Flyouts)"; Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "ToastEnabled"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "UI: Disable Focus Assist (Global)"; Path = "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings"; Name = "NOC_GLOBAL_SETTING_TOASTS_ENABLED"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "UI: Disable App Push Notifications (Policy)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "NoCloudApplicationNotification"; Expected = 1; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "UI: Disable App Toast Notifications (Policy)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications"; Name = "NoToastApplicationNotification"; Expected = 1; Default = "DELETE_VALUE"; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "Search: Disable Bing Web Results (Keeps local queries private)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "DisableWebSearch"; Expected = 1; Default = 0; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Search: Disable Connected Cloud Search Services"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "ConnectedSearchUseWeb"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Search: Disable Location Tracking in Search"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "AllowSearchToUseLocation"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Search: Force Local-Only UI (Disable Bing Search UI)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Search"; Name = "BingSearchEnabled"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
        @{ UIDisplayName = "Search: Disable Search Highlights (Dynamic Web Content)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search"; Name = "EnableDynamicContentInWSB"; Expected = 0; Default = 1; Type = "DWord"; RestartSearch = $true }
    )
    return Invoke-RegistryAudit -Rules $rules
}

function Get-RegState_Explorer {
    $rules = @(
        @{ UIDisplayName = "Explorer: Open to 'This PC' instead of Quick Access"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "LaunchTo"; Expected = 1; Default = 2; Type = "DWord" }
        @{ UIDisplayName = "Explorer: Show hidden files and folders"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "Hidden"; Expected = 1; Default = 2; Type = "DWord" }
        @{ UIDisplayName = "Explorer: Show known file extensions (Security)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "HideFileExt"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Explorer: Run folder windows in a separate process (Stability)"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "SeparateProcess"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Explorer: Expand navigation pane to current folder"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"; Name = "NavPaneExpandToCurrentFolder"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Explorer: Hide Cloud Files in Quick Access"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer"; Name = "ShowCloudFilesInQuickAccess"; Expected = 0; Default = 1; Type = "DWord" }
        @{
            UIDisplayName        = "Context Menu: Restore Classic Win10 Style"
            Path                 = "HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32"
            Name                 = ""
            Expected             = ""
            Default              = "DELETE_KEY"
            Type                 = "String"
            DeleteParentOnRevert = $true
            RestartShell         = $true
            CompanionRules       = @(
                @{
                    Path                 = "HKCU:\Software\Classes\CLSID\{51668040-5e31-4023-bbe3-149163bd80f1}\InprocServer32"
                    Name                 = ""
                    Expected             = ""
                    Default              = "DELETE_KEY"
                    Type                 = "String"
                    DeleteParentOnRevert = $true
                }
            )
        }
        @{ UIDisplayName = "Desktop: Show 'This PC' Icon on Desktop"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel"; Name = "{20D04FE0-3AEA-1069-A2D8-08002B30309D}"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Nav Pane: Unpin OneDrive (64-bit shell)"; Path = "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; FallbackReadPath = "HKLM:\SOFTWARE\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; IgnoreIfAbsent = $true; Name = "System.IsPinnedToNameSpaceTree"; Expected = 0; Default = 1; Type = "DWord"; RestartShell = $true }
        @{ UIDisplayName = "Nav Pane: Unpin OneDrive (32-bit shell)"; Path = "HKCU:\Software\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; FallbackReadPath = "HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"; IgnoreIfAbsent = $true; Name = "System.IsPinnedToNameSpaceTree"; Expected = 0; Default = 1; Type = "DWord"; RestartShell = $true }
        @{ UIDisplayName = "UI: Reduce Menu Show Delay from 400ms to 50ms"; Path = "HKCU:\Control Panel\Desktop"; Name = "MenuShowDelay"; Expected = "50"; Default = "400"; Type = "String" }
    )
    return Invoke-RegistryAudit -Rules $rules
}

function Get-RegState_Annoyances {
    $rules = @(
        @{ UIDisplayName = "Power: Disable Modern Standby S0 (Force Hardware S3 Sleep - Desktop/Supported BIOS)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Power"; Name = "PlatformAoAcOverride"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "Security: Disable AutoPlay for all drives"; Path = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer"; Name = "NoDriveTypeAutoRun"; Expected = 255; Default = 91; Type = "DWord" }
        @{ UIDisplayName = "Security: Disable Autoplay Handlers"; Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers"; Name = "DisableAutoplay"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "Accessibility: Disable Sticky Keys prompt (Shift x5)"; Path = "HKCU:\Control Panel\Accessibility\StickyKeys"; Name = "Flags"; Expected = "506"; Default = "510"; Type = "String" }
        @{ UIDisplayName = "Accessibility: Disable Filter Keys prompt"; Path = "HKCU:\Control Panel\Accessibility\Keyboard Response"; Name = "Flags"; Expected = "122"; Default = "126"; Type = "String" }
        @{ UIDisplayName = "Accessibility: Disable Toggle Keys prompt"; Path = "HKCU:\Control Panel\Accessibility\ToggleKeys"; Name = "Flags"; Expected = "58"; Default = "62"; Type = "String" }
    )
    return Invoke-RegistryAudit -Rules $rules
}

function Get-RegState_Mouse {
    $rules = @(
        @{ UIDisplayName = "Mouse: Disable 'Enhance pointer precision' (Raw Input)"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseSpeed"; Expected = "0"; Default = "1"; Type = "String" }
        @{ UIDisplayName = "Mouse: Disable Acceleration Threshold 1"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold1"; Expected = "0"; Default = "6"; Type = "String" }
        @{ UIDisplayName = "Mouse: Disable Acceleration Threshold 2"; Path = "HKCU:\Control Panel\Mouse"; Name = "MouseThreshold2"; Expected = "0"; Default = "10"; Type = "String" }
    )
    return Invoke-RegistryAudit -Rules $rules
}

function Get-RegState_Gaming {
    $rules = @(
        @{ UIDisplayName = "Gaming: Disable Xbox GameDVR (Reduces stuttering)"; Path = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR"; Name = "AllowGameDVR"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Gaming: Disable GameDVR Store Config"; Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_Enabled"; Expected = 0; Default = 1; Type = "DWord" }
        @{ UIDisplayName = "Gaming: Disable GameDVR Frame Rate Cap (VSync bypass)"; Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_CapFrameRate"; Expected = 0; Default = 1; Type = "DWord" }
        @{
            UIDisplayName  = "Gaming: Optimize FullScreen Exclusive Behavior"
            Path           = "HKCU:\System\GameConfigStore"
            Name           = "GameDVR_FSEBehavior"
            Expected       = 2
            Default        = 0
            Type           = "DWord"
            CompanionRules = @(
                @{ Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_FSEBehaviorMode"; Expected = 2; Default = 0; Type = "DWord" }
                @{ Path = "HKCU:\System\GameConfigStore"; Name = "GameDVR_HonorUserFSEBehaviorMode"; Expected = 1; Default = 0; Type = "DWord" }
            )
        }
        @{ UIDisplayName = "Gaming: Enable Hardware Accelerated GPU Scheduling (HAGS)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"; Name = "HwSchMode"; Expected = 2; Default = 1; ValidValues = @(2); Type = "DWord" }
        @{
            UIDisplayName  = "Gaming: Disable Multiplane Overlay (MPO - Fixes VRR/Flicker)"
            Path           = "HKLM:\SOFTWARE\Microsoft\Windows\Dwm"
            Name           = "OverlayTestMode"
            Expected       = 5
            Default        = "DELETE_VALUE"
            Type           = "DWord"
            OptIn          = $true
            CompanionRules = @(
                @{ Path = "HKLM:\SOFTWARE\Microsoft\Windows\Dwm"; Name = "OverlayMinFPS"; Expected = 0; Default = "DELETE_VALUE"; Type = "DWord" }
            )
        }
        @{ UIDisplayName = "Gaming: Enable Windowed Game Optimizations (Flip Model)"; Path = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"; Name = "DirectXUserGlobalSettings"; Expected = "SwapEffectUpgradeEnable=1;"; Default = "DELETE_VALUE"; MatchRegex = "SwapEffectUpgradeEnable=1"; Type = "String" }
        @{ UIDisplayName = "Kernel: Disable Paging Executive (Keeps core system in RAM)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management"; Name = "DisablePagingExecutive"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "MMCSS: System Responsiveness (Allocate 100% CPU to Games)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"; Name = "SystemResponsiveness"; Expected = 0; Default = 20; Type = "DWord" }
        @{ UIDisplayName = "Network: Remove MMCSS Network Throttling Index"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile"; Name = "NetworkThrottlingIndex"; Expected = 4294967295; Default = 10; ValidValues = @(4294967295, -1); Type = "DWord" }
        @{ UIDisplayName = "CPU: Optimize Priority Separation (Focus CPU on foreground)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"; Name = "Win32PrioritySeparation"; Expected = 40; Default = 2; ValidValues = @(21, 22, 24, 25, 26, 37, 38, 40, 41, 42); Type = "DWord" }
        @{ UIDisplayName = "Power: Disable Windows Power Throttling globally"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling"; Name = "PowerThrottlingOff"; Expected = 1; Default = 0; Type = "DWord" }
        @{ UIDisplayName = "MMCSS Profile: GPU Priority (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "GPU Priority"; Expected = 8; Default = 2; Type = "DWord" }
        @{ UIDisplayName = "MMCSS Profile: Priority (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "Priority"; Expected = 6; Default = 2; Type = "DWord" }
        @{ UIDisplayName = "MMCSS Profile: Scheduling Category (High)"; Path = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games"; Name = "Scheduling Category"; Expected = "High"; Default = "Medium"; Type = "String" }
        @{ UIDisplayName = "Security: Disable Virtualization Based Security (VBS)(Warning: Lowers memory latency but removes kernel-mode malware protection)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard"; Name = "EnableVirtualizationBasedSecurity"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
        @{ UIDisplayName = "Security: Disable Hypervisor-protected Code Integrity (HVCI)(Warning: Lowers memory latency but removes kernel-mode malware protection)"; Path = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity"; Name = "Enabled"; Expected = 0; Default = 1; Type = "DWord"; OptIn = $true }
    )
    return Invoke-RegistryAudit -Rules $rules
}

# ------------------------------------------
# Z3: START MENU NATIVE COMPILATION & POWER/DISPLAY TUNER
# ------------------------------------------
function Get-StartMenuState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
    $pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    $isCleanActive = $false
    $sizeTag       = ""

    if ($null -ne $pkgDir) {
        $binFile   = Get-Item -Path (Join-Path $pkgDir.FullName "LocalState\start2.bin") -Force -ErrorAction SilentlyContinue
        $clearedSz = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize
        $viewMode  = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -ErrorAction SilentlyContinue).AllAppsViewMode
        if ($null -ne $binFile) {
            $szKB = [math]::Round($binFile.Length / 1KB, 1)
            $sizeTag = " [Current: $szKB KB]"
            if ($null -ne $clearedSz -and [math]::Abs($binFile.Length - $clearedSz) -le 512 -and $viewMode -eq 2) {
                $isCleanActive = $true
            }
        }
    }

    $bakExists = Test-Path -LiteralPath "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
    $bakTag    = if ($bakExists) { " | Backup: Ready" } else { "" }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return @([PSCustomObject]@{
        UIDisplayName = "Start Menu: Compile Clean 3-Icon Layout (Edge, Settings, Explorer) + Classic List$sizeTag$bakTag"
        IsDetected    = (-not $isCleanActive)
        ActionData    = @{ Type = "StartMenuReset" }
    })
}

function Invoke-StartMenuAudit {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI "--- AUDIT: Start Menu Pins & Layout Mode (Background Thread) ---"
    Update-Progress 15

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $UltixSync.Progress = 35
        $pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1

        if ($null -eq $pkgDir) {
            $UltixSync.Logs.Enqueue("  [OK] StartMenuExperienceHost package not found in current user profile.")
            $UltixSync.Progress = 100
            return
        }

        $localState = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
        $binFile    = Get-Item -Path (Join-Path $localState "start2.bin") -Force -ErrorAction SilentlyContinue
        $clearedSz  = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize

        if ($null -ne $binFile) {
            $szKB = [math]::Round($binFile.Length / 1KB, 2)
            if ($null -ne $clearedSz -and [math]::Abs($binFile.Length - $clearedSz) -le 512) {
                $UltixSync.Logs.Enqueue("  [OK] Clean minimal layout active: start2.bin ($szKB KB - Edge, Settings, Explorer).")
            } else {
                $UltixSync.Logs.Enqueue("  [!] Active layout database detected: $($binFile.Name) ($szKB KB).")
            }
        } else {
            $UltixSync.Logs.Enqueue("  [OK] Start Menu binary database is not present.")
        }

        $UltixSync.Progress = 70
        $viewMode  = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -ErrorAction SilentlyContinue).AllAppsViewMode
        $trackDocs = (Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackDocs" -ErrorAction SilentlyContinue).Start_TrackDocs
        if ($viewMode -eq 2 -and $trackDocs -eq 0) {
            $UltixSync.Logs.Enqueue("  [OK] All Apps View: Classic Alphabetical List (AllAppsViewMode=2) & Recent Files hidden.")
        } else {
            $UltixSync.Logs.Enqueue("  [!] All Apps View / Recent Files not yet locked to Classic List (Current ViewMode: $(if($null -ne $viewMode){$viewMode}else{'0 - Category Tiles'})).")
        }

        $provGuid   = "B5292708-1619-419B-9923-E5D9F3925E71"
        $policyPath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"
        $mdmLock    = (Get-ItemProperty -LiteralPath $policyPath -Name "ConfigureStartPins_ProviderSet" -ErrorAction SilentlyContinue).ConfigureStartPins_ProviderSet
        $hasProvKey = (Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid") -or
                      (Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Enrollments\$provGuid")

        if ($mdmLock -eq 1 -or $hasProvKey) {
            $UltixSync.Logs.Enqueue("  [!] Residual MDM Start Menu provider/lock detected in PolicyManager ($provGuid).")
        } else {
            $UltixSync.Logs.Enqueue("  [OK] No residual MDM Start Menu locks or orphaned provider keys found.")
        }

        $bakExists = Test-Path -LiteralPath "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
        $defJson   = Test-Path -LiteralPath "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
        $UltixSync.Logs.Enqueue("  [*] Backup (start2_backup.bin): $(if($bakExists){'Present'}else{'None'}) | Default User LayoutModification.json: $(if($defJson){'Provisioned'}else{'Not set'})")
        $UltixSync.Progress = 100
    } -OnComplete ({
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }.GetNewClosure())
}

function Clear-StartMenu {
    param(
        [array]$SelectedItems = @(),
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )

    if ($Operation -eq 'Revert') {
        Write-GUI " -> Restoring original Start Menu layout from backup (start2_backup.bin)..."
        Update-Progress 15

        Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
            $shellState = @{ ExplorerKilled = $false; ExplorerRestarted = $false }

            $pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -eq $pkgDir) {
                Write-GUI "    [ERROR] StartMenuExperienceHost package directory not found. Aborting revert."
                return [PSCustomObject]@{ UltixStartMenuResult = $true; ErrorCount = 1; ExplorerRestarted = $false; Operation = "Revert" }
            }

            $startStatePath = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
            $origBin        = Join-Path $startStatePath "start2.bin"
            $bakBin         = "$env:LOCALAPPDATA\WinUltix\start2_backup.bin"
            $errorCount     = 0

            try {
                if ($null -ne $UltixSync) { $UltixSync.Progress = 40 }
                [void](Stop-UltixProcess -Name @("StartMenuExperienceHost", "ShellExperienceHost") -Module "Z3_Registry")
                $expKill = Stop-UltixProcess -Name @("explorer") -Module "Z3_Registry" -PassThru
                if ($expKill.Killed -gt 0 -or $expKill.Exited -gt 0) { $shellState.ExplorerKilled = $true }
                Start-Sleep -Milliseconds 350

                if (Test-Path -LiteralPath $bakBin) {
                    [void](Invoke-UltixStep -Command "Copy-Item -LiteralPath '$bakBin' -Destination '$origBin' -Force" -Action {
                        Copy-Item -LiteralPath $bakBin -Destination $origBin -Force -ErrorAction Stop
                    } -SuccessOutput "Restored original start2.bin database" -Module "Z3_Registry")
                    Write-GUI "    [OK] Restored original start2.bin from $bakBin."
                } else {
                    Write-GUI "    [*] No start2_backup.bin found in %LOCALAPPDATA%\WinUltix; reverting registry view flags only."
                }

                Remove-UltixRegItem -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -IgnoreMissing -Module "Z3_Registry"
                Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "AllAppsViewMode" -Value 0 -Type DWord -Module "Z3_Registry"
                Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "ShowRecentList" -IgnoreMissing -Module "Z3_Registry"
                Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start" -Name "ShowFrequentList" -IgnoreMissing -Module "Z3_Registry"
                Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackDocs" -Value 1 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_TrackProgs" -Value 1 -Type DWord -Module "Z3_Registry"
                Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_IrisRecommendations" -IgnoreMissing -Module "Z3_Registry"
                Remove-UltixRegItem -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" -Name "Start_AccountNotifications" -IgnoreMissing -Module "Z3_Registry"
                Set-UltixRegValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer" -Name "HideRecommendedSection" -Value 0 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer" -Name "NoRecentDocsHistory" -Value 0 -Type DWord -Module "Z3_Registry"

                $defaultJsonPath = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell\LayoutModification.json"
                if (Test-Path -LiteralPath $defaultJsonPath) {
                    [void](Invoke-UltixStep -Command "Remove-Item -LiteralPath '$defaultJsonPath' -Force" -Action {
                        Remove-Item -LiteralPath $defaultJsonPath -Force -ErrorAction Stop
                    } -SuccessOutput "Removed Default User LayoutModification.json" -Module "Z3_Registry")
                }
            } catch {
                $errorCount++
                Write-GUI "    [ERROR] Start Menu revert failed: $($_.Exception.Message)"
            } finally {
                Restart-UltixExplorerSafe -Module "Z3_Registry"
                if ($shellState.ExplorerKilled) {
                    $shellState.ExplorerRestarted = $true
                    if ($null -ne $UltixSync) { $UltixSync.ExplorerRestarted = $true }
                }
                if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
            }

            return [PSCustomObject]@{
                UltixStartMenuResult = $true
                ErrorCount           = $errorCount
                Operation            = "Revert"
                ExplorerRestarted    = $shellState.ExplorerRestarted
            }
        } -OnComplete ({
            param($taskOut)
            Update-Progress 0
            $res      = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixStartMenuResult"
            $errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }
            if ($errCount -gt 0) {
                Write-GUI " -> [!] Start Menu revert finished with $errCount error(s)."
            } else {
                Write-GUI " -> Start Menu layout and view settings restored."
            }
            if ($null -eq $UltixSync) {
                Write-GUI ""
            }
        }.GetNewClosure())
        return
    }

    Write-GUI " -> Initializing deterministic Start Menu reset (3-Icon + Classic List + No Recent Files)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $shellState = @{ ExplorerKilled = $false; ExplorerRestarted = $false }

        $pkgDir = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages" -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1

        if ($null -eq $pkgDir) {
            Write-GUI "    [ERROR] StartMenuExperienceHost package directory not found. Aborting."
            return [PSCustomObject]@{ UltixStartMenuResult = $true; ErrorCount = 1; ExplorerRestarted = $false; Operation = "Apply" }
        }

        $startStatePath   = Join-Path -Path $pkgDir.FullName -ChildPath "LocalState"
        $provGuid         = "B5292708-1619-419B-9923-E5D9F3925E71"
        $enrollmentPath   = "HKLM:\SOFTWARE\Microsoft\Enrollments\$provGuid"
        $providerPath     = "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid\default\Device\Start"
        $policyDevicePath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start"
        $policyLegacyPath = "HKLM:\SOFTWARE\Microsoft\PolicyManager\device\Start"
        $policyUserPath   = "HKCU:\Software\Microsoft\Windows\CurrentVersion\PolicyManager\current\user\Start"

        # Minimal 3-icon layout: Microsoft Edge, Windows Settings, File Explorer
        $cleanPinsJson = '{"pinnedList":[{"desktopAppId":"MSEdge"},{"packagedAppId":"windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel"},{"desktopAppId":"Microsoft.Windows.Explorer"}]}'

        $hadEnrollmentBefore = $true
        $errorCount          = 0

        try {
            # Stage 1: ContentDeliveryManager lockdown + Disable Recent Files & Force Classic List View
            if ($null -ne $UltixSync) { $UltixSync.Progress = 15 }
            Write-GUI " -> [1/7] Disabling ContentDeliveryManager, Recent Files & forcing Classic Alphabetical List..."
            $cdmPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
            if (Test-Path -LiteralPath $cdmPath) {
                foreach ($cdmName in @("OemPreInstalledAppsEnabled", "PreInstalledAppsEnabled", "PreInstalledAppsEverEnabled", "SilentInstalledAppsEnabled", "ContentDeliveryAllowed", "SubscribedContentEnabled")) {
                    Set-UltixRegValue -Path $cdmPath -Name $cdmName -Value 0 -Type DWord -Module "Z3_Registry"
                }
                Remove-UltixRegItem -Path "$cdmPath\SuggestedApps" -IgnoreMissing -Module "Z3_Registry"
            }

            $advPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
            if (Test-Path -LiteralPath $advPath) {
                Set-UltixRegValue -Path $advPath -Name "Start_TrackDocs" -Value 0 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path $advPath -Name "Start_TrackProgs" -Value 0 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path $advPath -Name "Start_IrisRecommendations" -Value 0 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path $advPath -Name "Start_AccountNotifications" -Value 0 -Type DWord -Module "Z3_Registry"
                Set-UltixRegValue -Path $advPath -Name "Start_Layout" -Value 1 -Type DWord -Module "Z3_Registry"
            }

            $expPolPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer"
            Set-UltixRegValue -Path $expPolPath -Name "HideRecommendedSection" -Value 1 -Type DWord -Module "Z3_Registry"
            Set-UltixRegValue -Path $expPolPath -Name "NoRecentDocsHistory" -Value 1 -Type DWord -Module "Z3_Registry"

            # Purge Recent JumpList AutomaticDestinations & Recent shortcuts
            $recentDir = "$env:APPDATA\Microsoft\Windows\Recent"
            if (Test-Path -LiteralPath $recentDir) {
                try {
                    [void](Invoke-UltixStep -Command "Remove-Item -Path '$recentDir\*','$recentDir\AutomaticDestinations\*' -Force" -Action {
                        $deletedCount = 0
                        $lockedCount  = 0
                        $firstErr     = ""
                        foreach ($dirPath in @($recentDir, (Join-Path -Path $recentDir -ChildPath "AutomaticDestinations"))) {
                            if (-not (Test-Path -LiteralPath $dirPath)) { continue }
                            foreach ($fileItem in @(Get-ChildItem -LiteralPath $dirPath -File -Force -ErrorAction SilentlyContinue)) {
                                try {
                                    Remove-Item -LiteralPath $fileItem.FullName -Force -ErrorAction Stop
                                    $deletedCount++
                                } catch {
                                    $lockedCount++
                                    if ([string]::IsNullOrEmpty($firstErr)) {
                                        $firstErr = "$($fileItem.Name): $($_.Exception.Message)"
                                    }
                                }
                            }
                        }
                        if ($lockedCount -gt 0) {
                            throw "Cleared $deletedCount file(s); $lockedCount locked/failed ($firstErr)"
                        }
                        "Cleared $deletedCount Recent/JumpList file(s)"
                    } -Module "Z3_Registry")
                } catch {
                    Write-GUI "    [!] Recent/JumpList cleanup incomplete: $($_.Exception.Message)"
                }
            }

            # Stage 2: Temporary MDM Provider Registration
            if ($null -ne $UltixSync) { $UltixSync.Progress = 30 }
            Write-GUI " -> [2/7] Injecting temporary MDM PolicyManager provider context..."
            $hadEnrollmentBefore = (Test-Path -LiteralPath $enrollmentPath)
            [void](Invoke-UltixStep -Command "New-Item -Path '$enrollmentPath','$providerPath' -Force" -Action {
                if (-not (Test-Path -LiteralPath $enrollmentPath)) {
                    New-Item -Path $enrollmentPath -Force -ErrorAction Stop | Out-Null
                }
                Set-ItemProperty -LiteralPath $enrollmentPath -Name "EnrollmentState" -Value 1 -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath $enrollmentPath -Name "EnrollmentType" -Value 6 -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath $enrollmentPath -Name "IsFederated" -Value 0 -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath $enrollmentPath -Name "ProviderID" -Value "MS DM Server" -Type String -Force -ErrorAction Stop

                if (-not (Test-Path -LiteralPath $providerPath)) {
                    New-Item -Path $providerPath -Force -ErrorAction Stop | Out-Null
                }
                Set-ItemProperty -LiteralPath $providerPath -Name "ConfigureStartPins" -Value $cleanPinsJson -Type String -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath $providerPath -Name "ConfigureStartPins_LastWrite" -Value 1 -Type DWord -Force -ErrorAction Stop
                "Provisioned temporary MDM node ($provGuid)"
            } -Module "Z3_Registry")

            Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins" -Value $cleanPinsJson -Type String -Module "Z3_Registry"
            Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins_ProviderSet" -Value 1 -Type DWord -Module "Z3_Registry"
            Set-UltixRegValue -Path $policyDevicePath -Name "ConfigureStartPins_WinningProvider" -Value $provGuid -Type String -Module "Z3_Registry"

            # Stage 3: Purge CloudStore caches & lock AllAppsViewMode = 2 (Classic Alphabetical List)
            if ($null -ne $UltixSync) { $UltixSync.Progress = 45 }
            Write-GUI " -> [3/7] Purging CloudStore tile grid and enforcing AllAppsViewMode=2 (List View)..."
            $cloudStoreRoot = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current"
            if (Test-Path -LiteralPath $cloudStoreRoot) {
                try {
                    [void](Invoke-UltixStep -Command "Get-ChildItem '$cloudStoreRoot' | Where-Object { `$_.PSChildName -match 'start\.tilegrid|unifiedtile|start\.allapps|start\.properties' } | Remove-Item -Recurse -Force" -Action {
                        $relCsPath   = $cloudStoreRoot -replace '^HKCU:\\', ''
                        $csParent    = $null
                        $csSubNames  = @()
                        try {
                            $csParent = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($relCsPath, $false)
                            if ($null -ne $csParent) { $csSubNames = @($csParent.GetSubKeyNames()) }
                        } finally {
                            if ($null -ne $csParent) { $csParent.Dispose() }
                        }

                        $deletedKeys = 0
                        $failedKeys  = 0
                        $firstErr    = ""
                        foreach ($csChild in $csSubNames) {
                            if ($csChild -match "start\.tilegrid|unifiedtile|start\.allapps|start\.properties") {
                                $csPath = Join-Path -Path $cloudStoreRoot -ChildPath $csChild
                                try {
                                    Remove-Item -LiteralPath $csPath -Recurse -Force -ErrorAction Stop
                                    $deletedKeys++
                                } catch {
                                    $failedKeys++
                                    if ([string]::IsNullOrEmpty($firstErr)) {
                                        $firstErr = "$($csChild): $($_.Exception.Message)"
                                    }
                                }
                            }
                        }
                        if ($failedKeys -gt 0) {
                            throw "Purged $deletedKeys CloudStore key(s); $failedKeys locked/failed ($firstErr)"
                        }
                        "Purged $deletedKeys CloudStore Start cache key(s)"
                    } -Module "Z3_Registry")
                } catch {
                    Write-GUI "    [!] CloudStore cache purge incomplete: $($_.Exception.Message)"
                }
            }

            $startRegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Start"
            Remove-UltixRegItem -Path $startRegPath -IgnoreMissing -Module "Z3_Registry"
            # 2 = Classic Alphabetical List View (replaces Windows 11 25H2/26H2 Category Tiles = 0)
            Set-UltixRegValue -Path $startRegPath -Name "AllAppsViewMode" -Value 2 -Type DWord -Module "Z3_Registry"
            Set-UltixRegValue -Path $startRegPath -Name "ShowRecentList" -Value 0 -Type DWord -Module "Z3_Registry"
            Set-UltixRegValue -Path $startRegPath -Name "ShowFrequentList" -Value 0 -Type DWord -Module "Z3_Registry"

            # Stage 4: Backup original start2.bin once (skip if already cleaned)
            $origBin   = Join-Path $startStatePath "start2.bin"
            $bakDir    = "$env:LOCALAPPDATA\WinUltix"
            $bakBin    = "$bakDir\start2_backup.bin"
            $prevClean = (Get-ItemProperty -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -ErrorAction SilentlyContinue).StartMenuClearedSize
            $isAlreadyClean = ($null -ne $prevClean -and (Test-Path -LiteralPath $origBin) -and [math]::Abs((Get-Item -LiteralPath $origBin -Force).Length - $prevClean) -le 512)
            if ((Test-Path -LiteralPath $origBin) -and -not (Test-Path -LiteralPath $bakBin) -and -not $isAlreadyClean) {
                try {
                    [void](Invoke-UltixStep -Command "Copy-Item -LiteralPath '$origBin' -Destination '$bakBin' -Force" -Action {
                        if (-not (Test-Path -LiteralPath $bakDir)) { New-Item -Path $bakDir -ItemType Directory -Force -ErrorAction Stop | Out-Null }
                        Copy-Item -LiteralPath $origBin -Destination $bakBin -Force -ErrorAction Stop
                    } -SuccessOutput "Backed up original start2.bin" -Module "Z3_Registry")
                } catch {
                    Write-GUI "    [!] Failed to archive original start2_backup.bin: $($_.Exception.Message)"
                }
            }

            # Stage 5: Stop shell processes and wipe start*.bin (with attribute reset & locked-handle evacuation)
            if ($null -ne $UltixSync) { $UltixSync.Progress = 60 }
            Write-GUI " -> [4/7] Recycling Explorer & wiping locked start2.bin database..."
            [void](Stop-UltixProcess -Name @("StartMenuExperienceHost", "ShellExperienceHost") -Module "Z3_Registry")
            $expKill = Stop-UltixProcess -Name @("explorer") -Module "Z3_Registry" -PassThru
            if ($expKill.Killed -gt 0 -or $expKill.Exited -gt 0) { $shellState.ExplorerKilled = $true }
            Start-Sleep -Milliseconds 300
            [void](Stop-UltixProcess -Name @("StartMenuExperienceHost") -Module "Z3_Registry")

            [void](Invoke-UltixStep -Command "Remove-Item -Path '$startStatePath\start*.bin*' -Force" -Action {
                $evacuatedCount = 0
                for ($attempt = 1; $attempt -le 6; $attempt++) {
                    Get-ChildItem -Path $startStatePath -Filter "start*.bin*" -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        $binFull = $_.FullName
                        try {
                            $_.Attributes = 'Normal'
                            Remove-Item -LiteralPath $binFull -Force -ErrorAction Stop
                        } catch {
                            $trashBin = Join-Path -Path $env:TEMP -ChildPath "WinUltix_StartBin_$([guid]::NewGuid().ToString('N')).tmp"
                            try {
                                Move-Item -LiteralPath $binFull -Destination $trashBin -Force -ErrorAction Stop
                                $evacuatedCount++
                            } catch {
                                # Retry on next pass if file handle blocks rename
                            }
                        }
                    }
                    if (-not (Test-Path -LiteralPath (Join-Path $startStatePath "start2.bin"))) { break }
                    Start-Sleep -Milliseconds 60
                }
                if (Test-Path -LiteralPath (Join-Path $startStatePath "start2.bin")) {
                    throw "Unable to remove locked start2.bin after 6 attempts"
                }
                if ($evacuatedCount -gt 0) {
                    "Wiped start2.bin database (evacuated $evacuatedCount locked file(s) to %TEMP%)"
                } else {
                    "Wiped locked start2.bin database"
                }
            } -Module "Z3_Registry")

            # Best-effort cleanup of evacuated temp start*.bin files from %TEMP%
            $evacTempFiles = @(Get-ChildItem -LiteralPath $env:TEMP -Filter "WinUltix_StartBin_*.tmp" -File -Force -ErrorAction SilentlyContinue)
            if ($evacTempFiles.Count -gt 0) {
                $tmpDeleted = 0
                $tmpLocked  = 0
                foreach ($tmpFile in $evacTempFiles) {
                    try {
                        Remove-Item -LiteralPath $tmpFile.FullName -Force -ErrorAction Stop
                        $tmpDeleted++
                    } catch {
                        $tmpLocked++
                    }
                }
                if ($tmpLocked -gt 0) {
                    Write-GUI "    [!] Temp start*.bin cleanup in %TEMP%: removed $tmpDeleted, $tmpLocked still locked (will clear on next run)."
                } elseif ($tmpDeleted -gt 0) {
                    Write-GUI "    [OK] Cleaned $tmpDeleted temporary evacuated start*.bin file(s) from %TEMP%."
                }
            }

            Restart-UltixExplorerSafe -Module "Z3_Registry"
            if ($shellState.ExplorerKilled) {
                $shellState.ExplorerRestarted = $true
                if ($null -ne $UltixSync) { $UltixSync.ExplorerRestarted = $true }
            }
            Start-Sleep -Milliseconds 800

            # Stage 6: Trigger native compilation via Core_Runtime [WinUltix.AppActivator] COM interop
            if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }
            Write-GUI " -> [5/7] Invoking COM IApplicationActivationManager to compile clean start2.bin..."
            try {
                [void](Invoke-UltixStep -Command "(New-Object WinUltix.AppActivator).ActivateApplication('Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App', `$null, 0, [ref]`$activatedPid)" -Action {
                    $appActivator = $null
                    try {
                        $appActivator = New-Object WinUltix.AppActivator
                        [uint32]$activatedPid = 0
                        [void]$appActivator.ActivateApplication("Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy!App", $null, 0, [ref]$activatedPid)
                        "Activated StartMenuExperienceHost (PID: $activatedPid)"
                    } finally {
                        if ($null -ne $appActivator -and [System.Runtime.InteropServices.Marshal]::IsComObject($appActivator)) {
                            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($appActivator)
                        }
                    }
                } -Module "Z3_Registry")
            } catch {
                Write-GUI "    [!] COM AppActivator failed (StartMenuExperienceHost activation): $($_.Exception.Message)"
            }

            $compiledBinPath = Join-Path $startStatePath "start2.bin"
            $elapsed = 0
            while ($elapsed -lt 4500) {
                Start-Sleep -Milliseconds 250
                $elapsed += 250
                if (Test-Path -LiteralPath $compiledBinPath) {
                    $fileInfo = Get-Item -LiteralPath $compiledBinPath -Force -ErrorAction SilentlyContinue
                    if ($null -ne $fileInfo -and $fileInfo.Length -gt 1024) {
                        Start-Sleep -Milliseconds 600
                        break
                    }
                }
            }

            $newBinSize = 0
            if (Test-Path -LiteralPath $compiledBinPath) {
                $finalBinInfo = Get-Item -LiteralPath $compiledBinPath -Force -ErrorAction SilentlyContinue
                if ($null -ne $finalBinInfo) { $newBinSize = [int]$finalBinInfo.Length }
            }

            if ($newBinSize -gt 1024) {
                Set-UltixRegValue -Path "HKCU:\Software\WinUltix" -Name "StartMenuClearedSize" -Value $newBinSize -Type DWord -Module "Z3_Registry"
                Write-GUI "    [OK] Native start2.bin compiled ($newBinSize B - 3-Icon + Classic Alphabetical List + No Recent Files)."
            } else {
                $errorCount++
                $sizeDiag = if (Test-Path -LiteralPath $compiledBinPath) { "$newBinSize B (expected > 1024 B)" } else { "file not generated within 4500 ms" }
                Write-GUI "    [ERROR] Native start2.bin compilation validation failed: $sizeDiag."
            }
        } catch {
            $errorCount++
            Write-GUI "    [ERROR] Start Menu native compilation failed: $($_.Exception.Message)"
        } finally {
            # Stage 7: Deterministic MDM cleanup so pins remain unlocked (no silent drops)
            if ($null -ne $UltixSync) { $UltixSync.Progress = 90 }
            Write-GUI " -> [6/7] Stripping temporary MDM PolicyManager locks..."
            foreach ($polPath in @($policyDevicePath, $policyLegacyPath, $policyUserPath, "HKCU:\Software\Microsoft\PolicyManager\current\user\Start")) {
                if (Test-Path -LiteralPath $polPath) {
                    foreach ($polProp in @("ConfigureStartPins", "ConfigureStartPins_ProviderSet", "ConfigureStartPins_WinningProvider")) {
                        try {
                            Remove-UltixRegItem -Path $polPath -Name $polProp -IgnoreMissing -Module "Z3_Registry"
                        } catch {
                            $errorCount++
                            Write-GUI "    [ERROR] Failed to remove MDM lock ($polPath\$polProp): $($_.Exception.Message)"
                        }
                    }
                }
            }

            $providerRootKey = "HKLM:\SOFTWARE\Microsoft\PolicyManager\Providers\$provGuid"
            if (Test-Path -LiteralPath $providerRootKey) {
                try {
                    Remove-UltixRegItem -Path $providerRootKey -IgnoreMissing -Module "Z3_Registry"
                } catch {
                    $errorCount++
                    Write-GUI "    [ERROR] Failed to remove MDM provider key ($providerRootKey): $($_.Exception.Message)"
                }
            }

            if (-not $hadEnrollmentBefore -and (Test-Path -LiteralPath $enrollmentPath)) {
                try {
                    Remove-UltixRegItem -Path $enrollmentPath -IgnoreMissing -Module "Z3_Registry"
                } catch {
                    $errorCount++
                    Write-GUI "    [ERROR] Failed to remove temporary MDM enrollment key ($enrollmentPath): $($_.Exception.Message)"
                }
            }

            try {
                [void](Stop-UltixProcess -Name @("StartMenuExperienceHost") -Module "Z3_Registry")
            } catch {
                Write-GUI "    [!] Failed to recycle StartMenuExperienceHost: $($_.Exception.Message)"
            }

            Restart-UltixExplorerSafe -Module "Z3_Registry"
            if ($shellState.ExplorerKilled) {
                $shellState.ExplorerRestarted = $true
                if ($null -ne $UltixSync) { $UltixSync.ExplorerRestarted = $true }
            }
        }

        # Stage 8: Default User provisioning via unified wrapper
        if ($null -ne $UltixSync) { $UltixSync.Progress = 95 }
        Write-GUI " -> [7/7] Provisioning Default User profile LayoutModification.json..."
        $defaultShellPath = "$env:SystemDrive\Users\Default\AppData\Local\Microsoft\Windows\Shell"
        $defaultJsonPath  = Join-Path -Path $defaultShellPath -ChildPath "LayoutModification.json"
        try {
            [void](Invoke-UltixStep -Command "Set-Content -LiteralPath '$defaultJsonPath' -Encoding UTF8 -Force" -Action {
                if (-not (Test-Path -LiteralPath $defaultShellPath)) {
                    New-Item -Path $defaultShellPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
                }
                Set-Content -LiteralPath $defaultJsonPath -Value $cleanPinsJson -Encoding UTF8 -Force -ErrorAction Stop

                $defaultPkgPath = "$env:SystemDrive\Users\Default\AppData\Local\Packages"
                if (Test-Path -LiteralPath $defaultPkgPath) {
                    foreach ($defPkg in @(Get-ChildItem -LiteralPath $defaultPkgPath -Filter "Microsoft.Windows.StartMenuExperienceHost_*" -Directory -ErrorAction SilentlyContinue)) {
                        $defState = Join-Path -Path $defPkg.FullName -ChildPath "LocalState"
                        if (Test-Path -LiteralPath $defState) {
                            foreach ($defBin in @(Get-ChildItem -LiteralPath $defState -Filter "start*.bin*" -File -Force -ErrorAction SilentlyContinue)) {
                                Remove-Item -LiteralPath $defBin.FullName -Force -ErrorAction Stop
                            }
                        }
                    }
                }
                "Provisioned Default User LayoutModification.json"
            } -Module "Z3_Registry")
            Write-GUI "    [OK] Default User LayoutModification.json provisioned."
        } catch {
            $errorCount++
            Write-GUI "    [ERROR] Default User LayoutModification.json provisioning failed: $($_.Exception.Message)"
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
        return [PSCustomObject]@{
            UltixStartMenuResult = $true
            ErrorCount           = $errorCount
            Operation            = "Apply"
            ExplorerRestarted    = $shellState.ExplorerRestarted
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $res      = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixStartMenuResult"
        $errCount = if ($null -ne $res) { [int]$res.ErrorCount } else { 0 }
        if ($errCount -gt 0) {
            Write-GUI " -> [!] Start Menu reset finished with $errCount error(s)."
        }
        if ($null -eq $UltixSync) {
            Write-GUI ""
        }
    }.GetNewClosure())
}

function Get-PowerDisplayState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    # 1. System Hibernation (hiberfil.sys)
    $hiberVal = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Power" -Name "HibernateEnabled" -ErrorAction SilentlyContinue).HibernateEnabled
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Power: Disable Hibernation & Purge hiberfil.sys"
        IsDetected    = ($null -eq $hiberVal -or $hiberVal -ne 0)
        ActionData    = @{ Type = "Hiber" }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }

    # 2. System Standby / Sleep Timeout (SUB_SLEEP -> STANDBYIDLE)
    $standbySec = Get-UltixPowerAcIndex -SubGroupGuid "238c9fa8-0aad-41ed-83f4-97be242c8f20" -SettingGuid "29f6c1db-86da-48c5-9fdb-f2b67b1f44da" -IncludeHidden
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Power: Disable System Sleep / Standby Timeout (Current AC: $(if ($null -ne $standbySec) { "$standbySec s" } else { 'N/A' }))"
        IsDetected    = ($null -eq $standbySec -or $standbySec -ne 0)
        ActionData    = @{ Type = "PowerCfg"; Sub = "238c9fa8-0aad-41ed-83f4-97be242c8f20"; Guid = "29f6c1db-86da-48c5-9fdb-f2b67b1f44da"; OptAC = 0; OptDC = 0; DefAC = 1800; DefDC = 900 }
    })

    # 3. Display Turn-Off Timeout (SUB_VIDEO -> VIDEOIDLE >= 3600s or 0)
    $videoSec = Get-UltixPowerAcIndex -SubGroupGuid "7516b95f-f776-4464-8c53-06167f40cc99" -SettingGuid "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e" -IncludeHidden
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Display: Set Monitor Turn-Off Timeout to 60 Min (Current AC: $(if ($null -ne $videoSec) { "$([math]::Round($videoSec / 60)) min" } else { 'N/A' }))"
        IsDetected    = ($null -eq $videoSec -or ($videoSec -ne 0 -and $videoSec -lt 3600))
        ActionData    = @{ Type = "PowerCfg"; Sub = "7516b95f-f776-4464-8c53-06167f40cc99"; Guid = "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e"; OptAC = 3600; OptDC = 3600; DefAC = 900; DefDC = 300 }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 50 }

    # 4. Hard Disk / SATA AHCI Spin-Down Timeout (SUB_DISK -> DISKIDLE = 0)
    $diskSec = Get-UltixPowerAcIndex -SubGroupGuid "0012ee47-9041-4b5d-9b77-535fba8b1442" -SettingGuid "6738e2c4-e8a5-4a42-b16a-e040e769756e" -IncludeHidden
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Storage: Disable HDD / SATA Controller Spin-Down (Current AC: $(if ($null -ne $diskSec) { "$diskSec s" } else { 'N/A' }))"
        IsDetected    = ($null -eq $diskSec -or $diskSec -ne 0)
        ActionData    = @{ Type = "PowerCfg"; Sub = "0012ee47-9041-4b5d-9b77-535fba8b1442"; Guid = "6738e2c4-e8a5-4a42-b16a-e040e769756e"; OptAC = 0; OptDC = 0; DefAC = 1200; DefDC = 600 }
    })

    # 5. USB Selective Suspend (SUB_USB -> USBSELECTIVESUSPEND = 0)
    $usbVal = Get-UltixPowerAcIndex -SubGroupGuid "2a737441-1930-4402-8d77-b2bebba308a3" -SettingGuid "48e6b7a6-50f5-4782-a5d4-53bb8f07e226" -IncludeHidden
    $usbLabel = if ($usbVal -eq 0) { "Disabled" } elseif ($usbVal -eq 1) { "Enabled" } else { "N/A" }
    $results.Add([PSCustomObject]@{
        UIDisplayName = "USB: Disable USB Selective Suspend - Protects DACs/VR/Dongles (Current: $usbLabel)"
        IsDetected    = ($null -eq $usbVal -or $usbVal -ne 0)
        ActionData    = @{ Type = "PowerCfg"; Sub = "2a737441-1930-4402-8d77-b2bebba308a3"; Guid = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 1 }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 75 }

    # 6. Power Plan PCIe Link State Power Management (SUB_PCIEXPRESS -> ASPM = 0)
    $pcieVal = Get-UltixPowerAcIndex -SubGroupGuid "501a4d13-42af-4429-9fd1-a8218c268e20" -SettingGuid "ee12f906-d277-404b-b6da-e5fa1a576df5" -IncludeHidden
    $pcieLabel = switch ($pcieVal) { 0 { "Off" } 1 { "Moderate" } 2 { "Max Saving" } default { "N/A" } }
    $results.Add([PSCustomObject]@{
        UIDisplayName = "PCIe: Disable Plan Link State Power Management (Current AC: $pcieLabel)"
        IsDetected    = ($null -eq $pcieVal -or $pcieVal -ne 0)
        ActionData    = @{ Type = "PowerCfg"; Sub = "501a4d13-42af-4429-9fd1-a8218c268e20"; Guid = "ee12f906-d277-404b-b6da-e5fa1a576df5"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 2 }
    })

    # 7. Display Content Adaptive Brightness Control (CABC / Adaptive Dimming = 0)
    $cabcVal = Get-UltixPowerAcIndex -SubGroupGuid "7516b95f-f776-4464-8c53-06167f40cc99" -SettingGuid "aded5e82-b909-4619-9949-f5d71dac0bcb" -IncludeHidden
    $cabcReg = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "DisableCABC" -ErrorAction SilentlyContinue).DisableCABC
    $isCabcOpt = (($null -eq $cabcVal -or $cabcVal -eq 0) -and $cabcReg -eq 1)
    $cabcStatus = "Current AC: $(if($null -ne $cabcVal){$cabcVal}else{'N/A'}), Reg: $(if($cabcReg -eq 1){'Disabled'}else{'Default'})"
    $results.Add([PSCustomObject]@{
        UIDisplayName = "Display: Disable Content Adaptive Brightness (CABC / OLED Auto-Dimming) ($cabcStatus)"
        IsDetected    = (-not $isCabcOpt)
        ActionData    = @{ Type = "CABC"; Sub = "7516b95f-f776-4464-8c53-06167f40cc99"; Guid = "aded5e82-b909-4619-9949-f5d71dac0bcb"; OptAC = 0; OptDC = 0; DefAC = 1; DefDC = 1 }
    })

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return @($results)
}

function Invoke-ApplyPowerDisplay {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @()
    )
    if ($SelectedItems.Count -eq 0) { Write-GUI " -> No power/display items selected."; return }

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $Operation) -ScriptBlock {
        param([array]$Items, [string]$Op)
        $total      = $Items.Count
        $current    = 0
        $errorCount = 0
        $verb       = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 90)
                $UltixSync.Logs.Enqueue(" -> $($verb): $($item.UIDisplayName)")
            } else {
                Update-Progress ([int](($current / $total) * 90))
                Write-GUI " -> $($verb): $($item.UIDisplayName)"
            }

            $d = $item.ActionData
            try {
                if ($d.Type -eq "Hiber") {
                    $hiberArg = if ($Op -eq 'Apply') { "off" } else { "on" }
                    $ecHiber  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/hibernate", $hiberArg) -Module "Z3_Registry"
                    if ($ecHiber -ne 0) {
                        $errorCount++
                        Write-GUI "    [ERROR] powercfg /hibernate $hiberArg failed (ExitCode: $ecHiber)."
                    }
                } elseif ($d.Type -eq "PowerCfg") {
                    $acVal = if ($Op -eq 'Apply') { $d.OptAC } else { $d.DefAC }
                    $dcVal = if ($Op -eq 'Apply') { $d.OptDC } else { $d.DefDC }
                    $ecAc  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$acVal") -Module "Z3_Registry"
                    $ecDc  = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$dcVal") -Module "Z3_Registry"
                    if ($ecAc -ne 0 -or $ecDc -ne 0) {
                        $errorCount++
                        Write-GUI "    [ERROR] powercfg update failed for $($item.UIDisplayName) (AC ExitCode: $ecAc, DC ExitCode: $ecDc; GUID may be unsupported on S0/firmware)."
                    }
                } elseif ($d.Type -eq "CABC") {
                    $gfxKey      = "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers"
                    $hasCabcGuid = ($null -ne (Get-UltixPowerAcIndex -SubGroupGuid $d.Sub -SettingGuid $d.Guid -IncludeHidden))
                    if ($Op -eq 'Apply') {
                        if ($hasCabcGuid) {
                            $ecAc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.OptAC)") -Module "Z3_Registry"
                            $ecDc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.OptDC)") -Module "Z3_Registry"
                            if ($ecAc -ne 0 -or $ecDc -ne 0) {
                                $errorCount++
                                Write-GUI "    [ERROR] powercfg CABC update failed (AC ExitCode: $ecAc, DC ExitCode: $ecDc)."
                            }
                        }
                        Set-UltixRegValue -Path $gfxKey -Name "DisableCABC" -Value 1 -Type DWord -Module "Z3_Registry"
                    } else {
                        if ($hasCabcGuid) {
                            $ecAc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setacvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.DefAC)") -Module "Z3_Registry"
                            $ecDc = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setdcvalueindex", "SCHEME_CURRENT", $d.Sub, $d.Guid, "$($d.DefDC)") -Module "Z3_Registry"
                            if ($ecAc -ne 0 -or $ecDc -ne 0) {
                                $errorCount++
                                Write-GUI "    [ERROR] powercfg CABC revert failed (AC ExitCode: $ecAc, DC ExitCode: $ecDc)."
                            }
                        }
                        Remove-UltixRegItem -Path $gfxKey -Name "DisableCABC" -IgnoreMissing -Module "Z3_Registry"
                    }
                }
            } catch {
                $errorCount++
                Write-GUI "    [ERROR] Failed on $($item.UIDisplayName): $($_.Exception.Message)"
            }
        }

        try {
            $ecActive = Invoke-UltixExe -FilePath "powercfg.exe" -Arguments @("/setactive", "SCHEME_CURRENT") -Module "Z3_Registry"
            if ($ecActive -ne 0) {
                $errorCount++
                Write-GUI "    [ERROR] powercfg /setactive SCHEME_CURRENT failed (ExitCode: $ecActive)."
            }
        } catch {
            $errorCount++
            Write-GUI "    [ERROR] Failed to activate power scheme (SCHEME_CURRENT): $($_.Exception.Message)"
        }

        if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
        return [PSCustomObject]@{
            UltixPowerResult = $true
            ErrorCount       = $errorCount
            Operation        = $Op
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $resObj   = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixPowerResult"
        $errCount = if ($null -ne $resObj) { [int]$resObj.ErrorCount } else { 0 }
        if ($errCount -gt 0) {
            Write-GUI " -> [!] Power & Display subsystem configuration finished with $errCount error(s) ($Operation)."
        } else {
            Write-GUI " -> Power & Display subsystem configuration completed ($Operation)."
        }
        if ($null -eq $UltixSync) {
            Write-GUI ""
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z3: UI INITIALIZATION (TWEAKS, SHELL, POWER & GAMING)
# ------------------------------------------
function Initialize-Z3UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tabReg = New-Object System.Windows.Forms.TabPage
    $tabReg.Text = "Tweaks"
    $tabReg.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    $invokeRegCategory = ({
        param(
            [string]$ScannerFn,
            [string]$CategoryName,
            [string]$ModalTitle,
            [string]$AuditHeader,
            [switch]$RefreshShell,
            [switch]$AuditOnly
        )
        Invoke-UltixAuditFlow `
            -ScannerFunction $ScannerFn `
            -AuditLabel $AuditHeader `
            -ModalTitle $ModalTitle `
            -ModalDescription "Select tweaks to apply or revert." `
            -ExecutorFunction "Invoke-ApplyRegistry" `
            -ExecutorExtraParams @{
                CategoryName = $CategoryName
                RefreshShell = $RefreshShell.IsPresent
            } `
            -ControlsToDisable $allTabButtons.ToArray() `
            -AuditOnly:$AuditOnly.IsPresent `
            -AuditPrefix "To Optimize" `
            -EnableRevert
    }.GetNewClosure())

    # 1. Taskbar & Start Menu
    $rowTaskbar = New-UltixActionRow -Parent $tabReg -Y 20 -MainRGB @(55, 58, 64) `
        -Text "Taskbar & Start Menu Tweaks" `
        -Description "Aligns the taskbar to the left, kills Bing search assistants, disables notifications bloat, and hides Widgets (with UCPD.sys bypass)." `
        -AuditDescription "AUDIT: Verifies taskbar alignment policy, Start Menu layouts, Widgets state, and Bing locks." `
        -OnClick ({ & $invokeRegCategory "Get-RegState_Taskbar" "Taskbar" "WinUltix - Taskbar Tweaks" "Taskbar & Start Menu" -RefreshShell }.GetNewClosure()) `
        -OnAudit ({ & $invokeRegCategory "Get-RegState_Taskbar" "Taskbar" "WinUltix - Taskbar Tweaks" "Taskbar & Start Menu" -AuditOnly }.GetNewClosure())

    # 2. Reset Start Menu Layout (3-Icon Clean + Backup Restore)
    $rowStartMenu = New-UltixActionRow -Parent $tabReg -Y 70 -MainRGB @(55, 58, 64) `
        -Text "Reset Start Menu Layout (Clean 3-Icon)" `
        -Description "Backs up your current start2.bin database, wipes promotional tiles, and compiles a clean 3-icon layout (Edge, Settings, Explorer) with full Revert support." `
        -AuditDescription "AUDIT: Scans the size of the current Start Menu layout database (start2.bin), backup state, and checks for residual MDM locks." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-StartMenuState" -AuditLabel "Start Menu Layout" -ModalTitle "WinUltix - Clean Start Menu Compiler" -ModalDescription "Click 'Execute Selected' to compile a clean 3-icon Start Menu (backs up start2.bin), or 'Revert Selected' to restore your original start2_backup.bin." -ExecutorFunction "Clear-StartMenu" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({ Invoke-StartMenuAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 3. File Explorer & Context Menu
    $rowExplorer = New-UltixActionRow -Parent $tabReg -Y 120 -MainRGB @(55, 58, 64) `
        -Text "File Explorer & Context Menu" `
        -Description "Restores the classic Windows 10 right-click context menu, shows file extensions, unpins OneDrive, and runs folder windows in a separate process." `
        -AuditDescription "AUDIT: Verifies classic context menu CLSID registration and File Explorer performance flags." `
        -OnClick ({ & $invokeRegCategory "Get-RegState_Explorer" "Explorer" "WinUltix - Explorer Tweaks" "File Explorer" -RefreshShell }.GetNewClosure()) `
        -OnAudit ({ & $invokeRegCategory "Get-RegState_Explorer" "Explorer" "WinUltix - Explorer Tweaks" "File Explorer" -AuditOnly }.GetNewClosure())

    # 4. OS Annoyances (Modern Standby S0 / Sticky Keys / AutoPlay)
    $rowAnnoy = New-UltixActionRow -Parent $tabReg -Y 170 -MainRGB @(55, 58, 64) `
        -Text "OS Annoyances (Modern Standby / Keys)" `
        -Description "Disables Modern Standby S0 (forces hardware S3 sleep), blocks AutoPlay across all drives, and disables Sticky/Filter/Toggle Keys popups." `
        -AuditDescription "AUDIT: Verifies Modern Standby S0 override, AutoPlay policy, and Sticky Keys blockade." `
        -OnClick ({ & $invokeRegCategory "Get-RegState_Annoyances" "Annoyances" "WinUltix - OS Annoyances" "OS Annoyances" }.GetNewClosure()) `
        -OnAudit ({ & $invokeRegCategory "Get-RegState_Annoyances" "Annoyances" "WinUltix - OS Annoyances" "OS Annoyances" -AuditOnly }.GetNewClosure())

    # 5. Optimize Power & Display (7-Point)
    $rowPower = New-UltixActionRow -Parent $tabReg -Y 220 -MainRGB @(55, 58, 64) `
        -Text "Optimize Power & Display (7-Point)" `
        -Description "7-Point Power & Display tuner: Disables Hibernation (hiberfil.sys), Sleep/SATA spin-down, USB Selective Suspend (protects DACs/8K mice), PCIe ASPM, and OLED CABC dimming." `
        -AuditDescription "AUDIT: Verifies active Power Plan timeouts, USB Selective Suspend, PCIe ASPM, CABC, and Hibernation state." `
        -OnClick ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-PowerDisplayState" -AuditLabel "Power & Display Subsystem" -ModalTitle "WinUltix - Power & Display Optimizer" -ModalDescription "Select power and display parameters to enforce or revert to Windows defaults." -ExecutorFunction "Invoke-ApplyPowerDisplay" -ControlsToDisable $allTabButtons.ToArray() -EnableRevert
        }.GetNewClosure()) `
        -OnAudit ({
            Invoke-UltixAuditFlow -ScannerFunction "Get-PowerDisplayState" -AuditLabel "Power & Display Subsystem" -ControlsToDisable $allTabButtons.ToArray() -AuditOnly -AuditPrefix "Unoptimized"
        }.GetNewClosure())

    # 6. Hard Mouse Acceleration Disable (1:1 Raw Input)
    $rowMouse = New-UltixActionRow -Parent $tabReg -Y 270 -MainRGB @(45, 85, 125) `
        -Text "Hard Mouse Acceleration Disable (1:1)" `
        -Description "Enforces pure 1:1 raw pointer input by disabling 'Enhance pointer precision' and zeroing acceleration thresholds." `
        -AuditDescription "AUDIT: Scans HKCU\Control Panel\Mouse for pointer acceleration thresholds." `
        -OnClick ({ & $invokeRegCategory "Get-RegState_Mouse" "Mouse" "WinUltix - Raw Input Enforcer" "Mouse Acceleration" }.GetNewClosure()) `
        -OnAudit ({ & $invokeRegCategory "Get-RegState_Mouse" "Mouse" "WinUltix - Raw Input Enforcer" "Mouse Acceleration" -AuditOnly }.GetNewClosure())

    # 7. Hardware and Gaming (Extreme)
    $rowGaming = New-UltixActionRow -Parent $tabReg -Y 320 -MainRGB @(135, 50, 50) `
        -Text "Hardware & Gaming Registry (Extreme)" `
        -Description "Enforces MMCSS gaming thread priorities, disables GameDVR, disables Multiplane Overlay (MPO - fixes VRR/OLED flicker), enables Flip Model, and tunes VBS/HVCI." `
        -AuditDescription "AUDIT: Verifies MMCSS limits, MPO state, GameDVR, HAGS, and VBS/HVCI flags." `
        -OnClick ({ & $invokeRegCategory "Get-RegState_Gaming" "Gaming" "WinUltix - Extreme Gaming Profile" "Hardware & Gaming" }.GetNewClosure()) `
        -OnAudit ({ & $invokeRegCategory "Get-RegState_Gaming" "Gaming" "WinUltix - Extreme Gaming Profile" "Hardware & Gaming" -AuditOnly }.GetNewClosure())

    foreach ($row in @($rowTaskbar, $rowStartMenu, $rowExplorer, $rowAnnoy, $rowPower, $rowMouse, $rowGaming)) {
        $allTabButtons.AddRange($row.Controls)
    }

    $TabControl.Controls.Add($tabReg)
}