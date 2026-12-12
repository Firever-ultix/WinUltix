# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# CORE_PROFILES.PS1 - PORTABLE JSON PROFILE SNAPSHOT ENGINE
# Asynchronous system state snapshot export, 2-pane Zero-Black-Boxes category preview modal, and selective isolated profile importer.
# ==========================================

# ------------------------------------------
# 1. JSON PROFILE SNAPSHOT ENGINE (EXPORT / SELECTIVE IMPORT)
# ------------------------------------------
function Export-WinUltixProfile {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    $sfd = New-Object System.Windows.Forms.SaveFileDialog
    $sfd.Filter = "WinUltix Profile (*.json)|*.json"
    $sfd.Title = "Export WinUltix Configuration Snapshot"
    $sfd.FileName = "WinUltix_Profile_$($env:COMPUTERNAME)_$(Get-Date -Format 'yyyyMMdd').json"
    $sfd.InitialDirectory = [Environment]::GetFolderPath("Desktop")

    try {
        if ($sfd.ShowDialog($global:form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $targetFile = $sfd.FileName
    } finally {
        $sfd.Dispose()
    }

    Write-GUI " -> Auditing live system state for JSON profile export (Background Thread)..."
    Update-Progress 10

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($targetFile) -ScriptBlock {
        param([string]$OutFile)

        $UltixSync.Progress = 15
        $regCategories = @(
            "Get-RegState_Taskbar", "Get-RegState_Explorer", "Get-RegState_Annoyances",
            "Get-RegState_Privacy", "Get-RegState_SystemBoot", "Get-RegState_Mouse", "Get-RegState_Gaming"
        )

        $activeRegTweaks = [System.Collections.Generic.List[string]]::new()
        foreach ($fn in $regCategories) {
            if (Get-Command $fn -ErrorAction SilentlyContinue) {
                foreach ($item in (& $fn)) {
                    if (-not $item.IsDetected) {
                        $activeRegTweaks.Add($item.UIDisplayName)
                    }
                }
            }
        }

        # Capture exact numerical Win32PrioritySeparation value so custom Quantum Scheduler presets are preserved
        $prioPath = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
        $rawQuantum = (Get-ItemProperty -LiteralPath $prioPath -Name "Win32PrioritySeparation" -ErrorAction SilentlyContinue).Win32PrioritySeparation
        $exactQuantum = if ($null -ne $rawQuantum) { [int]$rawQuantum } else { 2 }

        $UltixSync.Progress = 40

        $customSrpMap = Get-UltixRegValueMap -Path "HKLM:\SOFTWARE\WinUltix\SRP"

        $activeSrpLocks = @()
        if (Get-Command Get-RegState_SRP -ErrorAction SilentlyContinue) {
            $activeSrpLocks = @(Get-RegState_SRP | Where-Object { -not $_.IsDetected } | Select-Object -ExpandProperty UIDisplayName)
        }

        $UltixSync.Progress = 60

        # Merge disabled services across both Office (Light) and Gaming (Heavy) profiles (skip absent services)
        $svcSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($svcFn in @("Get-ServicesState_Light", "Get-ServicesState_Heavy")) {
            if (Get-Command $svcFn -ErrorAction SilentlyContinue) {
                foreach ($s in (& $svcFn)) {
                    $svcName = if ($null -ne $s.ActionData) { [string]$s.ActionData.Name } else { "" }
                    if (-not $s.IsDetected -and -not [string]::IsNullOrWhiteSpace($svcName) -and (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName")) {
                        [void]$svcSet.Add($svcName)
                    }
                }
            }
        }
        $activeServices = @($svcSet)

        $activeTasks = @()
        if (Get-Command Get-TelemetryTasksState -ErrorAction SilentlyContinue) {
            $allScheduled = @(Get-ScheduledTask -ErrorAction SilentlyContinue)
            $activeTasks = @(Get-TelemetryTasksState | Where-Object {
                if ($_.IsDetected -or $null -eq $_.ActionData -or [string]::IsNullOrWhiteSpace($_.ActionData.TaskPath)) { return $false }
                $tp = [string]$_.ActionData.TaskPath
                @($allScheduled | Where-Object { $_.TaskPath -like $tp -and $_.State -eq 'Disabled' }).Count -gt 0
            } | Select-Object -ExpandProperty UIDisplayName)
        }

        $UltixSync.Progress = 75

        # Capture 7-Point Power & Display state (strip dynamic '(Current...: ...)' suffix for portable matching)
        $activePowerDisplay = [System.Collections.Generic.List[string]]::new()
        if (Get-Command Get-PowerDisplayState -ErrorAction SilentlyContinue) {
            foreach ($pItem in (Get-PowerDisplayState)) {
                if (-not $pItem.IsDetected) {
                    $cleanKey = ($pItem.UIDisplayName -replace '\s*\(Current[^)]*\)\s*$', '').Trim()
                    $activePowerDisplay.Add($cleanKey)
                }
            }
        }

        # Capture 4-Layer USB Security Guard state
        $activeUsbLayers = [System.Collections.Generic.List[string]]::new()
        if (Get-Command Get-UsbSecurityState -ErrorAction SilentlyContinue) {
            foreach ($uItem in (Get-UsbSecurityState)) {
                if (-not $uItem.IsDetected -and $null -ne $uItem.ActionData.Layer) {
                    $activeUsbLayers.Add([string]$uItem.ActionData.Layer)
                }
            }
        }

        $UltixSync.Progress = 90

        $hwSnapshot = if (Get-Command Export-UltixHardwareSnapshot -ErrorAction SilentlyContinue) {
            Export-UltixHardwareSnapshot
        } else {
            @{ AffinityLasso = @(); CPPCUnhidden = @(); TimerTweaks = @(); NVMeTweaks = @(); GlobalNetwork = @() }
        }

        $isStartMenuClean = $false
        if (Get-Command Get-StartMenuState -ErrorAction SilentlyContinue) {
            $smState = @(Get-StartMenuState) | Select-Object -First 1
            if ($null -ne $smState -and -not $smState.IsDetected) { $isStartMenuClean = $true }
        }

        $dnsProfile = $null
        $primaryNic = @(Get-UltixActiveNetworkAdapters) | Select-Object -First 1
        if ($null -ne $primaryNic -and $primaryNic.ProviderName -notin @("Default (DHCP)", "Custom")) {
            $dnsProfile = [ordered]@{
                Provider   = $primaryNic.ProviderName
                EnableDoH  = [bool]$primaryNic.IsDohActive
                EnableIPv6 = (-not [string]::IsNullOrWhiteSpace($primaryNic.StaticNameServerV6))
            }
        }

        $snapshot = [ordered]@{
            SchemaVersion           = "WinUltix_Snapshot_v1"
            AppVersion              = $AppVersion
            ExportTimestamp         = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            SourceMachine           = $env:COMPUTERNAME
            Win32PrioritySeparation = $exactQuantum
            StartMenuClean          = $isStartMenuClean
            DnsProfile              = $dnsProfile
            RegistryTweaks          = @($activeRegTweaks)
            PowerDisplayTweaks      = @($activePowerDisplay)
            UsbSecurityLocks        = @($activeUsbLayers)
            CustomSrpRoster         = $customSrpMap
            ActiveSrpLocks          = @($activeSrpLocks)
            DisabledServices        = @($activeServices)
            DisabledTasks           = @($activeTasks)
            AffinityLasso           = @($hwSnapshot.AffinityLasso)
            HardwareLocks           = [ordered]@{
                CPPCUnhidden  = @($hwSnapshot.CPPCUnhidden)
                TimerTweaks   = @($hwSnapshot.TimerTweaks)
                NVMeTweaks    = @($hwSnapshot.NVMeTweaks)
                GlobalNetwork = @($hwSnapshot.GlobalNetwork)
            }
        }

        [void](Invoke-UltixStep -Command "Export-WinUltixProfile -Path '$OutFile'" -Action {
            $snapshot | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $OutFile -Encoding UTF8 -Force -ErrorAction Stop
        } -SuccessOutput "Snapshot written ($($activeRegTweaks.Count) Reg, $($activePowerDisplay.Count) Pwr, $($activeUsbLayers.Count) USB, $($activeServices.Count) Svc)" -Module "PROFILE")
        $UltixSync.Progress = 100

        $hwCount = @($hwSnapshot.TimerTweaks).Count + @($hwSnapshot.NVMeTweaks).Count + @($hwSnapshot.CPPCUnhidden).Count + @($hwSnapshot.GlobalNetwork).Count
        return [PSCustomObject]@{
            UltixExportResult = $true
            FilePath          = $OutFile
            RegCount          = $activeRegTweaks.Count
            PwrCount          = $activePowerDisplay.Count
            UsbCount          = $activeUsbLayers.Count
            SvcCount          = $activeServices.Count
            AffCount          = @($hwSnapshot.AffinityLasso).Count
            HwCount           = $hwCount
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $res = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixExportResult"
        if ($null -ne $res) {
            Write-GUI " -> [OK] Profile exported ($($res.RegCount) Reg, $($res.PwrCount) Power, $($res.UsbCount) USB, $($res.SvcCount) Svc, $($res.AffCount) Affinity, $($res.HwCount) HW Locks): $($res.FilePath)`n"
        }
    }.GetNewClosure())
}

function Show-WinUltixProfileImportModal {
    param([Parameter(Mandatory=$true)]$ProfileData)

    $categories = [System.Collections.Generic.List[PSCustomObject]]::new()
    $hasProp    = { param([string]$Name) return ($null -ne $ProfileData -and $null -ne $ProfileData.PSObject.Properties[$Name]) }

    $regList = @(if (& $hasProp "RegistryTweaks") { $ProfileData.RegistryTweaks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($regList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "RegistryTweaks"
            Title   = "Registry Tweaks (Shell, Privacy, Gaming)"
            Count   = "$($regList.Count) rules"
            Details = ($regList | ForEach-Object { " - $_" }) -join "`r`n"
        })
    }

    if ((& $hasProp "Win32PrioritySeparation") -and $null -ne $ProfileData.Win32PrioritySeparation) {
        $qVal = [int]$ProfileData.Win32PrioritySeparation
        $qHex = ("0x{0:X2}" -f $qVal)
        $categories.Add([PSCustomObject]@{
            Key     = "QuantumScheduler"
            Title   = "Quantum Scheduler (Win32PrioritySeparation)"
            Count   = $qHex
            Details = "Target value: Win32PrioritySeparation = $qHex ($qVal dec)`r`nRegistry path: HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
        })
    }

    $pwrList = @(if (& $hasProp "PowerDisplayTweaks") { $ProfileData.PowerDisplayTweaks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($pwrList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "PowerDisplay"
            Title   = "Power & Display Optimizations"
            Count   = "$($pwrList.Count) rules"
            Details = ($pwrList | ForEach-Object { " - $_" }) -join "`r`n"
        })
    }

    $usbList = @(if (& $hasProp "UsbSecurityLocks") { $ProfileData.UsbSecurityLocks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($usbList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "UsbSecurity"
            Title   = "USB & BadUSB Perimeter Locks"
            Count   = "$($usbList.Count) layers"
            Details = ($usbList | ForEach-Object { " - Layer: $_" }) -join "`r`n"
        })
    }

    $srpList = @(if (& $hasProp "ActiveSrpLocks") { $ProfileData.ActiveSrpLocks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    $customSrpLines = [System.Collections.Generic.List[string]]::new()
    if ((& $hasProp "CustomSrpRoster") -and $null -ne $ProfileData.CustomSrpRoster) {
        foreach ($prop in $ProfileData.CustomSrpRoster.PSObject.Properties) {
            $customSrpLines.Add(" - [Custom] $($prop.Name) => $($prop.Value)")
        }
    }
    if ($srpList.Count -gt 0 -or $customSrpLines.Count -gt 0) {
        $srpDetail = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $srpList) { $srpDetail.Add(" - $s") }
        foreach ($c in $customSrpLines) { $srpDetail.Add($c) }
        $categories.Add([PSCustomObject]@{
            Key     = "SrpLocks"
            Title   = "SRP + IFEO Execution Locks"
            Count   = "$($srpList.Count) active"
            Details = $srpDetail -join "`r`n"
        })
    }

    $svcList = @(if (& $hasProp "DisabledServices") { $ProfileData.DisabledServices | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($svcList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "Services"
            Title   = "Disabled System Services"
            Count   = "$($svcList.Count) svcs"
            Details = ($svcList | Sort-Object | ForEach-Object { " - $_" }) -join "`r`n"
        })
    }

    $tskList = @(if (& $hasProp "DisabledTasks") { $ProfileData.DisabledTasks | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($tskList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "Tasks"
            Title   = "Disabled Telemetry Scheduled Tasks"
            Count   = "$($tskList.Count) groups"
            Details = ($tskList | ForEach-Object { " - $_" }) -join "`r`n"
        })
    }

    if ((& $hasProp "StartMenuClean") -and $ProfileData.StartMenuClean -eq $true) {
        $categories.Add([PSCustomObject]@{
            Key     = "StartMenu"
            Title   = "Start Menu 3-Icon Clean Layout"
            Count   = "Enabled"
            Details = "Compiles native 3-icon start2.bin layout (Edge, Settings, Explorer), sets AllAppsViewMode=2, and archives start2_backup.bin."
        })
    }

    if ((& $hasProp "DnsProfile") -and $null -ne $ProfileData.DnsProfile -and $null -ne $ProfileData.DnsProfile.PSObject.Properties["Provider"] -and -not [string]::IsNullOrWhiteSpace($ProfileData.DnsProfile.Provider)) {
        $dp = $ProfileData.DnsProfile
        $dnsInfo = "Provider    : $($dp.Provider)`r`nNative DoH  : $(if($dp.EnableDoH){'Enabled'}else{'Disabled'})`r`nIPv6 DNS    : $(if($dp.EnableIPv6){'Enabled'}else{'Disabled'})"
        $categories.Add([PSCustomObject]@{
            Key     = "DnsProfile"
            Title   = "DNS & Native DoH Profile"
            Count   = ($dp.Provider -replace '\s*\([^)]*\)$', '')
            Details = $dnsInfo
        })
    }

    $affList = @(if (& $hasProp "AffinityLasso") { $ProfileData.AffinityLasso | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } })
    if ($affList.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "AffinityLasso"
            Title   = "CPU Affinity Lasso Roster"
            Count   = "$($affList.Count) apps"
            Details = ($affList | Sort-Object | ForEach-Object { " - $_" }) -join "`r`n"
        })
    }

    $hwDetail = [System.Collections.Generic.List[string]]::new()
    if ((& $hasProp "HardwareLocks") -and $null -ne $ProfileData.HardwareLocks) {
        $hl = $ProfileData.HardwareLocks
        if ($null -ne $hl.PSObject.Properties["CPPCUnhidden"])  { foreach ($x in @($hl.CPPCUnhidden))  { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [CPPC] Unhide: $x") } } }
        if ($null -ne $hl.PSObject.Properties["TimerTweaks"])   { foreach ($x in @($hl.TimerTweaks))   { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [Timer] $x") } } }
        if ($null -ne $hl.PSObject.Properties["NVMeTweaks"])    { foreach ($x in @($hl.NVMeTweaks))    { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [NVMe/IO] $x") } } }
        if ($null -ne $hl.PSObject.Properties["GlobalNetwork"]) { foreach ($x in @($hl.GlobalNetwork)) { if (-not [string]::IsNullOrWhiteSpace($x)) { $hwDetail.Add(" - [TCP] $x") } } }
    }
    if ($hwDetail.Count -gt 0) {
        $categories.Add([PSCustomObject]@{
            Key     = "HardwareLocks"
            Title   = "Hardware Locks (CPPC / Timer / NVMe / TCP)"
            Count   = "$($hwDetail.Count) locks"
            Details = $hwDetail -join "`r`n"
        })
    }

    $modal = New-UltixModalDialog -Title "WinUltix - Inspect & Select Profile Categories to Import" -Width 860 -Height 620 -MinWidth 820 -MinHeight 520

    $srcMachine = if ((& $hasProp "SourceMachine") -and $ProfileData.SourceMachine) { [string]$ProfileData.SourceMachine } else { "Unknown" }
    $srcVer     = if ((& $hasProp "AppVersion") -and $ProfileData.AppVersion) { [string]$ProfileData.AppVersion } else { "Unknown" }
    $srcTs      = if ((& $hasProp "ExportTimestamp") -and $ProfileData.ExportTimestamp) { [string]$ProfileData.ExportTimestamp } else { "Unknown" }


    $lblMeta = New-Object System.Windows.Forms.Label
    $lblMeta.Text = "Snapshot: $srcMachine  |  App: $srcVer  |  Exported: $srcTs`r`nZero Black Boxes: Click any category on the left to inspect its exact items, and uncheck anything you want to skip."
    $lblMeta.UseMnemonic = $false
    $lblMeta.Location = New-Object System.Drawing.Point(15, 10)
    $lblMeta.Size = New-Object System.Drawing.Size(815, 38)
    $lblMeta.Font = Get-UltixFont -Role "ModalDesc"
    $lblMeta.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblMeta.Anchor = 'Top, Left, Right'

    $btnSelAll = New-Object System.Windows.Forms.Button
    $btnSelAll.Text = "Select All"
    $btnSelAll.UseMnemonic = $false
    $btnSelAll.Location = New-Object System.Drawing.Point(15, 54)
    $btnSelAll.Size = New-Object System.Drawing.Size(110, 28)
    $btnSelAll.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelAll.ForeColor = [System.Drawing.Color]::White
    $btnSelAll.FlatStyle = "Flat"
    $btnSelAll.Font = Get-UltixFittedFont -Control $btnSelAll -Role "ToolbarButton"
    $btnSelAll.Enabled = ($categories.Count -gt 0)

    $btnSelNone = New-Object System.Windows.Forms.Button
    $btnSelNone.Text = "Deselect All"
    $btnSelNone.UseMnemonic = $false
    $btnSelNone.Location = New-Object System.Drawing.Point(132, 54)
    $btnSelNone.Size = New-Object System.Drawing.Size(115, 28)
    $btnSelNone.BackColor = [System.Drawing.Color]::FromArgb(255, 50, 53, 58)
    $btnSelNone.ForeColor = [System.Drawing.Color]::White
    $btnSelNone.FlatStyle = "Flat"
    $btnSelNone.Font = Get-UltixFittedFont -Control $btnSelNone -Role "ToolbarButton"
    $btnSelNone.Enabled = ($categories.Count -gt 0)

    $lblPreviewHdr = New-Object System.Windows.Forms.Label
    $lblPreviewHdr.Text = "Category Contents Preview:"
    $lblPreviewHdr.UseMnemonic = $false
    $lblPreviewHdr.Location = New-Object System.Drawing.Point(415, 59)
    $lblPreviewHdr.Size = New-Object System.Drawing.Size(415, 20)
    $lblPreviewHdr.Font = Get-UltixFont -Role "ModalLabel"
    $lblPreviewHdr.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblPreviewHdr.Anchor = 'Top, Left, Right'

    $lvCats = New-Object System.Windows.Forms.ListView
    $lvCats.Location = New-Object System.Drawing.Point(15, 88)
    $lvCats.Size = New-Object System.Drawing.Size(390, 428)
    $lvCats.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $lvCats.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $lvCats.BorderStyle = "FixedSingle"
    $lvCats.Font = Get-UltixFont -Role "GridText"
    $lvCats.View = [System.Windows.Forms.View]::Details
    $lvCats.CheckBoxes = $true
    $lvCats.FullRowSelect = $true
    $lvCats.GridLines = $false
    $lvCats.Anchor = 'Top, Bottom, Left'
    Enable-UltixDoubleBuffer -Control $lvCats

    [void]$lvCats.Columns.Add("Category", 275)
    [void]$lvCats.Columns.Add("Scope", 92)

    $txtPreview = New-Object System.Windows.Forms.TextBox
    $txtPreview.Location = New-Object System.Drawing.Point(415, 88)
    $txtPreview.Size = New-Object System.Drawing.Size(415, 428)
    $txtPreview.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
    $txtPreview.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 222, 235)
    $txtPreview.BorderStyle = "FixedSingle"
    $txtPreview.Multiline = $true
    $txtPreview.ReadOnly = $true
    $txtPreview.WordWrap = $false
    $txtPreview.ScrollBars = "Both"
    $txtPreview.Font = Get-UltixFont -Role "ModalMono"
    $txtPreview.Anchor = 'Top, Bottom, Left, Right'

    $bgEven = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $bgOdd  = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)

    for ($i = 0; $i -lt $categories.Count; $i++) {
        $cat = $categories[$i]
        $it = New-Object System.Windows.Forms.ListViewItem($cat.Title)
        [void]$it.SubItems.Add($cat.Count)
        $it.Tag = $cat
        $it.Checked = $true
        $it.BackColor = if (($i % 2) -eq 0) { $bgEven } else { $bgOdd }
        [void]$lvCats.Items.Add($it)
    }

    if ($lvCats.Items.Count -gt 0) {
        $lvCats.Items[0].Selected = $true
        $lblPreviewHdr.Text = "Contents: $($categories[0].Title) ($($categories[0].Count))"
        $txtPreview.Text = $categories[0].Details
    } else {
        $txtPreview.Text = "This JSON snapshot contains zero active settings to import."
    }

    $lvCats.Add_SelectedIndexChanged({
        if ($lvCats.SelectedItems.Count -gt 0 -and $null -ne $lvCats.SelectedItems[0].Tag) {
            $cObj = $lvCats.SelectedItems[0].Tag
            $lblPreviewHdr.Text = "Contents: $($cObj.Title) ($($cObj.Count))"
            $txtPreview.Text = $cObj.Details
        }
    }.GetNewClosure())

    $btnSelAll.Add_Click({
        $lvCats.BeginUpdate()
        foreach ($it in $lvCats.Items) { $it.Checked = $true }
        $lvCats.EndUpdate()
    }.GetNewClosure())

    $btnSelNone.Add_Click({
        $lvCats.BeginUpdate()
        foreach ($it in $lvCats.Items) { $it.Checked = $false }
        $lvCats.EndUpdate()
    }.GetNewClosure())

    $btnImport = New-Object System.Windows.Forms.Button
    $btnImport.Text = "Import Selected Categories"
    $btnImport.UseMnemonic = $false
    $btnImport.Location = New-Object System.Drawing.Point(15, 530)
    $btnImport.Size = New-Object System.Drawing.Size(390, 38)
    $btnImport.BackColor = [System.Drawing.Color]::FromArgb(255, 150, 60, 60)
    $btnImport.ForeColor = [System.Drawing.Color]::White
    $btnImport.FlatStyle = "Flat"
    $btnImport.Font = Get-UltixFittedFont -Control $btnImport -Role "ModalAction"
    $btnImport.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnImport.Enabled = ($categories.Count -gt 0)
    $btnImport.Anchor = 'Bottom, Left'

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "Cancel"
    $btnCancel.UseMnemonic = $false
    $btnCancel.Location = New-Object System.Drawing.Point(415, 530)
    $btnCancel.Size = New-Object System.Drawing.Size(415, 38)
    $btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 60, 60, 60)
    $btnCancel.ForeColor = [System.Drawing.Color]::White
    $btnCancel.FlatStyle = "Flat"
    $btnCancel.Font = Get-UltixFittedFont -Control $btnCancel -Role "ModalAction"
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnCancel.Anchor = 'Bottom, Left, Right'

    $modal.Controls.AddRange(@($lblMeta, $btnSelAll, $btnSelNone, $lblPreviewHdr, $lvCats, $txtPreview, $btnImport, $btnCancel))
    $modal.CancelButton = $btnCancel

    try {
        $dlgRes = Show-UltixModalDialog -Form $modal
        if ($dlgRes -eq [System.Windows.Forms.DialogResult]::OK) {
            $chosen = [System.Collections.Generic.List[string]]::new()
            foreach ($it in $lvCats.Items) {
                if ($it.Checked -and $null -ne $it.Tag) {
                    $chosen.Add([string]$it.Tag.Key)
                }
            }
            return @($chosen)
        }
        return $null
    } finally {
        $modal.Dispose()
    }
}

function Import-WinUltixProfile {
    param([System.Windows.Forms.Control[]]$ControlsToDisable = @())

    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Filter = "WinUltix Profile (*.json)|*.json"
    $ofd.Title = "Import WinUltix Configuration Snapshot"
    $ofd.InitialDirectory = [Environment]::GetFolderPath("Desktop")

    try {
        if ($ofd.ShowDialog($global:form) -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $sourceFile = $ofd.FileName
    } finally {
        $ofd.Dispose()
    }

    try {
        $rawJson = Get-Content -LiteralPath $sourceFile -Raw -Encoding UTF8 -ErrorAction Stop
        $profileData = $rawJson | ConvertFrom-Json -ErrorAction Stop
        if ($profileData.SchemaVersion -ne "WinUltix_Snapshot_v1") {
            throw "Unsupported or corrupted WinUltix profile schema."
        }
    } catch {
        Write-GUI " -> [!] Profile import failed: $($_.Exception.Message)`n"
        return
    }

    $selectedCats = Show-WinUltixProfileImportModal -ProfileData $profileData
    if ($null -eq $selectedCats -or $selectedCats.Count -eq 0) {
        Write-GUI " -> Profile import cancelled.`n"
        return
    }

    Write-GUI "=== IMPORTING $($selectedCats.Count) CATEGORY(IES) FROM $($profileData.SourceMachine) (Background Thread) ==="
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($profileData, @($selectedCats)) -ScriptBlock {
        param($Snapshot, [string[]]$SelectedCategories)

        $UltixSync.TrackFailureLogs  = $true
        $UltixSync.ExplorerRestarted = $false
        $catSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ck in $SelectedCategories) { [void]$catSet.Add($ck) }

        # Shared mutable context avoids PowerShell child-scope variable shadowing inside $invokeCategory
        $importCtx = @{
            ModifiedRegItems  = @()
            DidClearStartMenu = $false
            CategoryErrors    = 0
            FailedCategories  = [System.Collections.Generic.List[string]]::new()
        }
        $UltixSync.Progress = 10

        $invokeCategory = {
            param([string]$CategoryLabel, [scriptblock]$Action)
            $savedProg = $UltixSync.Progress
            $UltixSync.LockProgress = $true
            $hadCatErr = $false
            try {
                [void](& $Action)
            } catch {
                $hadCatErr = $true
                $importCtx.CategoryErrors++
                $errDetail = $_.Exception.Message
                if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
                    $errDetail = $_.Exception.InnerException.Message
                }
                $UltixSync.Logs.Enqueue("  [ERROR] Category '$CategoryLabel' failed: $errDetail")
                Write-UltixExpertResult -OutputText "Category '$CategoryLabel' failed: $errDetail" -ExitCode 1 -Module "PROFILE"
            } finally {
                $UltixSync.Progress     = $savedProg
                $UltixSync.LockProgress = $false
            }

            if ($null -ne $UltixSync.NestedErrors) {
                $nestedErr = $null
                while ($UltixSync.NestedErrors.TryDequeue([ref]$nestedErr)) {
                    $hadCatErr = $true
                    $importCtx.CategoryErrors++
                }
            }

            if ($hadCatErr -and -not $importCtx.FailedCategories.Contains($CategoryLabel)) {
                $importCtx.FailedCategories.Add($CategoryLabel)
            }
        }

        # 1. Custom SRP Roster (only when SRP Locks category is selected)
        if ($catSet.Contains("SrpLocks") -and $null -ne $Snapshot.CustomSrpRoster) {
            & $invokeCategory "SrpLocks (Custom Roster)" {
                $customSrpKey = "HKLM:\SOFTWARE\WinUltix\SRP"
                foreach ($prop in $Snapshot.CustomSrpRoster.PSObject.Properties) {
                    Set-UltixRegValue -Path $customSrpKey -Name $prop.Name -Value $prop.Value -Type String -Module "PROFILE"
                }
            }
        }

        # 2. Registry Tweaks + Exact Win32PrioritySeparation Preservation
        if ($catSet.Contains("RegistryTweaks") -and @($Snapshot.RegistryTweaks).Count -gt 0) {
            & $invokeCategory "RegistryTweaks" {
                $targetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($t in $Snapshot.RegistryTweaks) { [void]$targetSet.Add([string]$t) }

                $allRegStates = [System.Collections.Generic.List[object]]::new()
                foreach ($fn in @("Get-RegState_Taskbar", "Get-RegState_Explorer", "Get-RegState_Annoyances", "Get-RegState_Privacy", "Get-RegState_SystemBoot", "Get-RegState_Mouse", "Get-RegState_Gaming")) {
                    if (Get-Command $fn -ErrorAction SilentlyContinue) {
                        foreach ($st in (& $fn)) { $allRegStates.Add($st) }
                    }
                }

                $toApplyReg = @($allRegStates | Where-Object {
                    $targetSet.Contains($_.UIDisplayName) -and $_.IsDetected -and $_.ActionData.Name -ne "Win32PrioritySeparation"
                })

                if ($toApplyReg.Count -gt 0) {
                    if (Get-Command Invoke-ApplyRegistry -ErrorAction SilentlyContinue) {
                        Invoke-ApplyRegistry -SelectedItems $toApplyReg -CategoryName "Imported Profile" -Operation "Apply"
                        $importCtx.ModifiedRegItems = $toApplyReg
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplyRegistry' - RegistryTweaks skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplyRegistry'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        if ($catSet.Contains("QuantumScheduler") -and $null -ne $Snapshot.PSObject.Properties["Win32PrioritySeparation"] -and $null -ne $Snapshot.Win32PrioritySeparation) {
            & $invokeCategory "QuantumScheduler" {
                $savedQuantum = [int]$Snapshot.Win32PrioritySeparation
                $prioKey = "HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl"
                Set-UltixRegValue -Path $prioKey -Name "Win32PrioritySeparation" -Value $savedQuantum -Type DWord -Module "PROFILE"
                $UltixSync.Logs.Enqueue((" -> Restored Quantum Scheduler (Win32PrioritySeparation = 0x{0:X2} / {0} dec)." -f $savedQuantum))
            }
        }

        $UltixSync.Progress = 35

        # 3. 7-Point Power & Display Tweaks
        if ($catSet.Contains("PowerDisplay") -and $null -ne $Snapshot.PSObject.Properties["PowerDisplayTweaks"] -and @($Snapshot.PowerDisplayTweaks).Count -gt 0 -and (Get-Command Get-PowerDisplayState -ErrorAction SilentlyContinue)) {
            & $invokeCategory "PowerDisplay" {
                $pwrSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($p in $Snapshot.PowerDisplayTweaks) {
                    [void]$pwrSet.Add((([string]$p) -replace '\s*\(Current[^)]*\)\s*$', '').Trim())
                }
                $toApplyPwr = @(Get-PowerDisplayState | Where-Object {
                    $cleanName = ($_.UIDisplayName -replace '\s*\(Current[^)]*\)\s*$', '').Trim()
                    $pwrSet.Contains($cleanName) -and $_.IsDetected
                })
                if ($toApplyPwr.Count -gt 0) {
                    if (Get-Command Invoke-ApplyPowerDisplay -ErrorAction SilentlyContinue) {
                        Invoke-ApplyPowerDisplay -SelectedItems $toApplyPwr -Operation "Apply"
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplyPowerDisplay' - PowerDisplay skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplyPowerDisplay'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        $UltixSync.Progress = 50

        # 4. 4-Layer USB Security Guard
        if ($catSet.Contains("UsbSecurity") -and $null -ne $Snapshot.PSObject.Properties["UsbSecurityLocks"] -and @($Snapshot.UsbSecurityLocks).Count -gt 0 -and (Get-Command Get-UsbSecurityState -ErrorAction SilentlyContinue)) {
            & $invokeCategory "UsbSecurity" {
                $usbSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($u in $Snapshot.UsbSecurityLocks) { [void]$usbSet.Add([string]$u) }
                $toApplyUsb = @(Get-UsbSecurityState | Where-Object {
                    ($usbSet.Contains($_.ActionData.Layer) -or $usbSet.Contains($_.UIDisplayName)) -and $_.IsDetected
                })
                if ($toApplyUsb.Count -gt 0) {
                    if (Get-Command Invoke-ApplyUsbSecurity -ErrorAction SilentlyContinue) {
                        Invoke-ApplyUsbSecurity -SelectedItems $toApplyUsb -Operation "Apply"
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplyUsbSecurity' - UsbSecurity skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplyUsbSecurity'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        $UltixSync.Progress = 65

        # 5. SRP + IFEO Locks
        if ($catSet.Contains("SrpLocks") -and @($Snapshot.ActiveSrpLocks).Count -gt 0 -and (Get-Command Get-RegState_SRP -ErrorAction SilentlyContinue)) {
            & $invokeCategory "SrpLocks" {
                $srpSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($s in $Snapshot.ActiveSrpLocks) { [void]$srpSet.Add([string]$s) }
                $toApplySrp = @(Get-RegState_SRP | Where-Object { $srpSet.Contains($_.UIDisplayName) -and $_.IsDetected })
                if ($toApplySrp.Count -gt 0) {
                    if (Get-Command Invoke-ApplySRP -ErrorAction SilentlyContinue) {
                        Invoke-ApplySRP -SelectedItems $toApplySrp -Operation "Apply"
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplySRP' - SrpLocks skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplySRP'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        $UltixSync.Progress = 80

        # 6. Services (Merged Light + Heavy catalog)
        if ($catSet.Contains("Services") -and @($Snapshot.DisabledServices).Count -gt 0) {
            & $invokeCategory "Services" {
                $svcTargetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($sv in $Snapshot.DisabledServices) { [void]$svcTargetSet.Add([string]$sv) }

                $mergedSvcCatalog = [System.Collections.Generic.List[object]]::new()
                $seenSvcNames     = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($svcFn in @("Get-ServicesState_Light", "Get-ServicesState_Heavy")) {
                    if (Get-Command $svcFn -ErrorAction SilentlyContinue) {
                        foreach ($sObj in (& $svcFn)) {
                            if ($seenSvcNames.Add([string]$sObj.ActionData.Name)) {
                                $mergedSvcCatalog.Add($sObj)
                            }
                        }
                    }
                }

                $toApplySvc = @($mergedSvcCatalog | Where-Object { $svcTargetSet.Contains($_.ActionData.Name) -and $_.IsDetected })
                if ($toApplySvc.Count -gt 0) {
                    if (Get-Command Invoke-ApplyServices -ErrorAction SilentlyContinue) {
                        Invoke-ApplyServices -SelectedItems $toApplySvc -ProfileName "Imported Profile" -Operation "Apply"
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplyServices' - Services skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplyServices'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        # 7. Telemetry Scheduled Tasks
        if ($catSet.Contains("Tasks") -and @($Snapshot.DisabledTasks).Count -gt 0 -and (Get-Command Get-TelemetryTasksState -ErrorAction SilentlyContinue)) {
            & $invokeCategory "Tasks" {
                $taskSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($tk in $Snapshot.DisabledTasks) { [void]$taskSet.Add([string]$tk) }
                $toApplyTasks = @(Get-TelemetryTasksState | Where-Object { $taskSet.Contains($_.UIDisplayName) -and $_.IsDetected })
                if ($toApplyTasks.Count -gt 0) {
                    if (Get-Command Invoke-ApplyTasks -ErrorAction SilentlyContinue) {
                        Invoke-ApplyTasks -SelectedItems $toApplyTasks -Operation "Apply"
                    } else {
                        $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Invoke-ApplyTasks' - Tasks skipped.")
                        Write-UltixExpertResult -OutputText "Missing function 'Invoke-ApplyTasks'" -ExitCode 1 -Module "PROFILE"
                    }
                }
            }
        }

        $UltixSync.Progress = 90

        # 8. Start Menu 3-Icon Layout & Active DNS/DoH Profile
        if ($catSet.Contains("StartMenu") -and $null -ne $Snapshot.PSObject.Properties["StartMenuClean"] -and $Snapshot.StartMenuClean -eq $true -and (Get-Command Clear-StartMenu -ErrorAction SilentlyContinue)) {
            & $invokeCategory "StartMenu" {
                if (Get-Command Get-StartMenuState -ErrorAction SilentlyContinue) {
                    $smCur = @(Get-StartMenuState) | Select-Object -First 1
                    if ($null -ne $smCur -and $smCur.IsDetected) {
                        $UltixSync.ExplorerRestarted = $false
                        [void](Clear-StartMenu -Operation "Apply")
                        if ($UltixSync.ExplorerRestarted -eq $true) {
                            $importCtx.DidClearStartMenu = $true
                        }
                    }
                } else {
                    $UltixSync.Logs.Enqueue("  [ERROR] Missing function 'Get-StartMenuState' - StartMenu skipped.")
                    Write-UltixExpertResult -OutputText "Missing function 'Get-StartMenuState'" -ExitCode 1 -Module "PROFILE"
                }
            }
        }

        if ($catSet.Contains("DnsProfile") -and $null -ne $Snapshot.PSObject.Properties["DnsProfile"] -and $null -ne $Snapshot.DnsProfile -and -not [string]::IsNullOrWhiteSpace($Snapshot.DnsProfile.Provider) -and (Get-Command Set-CustomDNS -ErrorAction SilentlyContinue)) {
            & $invokeCategory "DnsProfile" {
                Set-CustomDNS -Provider ([string]$Snapshot.DnsProfile.Provider) -EnableDoH ([bool]$Snapshot.DnsProfile.EnableDoH) -EnableIPv6 ([bool]$Snapshot.DnsProfile.EnableIPv6)
            }
        }

        # 9. Hardware & Affinity Snapshot (filtered per selected categories)
        $wantAff = $catSet.Contains("AffinityLasso")
        $wantHw  = $catSet.Contains("HardwareLocks")
        if ($wantAff -or $wantHw) {
            & $invokeCategory "Hardware & Affinity" {
                $filteredHwSnapshot = [PSCustomObject]@{
                    AffinityLasso = if ($wantAff) { @($Snapshot.AffinityLasso) } else { @() }
                    HardwareLocks = if ($wantHw)  { $Snapshot.HardwareLocks }      else { $null }
                }
                if (Get-Command Import-UltixHardwareSnapshot -ErrorAction SilentlyContinue) {
                    Import-UltixHardwareSnapshot -ProfileData $filteredHwSnapshot
                } elseif ($wantAff -and @($Snapshot.AffinityLasso).Count -gt 0) {
                    $affPath = "HKCU:\Software\WinUltix\AffinityLasso"
                    foreach ($exe in $Snapshot.AffinityLasso) {
                        Set-UltixRegValue -Path $affPath -Name $exe -Value 1 -Type DWord -Module "PROFILE"
                    }
                    $UltixSync.Logs.Enqueue(" -> Restored $(@($Snapshot.AffinityLasso).Count) process(es) to Affinity Lasso roster.")
                }
            }
        }

        $UltixSync.Progress = 100
        return [PSCustomObject]@{
            UltixImportResult  = $true
            ModifiedRegItems   = @($importCtx.ModifiedRegItems)
            DidClearStartMenu  = [bool]$importCtx.DidClearStartMenu
            CategoryErrors     = [int]$importCtx.CategoryErrors
            FailedCategories   = @($importCtx.FailedCategories)
            SyncRef            = $UltixSync
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $resObj = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixImportResult"
        if ($null -ne $resObj -and @($resObj.ModifiedRegItems).Count -gt 0) {
            if ($resObj.DidClearStartMenu) {
                # Explorer was already restarted by Clear-StartMenu; avoid a duplicate restart
                try {
                    [void](Invoke-UltixStep -Command "[WinUltix.ShellInterop]::BroadcastShellRefresh()" -Action {
                        [WinUltix.ShellInterop]::BroadcastShellRefresh()
                    } -SuccessOutput "Broadcasted WM_SETTINGCHANGE & SHChangeNotify" -Module "PROFILE")
                } catch {
                    Write-GUI "    [!] Shell broadcast refresh failed: $($_.Exception.Message)"
                }
                $needsSearch = @($resObj.ModifiedRegItems | Where-Object { $null -ne $_.ActionData -and $_.ActionData.RestartSearch -eq $true }).Count -gt 0
                if ($needsSearch) { [void](Stop-UltixProcess -Name "SearchHost" -Module "PROFILE") }
            } else {
                Update-ShellEnvironment -ModifiedItems $resObj.ModifiedRegItems -Module "PROFILE"
            }
        }
        Update-DNSLabel

        $catErrs  = if ($null -ne $resObj) { [int]$resObj.CategoryErrors } else { 0 }
        $itemErrs = if ($null -ne $resObj -and $null -ne $resObj.SyncRef) { [int]$resObj.SyncRef.TrackedFailures } else { 0 }
        if (($catErrs + $itemErrs) -gt 0) {
            if ($null -ne $resObj -and @($resObj.FailedCategories).Count -gt 0) {
                Write-GUI "  [!] Categories with fatal errors: $(@($resObj.FailedCategories) -join ', ')"
            }
            Write-GUI "=== PROFILE IMPORT COMPLETED WITH WARNINGS/ERRORS (Category errors: $catErrs | Item/Stream errors: $itemErrs) ===`n"
        } else {
            Write-GUI "=== PROFILE IMPORT COMPLETED (ALL CATEGORIES SUCCEEDED) ===`n"
        }
    }.GetNewClosure())
}
