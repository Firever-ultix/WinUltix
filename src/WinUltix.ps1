# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# MODULAR MAIN LAUNCHER
# ==========================================
$ps51Exe   = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$isDesktop = ($PSVersionTable.PSEdition -eq 'Desktop' -or $PSVersionTable.PSVersion.Major -le 5)
$isAdmin   = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isDesktop -or -not $isAdmin) {
    if (-not [string]::IsNullOrWhiteSpace($PSCommandPath) -and (Test-Path -LiteralPath $PSCommandPath)) {
        $spArgs = @{
            FilePath     = $ps51Exe
            ArgumentList = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File `"$PSCommandPath`""
        }
        if (-not $isAdmin) {
            $spArgs.Verb = "RunAs"
        }
        if (-not $isDesktop) {
            Write-Warning "WinUltix targets Windows PowerShell 5.1 (.NET Framework 4.x). Relaunching in Windows PowerShell 5.1..."
        }
        Start-Process @spArgs
    } elseif (-not $isDesktop) {
        Write-Warning "WinUltix requires Windows PowerShell 5.1 (powershell.exe), not PowerShell 7 (pwsh)."
    } else {
        Write-Warning "WinUltix requires Administrator privileges. Please launch Windows PowerShell as Administrator."
    }
    return
}

$Global:AppVersion = "v3.45"

# ------------------------------------------
# 1. MODULE LOADING (ARCHITECTURE MANIFESTS)
# ------------------------------------------
$ScriptDir = Split-Path $script:MyInvocation.MyCommand.Path
$ModulesDir = Join-Path $ScriptDir "Modules"

# Snapshot existing session Function -> ScriptBlock references before loading WinUltix modules
$baselineFunctions = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($fn in (Get-ChildItem -Path Function:\)) {
    $baselineFunctions[$fn.Name] = $fn.ScriptBlock
}

# Core_Runtime: Single-pass C# P/Invoke runtime (DWM, DPI, Shell, SCM Privileges, COM AppActivator, SMBIOS, CPU Topology, NtDll Timer/DPC, Kernel ETW, CfgMgr32 PnpTree, USB IOCTL, Dark WinForms controls & STA ExpertConsole) + icon/DWM helpers.
. (Join-Path $ModulesDir "Core_Runtime.ps1")

# Core_Engine: Zero-WMI OS/registry/service/process wrappers, Expert Console audit streamers, DNS/DoH catalog & active NIC resolver, and async Runspace engine ($UltixSync).
. (Join-Path $ModulesDir "Core_Engine.ps1")

# Core_UI: Main diagnostic log, live hardware banner, tab hints, reboot tracker, 4-color palette, live font scaling engine, button factories, and searchable Action/Grid modals.
. (Join-Path $ModulesDir "Core_UI.ps1")

# Z1_Cleanup: Deep disk & orphan hygiene (WU/CBS cache, Temp/Dumps, 3rd-party/GPU shader caches, Event Logs, DriverStore OEM INF Sweeper, Windows Installer MSI/MSP Sweeper, Surgical Registry Orphan Sweeper, Ghost Services, and NTFS Recycle Bin).
. (Join-Path $ModulesDir "Z1_Cleanup.ps1")

# Z2_Bloatware: Multi-profile OneDrive amputation, 68-target UWP Bloatware & Windows Recall/Copilot AI removal, FOD Preset, Appx Framework Garbage Collector, CBS Stubs, and 4 manual package/feature inspector grids.
. (Join-Path $ModulesDir "Z2_Bloatware.ps1")

# Z3_Registry: OS Tweaks, Taskbar (with UCPD.sys bypass), native 3-icon Start Menu compiler (with 26H2 Classic List view), File Explorer, Modern Standby S0, 7-Point Power & Display Optimizer, 1:1 Raw Mouse Input, and Extreme Gaming Registry.
. (Join-Path $ModulesDir "Z3_Registry.ps1")

# Z4_Services: Symmetrically revertible Office (Light) and Gaming (Heavy) service profiles, Telemetry Scheduled Tasks lockdown, and 3 interactive managers (System Services, Scheduled Tasks, and Deep Startup Manager).
. (Join-Path $ModulesDir "Z4_Services.ps1")

# Z5_Utilities: Security & Control module. Privacy & UWP AppPrivacy, Boot & UEFI WPBT block, 4-Layer USB Storage & BadUSB/DMA Perimeter Guard, Dual-Layer SRP+IFEO Execution Locks, Hardened DNS + Native DoH Enforcer, and classic Win32 applets.
. (Join-Path $ModulesDir "Z5_Utilities.ps1")

# Z6_Integrity: System First-Aid & OS repair (ChkDisk + DISM + SFC with fast health audit, WinSxS ResetBase compression, WMI repository salvage, Windows Update & CryptSvc reset, Network Stack refresh, Print Spooler First-Aid, and Icon Cache rebuild).
. (Join-Path $ModulesDir "Z6_Integrity.ps1")

# Z7A_PreFlight: Standalone Pre-Flight Game Mode generator (PerMonitorV2 DPI-aware desktop shortcut & PowerShell toggle for Affinity Lasso + Max CPPC with SYSTEM Dead Man's Switch).
. (Join-Path $ModulesDir "Z7A_PreFlight.ps1")

# Z7D_UsbClassifier: Shared USB/HID device role & friendly-name resolver used by Z7B_Diagnostics (USB XHCI Topology Map) and Z7C_BusNetwork (MSI Modal Endpoint Inspector).
. (Join-Path $ModulesDir "Z7D_UsbClassifier.ps1")

# Z7B_Diagnostics: Read-Only hardware diagnostics (USB XHCI Root-Hub Topology & Contention Mapper, WHEA OC Error Decoder, and 1Hz Live Kernel Interrupt/DPC Monitor).
. (Join-Path $ModulesDir "Z7B_Diagnostics.ps1")

# Z7C_BusNetwork: PCI MSI & Core 0 IRQ Affinity Enforcer with live Kernel ETW .sys DPC profiling, PCI endpoint inspector, and NDIS/TCP low-latency network tuner.
. (Join-Path $ModulesDir "Z7C_BusNetwork.ps1")

# Z7_Hardware: CPU, timer & storage tuners (Topology-Aware Affinity Lasso, CPPC Unhider + Dead Man's Switch, Quantum Scheduler Matrix, 0.5ms TSC Timer, NVMe/PCIe ASPM & MMAgent locks, JSON Snapshotter, and Hardware Tab UI).
. (Join-Path $ModulesDir "Z7_Hardware.ps1")

# Core_Profiles: Asynchronous JSON profile snapshotter (export, 2-pane Zero-Black-Boxes category preview modal, and selective isolated importer).
. (Join-Path $ModulesDir "Core_Profiles.ps1")

# Promote only functions defined/redefined by WinUltix modules to Global scope and register them for Runspace hydration
$Global:UltixToolkitFunctions = [System.Collections.Generic.List[string]]::new()
foreach ($fn in (Get-ChildItem -Path Function:\)) {
    $isToolkitFn = (-not $baselineFunctions.ContainsKey($fn.Name)) -or (-not [object]::ReferenceEquals($baselineFunctions[$fn.Name], $fn.ScriptBlock))
    if ($isToolkitFn) {
        $Global:UltixToolkitFunctions.Add($fn.Name)
        Set-Item -Path "Function:\global:$($fn.Name)" -Value $fn.ScriptBlock -Force -ErrorAction SilentlyContinue
    }
}

# ------------------------------------------
# 2. GLOBAL UI COMPONENTS
# ------------------------------------------
[WinUltix.NativeMethods]::EnableGdiDpiScaling()
[System.Windows.Forms.Application]::EnableVisualStyles()

$global:form = New-Object System.Windows.Forms.Form
$global:form.Text = "WinUltix - Ultimate System Toolkit $Global:AppVersion"
$global:form.Size = New-Object System.Drawing.Size(1280, 800)
$global:form.MinimumSize = New-Object System.Drawing.Size(1280, 750)
$global:form.StartPosition = "CenterScreen"
$global:form.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
$global:form.FormBorderStyle = "Sizable"
$global:form.MaximizeBox = $true
$global:form.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })

$fntDescBox = New-Object System.Drawing.Font("Consolas", 10, [System.Drawing.FontStyle]::Italic)
$fntInfoBox = New-Object System.Drawing.Font("Consolas", 10)

$global:descBox = New-Object System.Windows.Forms.TextBox
$global:descBox.Multiline = $true; $global:descBox.Location = New-Object System.Drawing.Point(440, 20)
$global:descBox.Size = New-Object System.Drawing.Size(800, 80)
$global:descBox.BackColor = [System.Drawing.Color]::FromArgb(255, 25, 25, 25); $global:descBox.ForeColor = [System.Drawing.Color]::LightSkyBlue; $global:descBox.ReadOnly = $true; $global:descBox.Font = $fntDescBox
$global:descBox.Text = "Hover over any button to see operation details."
$global:descBox.Anchor = 'Top, Left, Right'

$global:infoBox = New-Object System.Windows.Forms.RichTextBox
$global:infoBox.Multiline = $true
$global:infoBox.Location = New-Object System.Drawing.Point(440, 110)
$global:infoBox.Size = New-Object System.Drawing.Size(800, 610)
$global:infoBox.BackColor = [System.Drawing.Color]::FromArgb(255, 15, 15, 15)
$global:infoBox.ForeColor = [System.Drawing.Color]::LightGray
$global:infoBox.BorderStyle = "FixedSingle"
$global:infoBox.ReadOnly = $true
$global:infoBox.DetectUrls = $false
$global:infoBox.ScrollBars = "Vertical"
$global:infoBox.Font = $fntInfoBox
$global:infoBox.Anchor = 'Top, Bottom, Left, Right'
$global:infoBox.Add_HandleCreated({ [WinUltix.NativeMethods]::EnableDarkScrollbars($this.Handle) })

Write-UltixSystemBanner -StatusMessage "Ready for deployment. Modular architecture loaded successfully." -ShowQuickGuide

$global:tabControl = New-Object WinUltix.DarkTabControl
$global:tabControl.Font = Get-UltixFont -Role "TabHeader"
$global:tabControl.Location = New-Object System.Drawing.Point(10, 20)
$global:tabControl.Size = New-Object System.Drawing.Size(410, 700)
$global:tabControl.Anchor = 'Top, Bottom, Left'

$global:progBar = New-Object WinUltix.DarkProgressBar
$global:progBar.Location = New-Object System.Drawing.Point(440, 724)
$global:progBar.Size = New-Object System.Drawing.Size(258, 28)
$global:progBar.Minimum = 0
$global:progBar.Maximum = 100
$global:progBar.Anchor = 'Bottom, Left, Right'

# ------------------------------------------
# 3. MODULE INJECTION (TAB ORDER DEFINED HERE)
# ------------------------------------------
Initialize-Z1UI -TabControl $global:tabControl
Initialize-Z2UI -TabControl $global:tabControl
Initialize-Z3UI -TabControl $global:tabControl
Initialize-Z4UI -TabControl $global:tabControl
Initialize-Z5UI -TabControl $global:tabControl
Initialize-Z6UI -TabControl $global:tabControl
Initialize-Z7UI -TabControl $global:tabControl

$global:tabControl.Add_SelectedIndexChanged({ Restore-Log })
Restore-Log

# ------------------------------------------
# 4. GLOBAL FOOTER BUTTONS
# ------------------------------------------
$script:UltixExpertIconSet = $false
$global:btnExpertConsole = New-UltixButton -Parent $global:form -X 708 -Y 724 -Width 138 -Height 28 -RGB @(45, 45, 48) `
    -ForeColor ([System.Drawing.Color]::LightGray) -Anchor 'Bottom, Right' -Role "FooterButton" `
    -Text "[ Expert: OFF ]" `
    -Description "Toggles the dedicated live Expert Console window exposing exact PowerShell commands, registry writes, and exit codes in real time (independent of blocking modals)." `
    -OnClick {
        if (-not $script:UltixExpertIconSet) {
            Initialize-WinUltixIcon
            if ($null -ne $global:UltixAppIcon) {
                [WinUltix.ExpertConsole]::SetIcon($global:UltixAppIcon)
                $script:UltixExpertIconSet = $true
            }
        }
        $isNowOpen = [WinUltix.ExpertConsole]::Toggle()
        if ($isNowOpen) {
            Write-UltixExpertCommand -CommandText "Expert Command & Output Stream attached (PID: $PID | Dedicated STA Console Active)" -Module "SYSTEM"
            Write-UltixExpertResult -OutputText "[TIP] Closing [X] safely hides this window. Use toolbar for Clear, Copy All, Auto-Scroll, or On Top." -ExitCode 0 -Module "SYSTEM"
        }
    }
[WinUltix.ExpertConsole]::BindHostButton($global:btnExpertConsole)

$global:btnFontDec = New-UltixButton -Parent $global:form -X 856 -Y 724 -Width 42 -Height 28 -RGB @(45, 45, 48) `
    -ForeColor ([System.Drawing.Color]::LightSkyBlue) -Anchor 'Bottom, Right' -Role "FooterButton" `
    -Text "A-" `
    -Description "Decreases UI & modal button font size by 0.5 pt (Lower safety limit: -1.0 pt)." `
    -OnClick { Set-UltixFontScale -Delta -0.5 }
$global:btnFontDec.Enabled = ($global:UltixTypography.ScaleOffset -gt -1.0)

$global:btnFontInc = New-UltixButton -Parent $global:form -X 904 -Y 724 -Width 42 -Height 28 -RGB @(45, 45, 48) `
    -ForeColor ([System.Drawing.Color]::LightSkyBlue) -Anchor 'Bottom, Right' -Role "FooterButton" `
    -Text "A+" `
    -Description "Increases UI & modal button font size by 0.5 pt (Upper safety limit: +1.5 pt)." `
    -OnClick { Set-UltixFontScale -Delta 0.5 }
$global:btnFontInc.Enabled = ($global:UltixTypography.ScaleOffset -lt 1.5)

$btnExportLog = New-UltixButton -Parent $global:form -X 956 -Y 724 -Width 164 -Height 28 -RGB @(55, 58, 64) `
    -Anchor 'Bottom, Right' -Role "FooterButton" `
    -Text "Export Log to Desktop" `
    -Description "Exports the current main diagnostic log to a UTF-8 timestamped .txt file on your Desktop." `
    -OnClick {
        if ($global:infoBox.Text.Length -gt 0) {
            try {
                $desktop = [Environment]::GetFolderPath("Desktop")
                $logPath = Join-Path $desktop "WinUltix_Log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"
                [System.IO.File]::WriteAllText($logPath, $global:infoBox.Text, [System.Text.UTF8Encoding]::new($false))
                Write-GUI "-> Log successfully exported to: $logPath"
            } catch {
                Write-GUI "  [ERROR] Failed to export log: $($_.Exception.Message)"
            }
        } else {
            [System.Windows.Forms.MessageBox]::Show("Log is empty.", "Export Failed")
        }
    }

$btnClearLog = New-UltixButton -Parent $global:form -X 1130 -Y 724 -Width 110 -Height 28 -RGB @(45, 45, 48) `
    -ForeColor ([System.Drawing.Color]::LightGray) -Anchor 'Bottom, Right' -Role "FooterButton" `
    -Text "[ Clear Log ]" `
    -Description "Clears the main log output and reprints the live hardware & OS system banner." `
    -OnClick {
        $global:infoBox.Clear()
        Write-UltixSystemBanner -StatusMessage "Ready for deployment."
    }

[void](New-UltixButton -Parent $global:form -X 10 -Y 724 -Width 130 -Height 28 -RGB @(45, 45, 48) `
    -ForeColor ([System.Drawing.Color]::LightGray) -Anchor 'Bottom, Left' -Role "FooterButton" `
    -Text "[ About / GitHub ]" `
    -Description "Displays WinUltix version info, engineering credits, GitHub repository, and support links." `
    -OnClick {
    $aboutForm = New-Object System.Windows.Forms.Form
    $aboutForm.Text = "About WinUltix"
    $aboutForm.Size = New-Object System.Drawing.Size(420, 270)
    $aboutForm.StartPosition = "CenterParent"
    $aboutForm.FormBorderStyle = "FixedDialog"
    $aboutForm.MaximizeBox = $false
    $aboutForm.MinimizeBox = $false
    $aboutForm.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
    $aboutForm.Add_HandleCreated({ Enable-WinUltixDarkTitleBar -Form $this })

    $picLogo = New-Object System.Windows.Forms.PictureBox
    $picLogo.Location = New-Object System.Drawing.Point(20, 22)
    $picLogo.Size = New-Object System.Drawing.Size(64, 64)
    $picLogo.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom

    $disposeSrcLogo = $false
    $srcLogo = if ($null -ne $global:UltixHighResLogo) {
        $global:UltixHighResLogo
    } elseif ($null -ne $global:UltixAppIcon) {
        $disposeSrcLogo = $true
        $global:UltixAppIcon.ToBitmap()
    } else { $null }

    if ($null -ne $srcLogo) {
        $bmpLogo = New-Object System.Drawing.Bitmap(64, 64, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $gLogo   = [System.Drawing.Graphics]::FromImage($bmpLogo)
        try {
            $gLogo.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $gLogo.SmoothingMode     = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
            $gLogo.PixelOffsetMode   = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $gLogo.DrawImage($srcLogo, 0, 0, 64, 64)
        } finally {
            $gLogo.Dispose()
            if ($disposeSrcLogo) { $srcLogo.Dispose() }
        }
        $picLogo.Image = $bmpLogo
    }

    $aboutFonts = [System.Collections.Generic.List[System.Drawing.Font]]::new()
    $fntAboutTitle = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $fntAboutBody  = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $fntAboutLink  = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $fntAboutBtn   = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
    $aboutFonts.AddRange([System.Drawing.Font[]]@($fntAboutTitle, $fntAboutBody, $fntAboutLink, $fntAboutBtn))

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Location = New-Object System.Drawing.Point(98, 20)
    $lblTitle.Size = New-Object System.Drawing.Size(295, 24)
    $lblTitle.ForeColor = [System.Drawing.Color]::Cyan
    $lblTitle.Font = $fntAboutTitle
    $lblTitle.Text = "WinUltix $Global:AppVersion"

    $lblAbout = New-Object System.Windows.Forms.Label
    $lblAbout.Location = New-Object System.Drawing.Point(98, 46)
    $lblAbout.Size = New-Object System.Drawing.Size(295, 65)
    $lblAbout.ForeColor = [System.Drawing.Color]::LightGray
    $lblAbout.Font = $fntAboutBody
    $lblAbout.Text = "Ultimate Windows System and Hardware Toolkit`nArchitecture, Low-Level Engineering, Tests: Firever`n100% Native Zero-WMI | Symmetric Revert Engine"

    $linkGit = New-Object System.Windows.Forms.LinkLabel
    $linkGit.Location = New-Object System.Drawing.Point(20, 120)
    $linkGit.Size = New-Object System.Drawing.Size(370, 20)
    $linkGit.LinkColor = [System.Drawing.Color]::LightSkyBlue
    $linkGit.ActiveLinkColor = [System.Drawing.Color]::Cyan
    $linkGit.Font = $fntAboutLink
    $linkGit.Text = "https://github.com/Firever-ultix/WinUltix"
    $linkGit.Add_LinkClicked({
        try {
            Start-Process -FilePath "https://github.com/Firever-ultix/WinUltix" -ErrorAction Stop
        } catch {
            Write-GUI "  [ERROR] Failed to open GitHub link: $($_.Exception.Message)"
        }
    })

    $linkcoffee = New-Object System.Windows.Forms.LinkLabel
    $linkcoffee.Location = New-Object System.Drawing.Point(20, 145)
    $linkcoffee.Size = New-Object System.Drawing.Size(370, 20)
    $linkcoffee.LinkColor = [System.Drawing.Color]::LightSkyBlue
    $linkcoffee.ActiveLinkColor = [System.Drawing.Color]::Cyan
    $linkcoffee.Font = $fntAboutLink
    $linkcoffee.Text = "https://buymeacoffee.com/firever"
    $linkcoffee.Add_LinkClicked({
        try {
            Start-Process -FilePath "https://buymeacoffee.com/firever" -ErrorAction Stop
        } catch {
            Write-GUI "  [ERROR] Failed to open support link: $($_.Exception.Message)"
        }
    })
    
    $btnAboutOK = New-Object System.Windows.Forms.Button
    $btnAboutOK.Text = "Close"
    $btnAboutOK.Location = New-Object System.Drawing.Point(160, 185)
    $btnAboutOK.Size = New-Object System.Drawing.Size(90, 28)
    $btnAboutOK.Font = $fntAboutBtn
    $btnAboutOK.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
    $btnAboutOK.ForeColor = [System.Drawing.Color]::White
    $btnAboutOK.FlatStyle = "Flat"
    $btnAboutOK.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnAboutOK.Add_Click({ $aboutForm.Close() })
    
    $aboutForm.Controls.AddRange(@($picLogo, $lblTitle, $lblAbout, $linkGit, $linkcoffee, $btnAboutOK))
    $aboutForm.CancelButton = $btnAboutOK
    try {
        [void]$aboutForm.ShowDialog($global:form)
    } finally {
        if ($null -ne $picLogo.Image) { $picLogo.Image.Dispose() }
        $aboutForm.Dispose()
        foreach ($f in $aboutFonts) {
            if ($null -ne $f) { $f.Dispose() }
        }
    }
})

$btnExportProfile = New-UltixButton -Parent $global:form -X 150 -Y 724 -Width 130 -Height 28 -RGB @(45, 85, 125) `
    -Anchor 'Bottom, Left' -Role "FooterButton" `
    -Text "[ Export Profile ]" `
    -Description "Exports your active Registry tweaks, Start Menu layout, DNS/DoH profile, Quantum Scheduler, Power & Display settings, USB Guard, SRP locks, Services, and Hardware locks into a portable JSON snapshot." `
    -OnClick { Export-WinUltixProfile -ControlsToDisable @($btnExportProfile, $btnImportProfile, $global:tabControl) }

$btnImportProfile = New-UltixButton -Parent $global:form -X 290 -Y 724 -Width 130 -Height 28 -RGB @(135, 50, 50) `
    -Anchor 'Bottom, Left' -Role "FooterButton" `
    -Text "[ Import Profile ]" `
    -Description "Imports and enforces a previously saved WinUltix JSON configuration snapshot on this machine." `
    -OnClick { Import-WinUltixProfile -ControlsToDisable @($btnExportProfile, $btnImportProfile, $global:tabControl) }

$logCtxMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miLogCopy = $logCtxMenu.Items.Add("Copy Selected Text   [Ctrl+C]")
$miLogCopy.Add_Click({
    if ($global:infoBox.SelectionLength -gt 0) {
        try { $global:infoBox.Copy() } catch { }
    }
})
$miLogSelAll = $logCtxMenu.Items.Add("Select All   [Ctrl+A]")
$miLogSelAll.Add_Click({ $global:infoBox.SelectAll() })
[void]$logCtxMenu.Items.Add("-")
$miLogExport = $logCtxMenu.Items.Add("Export Log to Desktop")
$miLogExport.Add_Click({ $btnExportLog.PerformClick() }.GetNewClosure())
$miLogClear = $logCtxMenu.Items.Add("Clear Log")
$miLogClear.Add_Click({ $btnClearLog.PerformClick() }.GetNewClosure())
$logCtxMenu.Add_Opening({
    param($src, $e)
    $miLogCopy.Enabled   = ($global:infoBox.SelectionLength -gt 0)
    $miLogSelAll.Enabled = ($global:infoBox.TextLength -gt 0)
    $miLogExport.Enabled = ($global:infoBox.TextLength -gt 0)
}.GetNewClosure())
$global:infoBox.ContextMenuStrip = $logCtxMenu

$global:form.Controls.AddRange(@(
    $global:progBar, $global:descBox, $global:tabControl, $global:infoBox
))

# ------------------------------------------
# 5. INITIALIZE AND LAUNCH
# ------------------------------------------
foreach ($tab in $global:tabControl.TabPages) {
    foreach ($ctrl in $tab.Controls) {
        if ($ctrl -is [System.Windows.Forms.Label]) {
            $ctrl.UseMnemonic = $false
            if ($ctrl.ForeColor -eq [System.Drawing.Color]::DarkGray -and $ctrl.Font.Bold) {
                $ctrl.AccessibleName = "SectionHeader"
                $ctrl.Font = Get-UltixFont -Role "SectionHeader"
            }
        }
    }
}

$global:form.Add_Shown({
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting("Local\WinUltix_Splash_Close_$PID")
        [void]$ev.Set()
        $ev.Dispose()
    } catch { }
    $this.Activate()
})

Update-DNSLabel
try {
    [void]$global:form.ShowDialog()
} finally {
    if ($null -ne $global:UltixActiveTasks) {
        foreach ($task in @($global:UltixActiveTasks)) {
            try { if ($null -ne $task.Timer) { $task.Timer.Stop(); $task.Timer.Dispose() } } catch { }
            try { if ($null -ne $task.PS) { $task.PS.Stop(); $task.PS.Dispose() } } catch { }
            try { if ($null -ne $task.Runspace) { $task.Runspace.Close(); $task.Runspace.Dispose() } } catch { }
        }
        $global:UltixActiveTasks.Clear()
    }
    try { [WinUltix.DpcDriverProfiler]::Stop() } catch { }
    try { [WinUltix.ExpertConsole]::Shutdown() } catch { }
    if ($null -ne $logCtxMenu) { $logCtxMenu.Dispose() }
    $global:form.Dispose()
    if ($null -ne $fntDescBox) { try { $fntDescBox.Dispose() } catch { } }
    if ($null -ne $fntInfoBox) { try { $fntInfoBox.Dispose() } catch { } }
    if ($null -ne $global:UltixFontCache) {
        foreach ($fObj in $global:UltixFontCache.Values) {
            if ($null -ne $fObj) { try { $fObj.Dispose() } catch { } }
        }
        $global:UltixFontCache.Clear()
    }
    if ($null -ne $global:UltixHighResLogo) {
        $global:UltixHighResLogo.Dispose()
        $global:UltixHighResLogo = $null
    }
    if ($null -ne $global:UltixAppIcon) {
        $global:UltixAppIcon.Dispose()
        $global:UltixAppIcon = $null
    }
}