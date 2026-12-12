# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z7B_DIAGNOSTICS.PS1 - READ-ONLY HARDWARE DIAGNOSTICS MODULE
# Z7B_Diagnostics: Read-Only hardware diagnostics (USB XHCI Root-Hub Topology & Contention Mapper, WHEA OC Error Decoder, and 1Hz Live Kernel Interrupt/DPC Monitor).
# ==========================================

# ------------------------------------------
# Z7B: 1HZ LIVE KERNEL INTERRUPT & DPC MONITOR
# ------------------------------------------
function Get-KernelInterruptSnapshot {
    param([uint32[]]$PreviousCounts = $null)

    [uint32[]]$currentCounts = [WinUltix.NtDll]::GetProcessorDpcCounts()
    if ($null -eq $currentCounts -or $currentCounts.Count -eq 0) {
        return $null
    }

    [int64[]]$coreMasks = Get-UltixPhysicalCoreMasks
    $coreCount = $coreMasks.Count
    [int64]$core0Mask = if ($coreCount -ge 1) { $coreMasks[0] } else { [int64]3 }

    [uint64[]]$bootByCore  = New-Object uint64[] $coreCount
    [uint64[]]$deltaByCore = New-Object uint64[] $coreCount

    [uint64]$bootTotal    = 0
    [uint64]$bootCore0    = 0
    [uint64]$bootPeakVal  = 0
    $bootPeakThread       = 0

    [uint64]$deltaTotal   = 0
    [uint64]$deltaCore0   = 0
    [uint64]$deltaPeakVal = 0
    $deltaPeakThread      = 0

    $hasValidDelta = ($null -ne $PreviousCounts -and $PreviousCounts.Count -eq $currentCounts.Count)

    for ($i = 0; $i -lt $currentCounts.Count; $i++) {
        $inGroup0      = ($i -lt 64)
        $threadBit     = if ($inGroup0) { ([int64]1 -shl $i) } else { [int64]0 }
        $isCore0Thread = ($inGroup0 -and (($core0Mask -band $threadBit) -ne 0))
        $curVal        = [uint64]$currentCounts[$i]

        $bootTotal += $curVal
        if ($isCore0Thread) { $bootCore0 += $curVal }
        if ($curVal -gt $bootPeakVal) {
            $bootPeakVal    = $curVal
            $bootPeakThread = $i
        }

        [uint64]$diff = 0
        if ($hasValidDelta) {
            $prevVal = [uint64]$PreviousCounts[$i]
            $diff = if ($curVal -ge $prevVal) {
                $curVal - $prevVal
            } else {
                ([uint64]0x100000000 - $prevVal) + $curVal
            }
            $deltaTotal += $diff
            if ($isCore0Thread) { $deltaCore0 += $diff }
            if ($diff -gt $deltaPeakVal) {
                $deltaPeakVal    = $diff
                $deltaPeakThread = $i
            }
        }

        if ($inGroup0) {
            for ($c = 0; $c -lt $coreCount; $c++) {
                if (($coreMasks[$c] -band $threadBit) -ne 0) {
                    $bootByCore[$c] += $curVal
                    if ($hasValidDelta) { $deltaByCore[$c] += $diff }
                    break
                }
            }
        }
    }

    $bootCore0Pct = if ($bootTotal -gt 0) { [math]::Round(($bootCore0 / $bootTotal) * 100.0, 1) } else { 0.0 }
    $bootPeakPct  = if ($bootTotal -gt 0) { [math]::Round(($bootPeakVal / $bootTotal) * 100.0, 1) } else { 0.0 }

    if ($hasValidDelta -and $deltaTotal -gt 0) {
        $liveCore0Pct = [math]::Round(($deltaCore0 / $deltaTotal) * 100.0, 1)
        $hotPct       = [math]::Round(($deltaPeakVal / $deltaTotal) * 100.0, 1)
        $hotThreadIdx = $deltaPeakThread
        $hasLiveDelta = $true
    } else {
        $liveCore0Pct = $bootCore0Pct
        $hotPct       = $bootPeakPct
        $hotThreadIdx = $bootPeakThread
        $hasLiveDelta = $false
    }

    $bootCorePcts = New-Object double[] $coreCount
    $liveCorePcts = New-Object double[] $coreCount
    $bootParts    = [System.Collections.Generic.List[string]]::new()
    $liveParts    = [System.Collections.Generic.List[string]]::new()

    for ($c = 0; $c -lt $coreCount; $c++) {
        $bPct = if ($bootTotal -gt 0) { [math]::Round(($bootByCore[$c] / $bootTotal) * 100.0, 1) } else { 0.0 }
        $lPct = if ($hasLiveDelta -and $deltaTotal -gt 0) { [math]::Round(($deltaByCore[$c] / $deltaTotal) * 100.0, 1) } else { $bPct }
        $bootCorePcts[$c] = $bPct
        $liveCorePcts[$c] = $lPct

        $bootParts.Add(("C{0}:{1,2:0}%" -f $c, [math]::Round($bPct, 0)))
        $liveParts.Add(("C{0}:{1,2:0}%" -f $c, [math]::Round($lPct, 0)))
    }

    return [PSCustomObject]@{
        RawCounts      = $currentCounts
        HasLiveDelta   = $hasLiveDelta
        CoreCount      = $coreCount
        Core0SharePct  = $liveCore0Pct
        HotThread      = $hotThreadIdx
        HotThreadPct   = $hotPct
        DpcRatePerSec  = $deltaTotal
        BootCore0Pct   = $bootCore0Pct
        BootPeakThread = $bootPeakThread
        BootPeakPct    = $bootPeakPct
        BootTotalDpc   = $bootTotal
        BootCorePcts   = $bootCorePcts
        LiveCorePcts   = $liveCorePcts
        BootCoreLine   = ($bootParts -join " ")
        LiveCoreLine   = ($liveParts -join " ")
    }
}

function Update-UltixDpcMonitorUI {
    param(
        [Parameter(Mandatory=$true)][System.Windows.Forms.Label]$TargetLabel,
        [Parameter(Mandatory=$true)][hashtable]$State,
        [switch]$CompactMode
    )

    if ($TargetLabel.IsDisposed) { return }

    $snap = Get-KernelInterruptSnapshot -PreviousCounts $State.PrevCounts
    if ($null -eq $snap) {
        $TargetLabel.Text = "BOOT BASELINE | Kernel interrupt telemetry unavailable.`r`nLIVE 1s DELTA | N/A`r`nPER-CORE MAP  | N/A"
        return
    }

    $State.PrevCounts = $snap.RawCounts
    $State.LastSnap   = $snap

    if ($CompactMode) {
        $line1 = "BOOT AVG | C0: $($snap.BootCore0Pct)% | Peak: LP#$($snap.BootPeakThread) ($($snap.BootPeakPct)%)"
        if (-not $State.IsRunning) {
            $line2 = "LIVE 1s  | [Paused - Click Start below for 1Hz stream]"
            $line3 = "CORES AVG| $($snap.BootCoreLine)"
        } elseif ($snap.HasLiveDelta) {
            $line2 = "LIVE 1s  | C0: $($snap.Core0SharePct)% | Hot : LP#$($snap.HotThread) ($($snap.HotThreadPct)%) | $($snap.DpcRatePerSec)/s"
            $line3 = "CORES 1s | $($snap.LiveCoreLine)"
        } else {
            $line2 = "LIVE 1s  | Sampling 1000ms kernel interrupt delta..."
            $line3 = "CORES AVG| $($snap.BootCoreLine)"
        }
    } else {
        $line1 = "BOOT BASELINE | Core 0 Share: $($snap.BootCore0Pct)% | Peak: LP#$($snap.BootPeakThread) ($($snap.BootPeakPct)%) | Total: $($snap.BootTotalDpc.ToString('N0')) DPCs"
        if ($snap.HasLiveDelta) {
            $line2 = "LIVE 1s DELTA | Core 0 Share: $($snap.Core0SharePct)% | Hot : LP#$($snap.HotThread) ($($snap.HotThreadPct)%) | Rate : $($snap.DpcRatePerSec) DPC/s"
            $line3 = "PER-CORE (1s) | $($snap.LiveCoreLine)"
        } else {
            $line2 = "LIVE 1s DELTA | Sampling kernel interrupt counters (1s window)..."
            $line3 = "PER-CORE (AVG)| $($snap.BootCoreLine)"
        }
    }

    $TargetLabel.Text = "$line1`r`n$line2`r`n$line3"

    $activeC0 = if (($State.IsRunning -or -not $CompactMode) -and $snap.HasLiveDelta) { $snap.Core0SharePct } else { $snap.BootCore0Pct }
    if ($activeC0 -ge 55.0) {
        $TargetLabel.ForeColor = [System.Drawing.Color]::OrangeRed
    } elseif ($activeC0 -ge 30.0) {
        $TargetLabel.ForeColor = [System.Drawing.Color]::Yellow
    } else {
        $TargetLabel.ForeColor = [System.Drawing.Color]::LightGreen
    }
}

function Write-UltixDpcReport {
    param([PSCustomObject]$Snapshot = $null)

    $emitReport = {
        param([PSCustomObject]$Snap)
        if ($null -eq $Snap) { return }

        [int64[]]$masks = Get-UltixPhysicalCoreMasks
        Write-GUI "=== KERNEL DPC & INTERRUPT DISTRIBUTION REPORT ==="
        Write-GUI " -> Global DPC Rate (1s) : $($Snap.DpcRatePerSec) DPC/s (Boot: $($Snap.BootTotalDpc.ToString('N0')))"
        Write-GUI " -> Physical Core 0 Load : $($Snap.Core0SharePct)% Live | $($Snap.BootCore0Pct)% Boot Avg"
        Write-GUI " -> Hottest Thread       : LP#$($Snap.HotThread) ($($Snap.HotThreadPct)% Live | Boot Peak: LP#$($Snap.BootPeakThread))"
        Write-GUI " -> Per-Core Map (C# = Physical Core | LP# = Logical Threads):"

        for ($c = 0; $c -lt $Snap.CoreCount; $c++) {
            $m = if ($c -lt $masks.Count) { $masks[$c] } else { [int64]0 }
            $lpNums = [System.Collections.Generic.List[string]]::new()
            for ($b = 0; $b -lt 64; $b++) {
                if (($m -band ([int64]1 -shl $b)) -ne 0) { $lpNums.Add(("{0:D2}" -f $b)) }
            }
            $lpStr = "LP#" + ($lpNums -join ",")
            $roleTag = if ($c -eq 0) { "[OS Timer / Default IRQ]" } elseif ($c -eq 1) { "[Core 0 Offload Target]" } else { "[Prime Gaming Core]" }
            Write-GUI ("  * C{0} ({1,-8}) | 1s:{2,5:0.0}% | Boot:{3,5:0.0}% {4}" -f $c, $lpStr, $Snap.LiveCorePcts[$c], $Snap.BootCorePcts[$c], $roleTag)
        }

        Write-GUI " -> [LEGEND]: Green (<30% C0) = Optimal | Yellow (30-54%) = Moderate"
        Write-GUI "    Red (>=55% C0) = Bottleneck (Offload $([char]0x2605) GPU/NIC to C1 in MSI Modal)`n"
    }

    if ($null -eq $Snapshot -or -not $Snapshot.HasLiveDelta) {
        Write-GUI " -> Sampling kernel interrupt counters over a 1000ms window..."
        $sampleTask = {
            $s1 = Get-KernelInterruptSnapshot
            if ($null -eq $s1 -or $null -eq $s1.RawCounts) {
                return $null
            }
            Start-Sleep -Milliseconds 1000
            return (Get-KernelInterruptSnapshot -PreviousCounts $s1.RawCounts)
        }
        $onSampleComplete = ({
            param($output)
            Update-Progress 0
            $liveSnap = @($output | Where-Object { $null -ne $_ }) | Select-Object -First 1
            if ($null -eq $liveSnap) {
                Write-GUI "    [!] Kernel interrupt telemetry unavailable (GetProcessorDpcCounts returned no data).`n"
                return
            }
            & $emitReport $liveSnap
        }.GetNewClosure())
        $onSampleError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            Write-GUI "    [!] Failed to sample kernel interrupt counters: $ErrMsg`n"
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $sampleTask -OnComplete $onSampleComplete -OnError $onSampleError
        return
    }

    & $emitReport $Snapshot
}

# ------------------------------------------
# Z7B: WHEA OC ERROR DECODER
# ------------------------------------------
function Get-HardwareState_WHEA {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 10 }
    $results = [System.Collections.Generic.List[PSCustomObject]]::new()

    [int64[]]$coreMasks = @(Get-UltixPhysicalCoreMasks)
    $coreCount = $coreMasks.Count

    # Build exact hardware APIC ID -> Windows Logical Processor index map from kernel HAL registry
    $apicToLp = @{}
    $cpuRegRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("HARDWARE\DESCRIPTION\System\CentralProcessor", $false)
    if ($null -ne $cpuRegRoot) {
        try {
            foreach ($lpKeyName in $cpuRegRoot.GetSubKeyNames()) {
                if ($lpKeyName -notmatch '^\d+$') { continue }
                $lpSub = $cpuRegRoot.OpenSubKey($lpKeyName, $false)
                if ($null -ne $lpSub) {
                    try {
                        $hwApic = $lpSub.GetValue("~ApicId", $null)
                        if ($null -eq $hwApic) { $hwApic = $lpSub.GetValue("InitialApicId", $null) }
                        if ($null -eq $hwApic) { $hwApic = $lpSub.GetValue("ApicId", $null) }
                        if ($null -ne $hwApic) {
                            $apicToLp[[int]$hwApic] = [int]$lpKeyName
                        }
                    } finally {
                        $lpSub.Dispose()
                    }
                }
            }
        } finally {
            $cpuRegRoot.Dispose()
        }
    }

    $events = @()
    try {
        if ($null -ne $UltixSync) { $UltixSync.Progress = 25 }
        $events = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-WHEA-Logger'} -MaxEvents 500 -ErrorAction Stop)
    } catch {
        $errId = [string]$_.FullyQualifiedErrorId
        $isNoEvents = (
            $errId -like 'NoMatchingEventsFound,*' -or
            ($null -ne $_.Exception -and $_.Exception.Message -match 'No events were found')
        )
        if (-not $isNoEvents) {
            if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
            throw
        }
        $events = @()
    }

    $totalEvents     = $events.Count
    $idx             = 0
    $xmlParseFailCnt = 0
    $lastXmlParseErr = ""

    foreach ($evt in $events) {
        $idx++
        if ($null -ne $UltixSync -and $totalEvents -gt 0 -and ($idx % 10 -eq 0 -or $idx -eq $totalEvents)) {
            $UltixSync.Progress = 25 + [int](($idx / $totalEvents) * 75)
        }

        $apicId   = "N/A"
        $coreInfo = ""
        $msg      = $evt.Message
        $id       = $evt.Id

        try {
            $xml = [xml]$evt.ToXml()
            $xmlApic = ($xml.Event.EventData.Data | Where-Object { $_.Name -match '^(APICId|ProcessorId)$' } | Select-Object -First 1).'#text'
            if ($xmlApic -match '^\d+$') { $apicId = $xmlApic }
            elseif ($xmlApic -match '^0x([0-9a-fA-F]+)$') { $apicId = [convert]::ToInt32($matches[1], 16).ToString() }
        } catch {
            $xmlParseFailCnt++
            $lastXmlParseErr = $_.Exception.Message
        }

        if ($apicId -eq "N/A" -and $msg -match "APIC ID:\s*(\d+)") { 
            $apicId = $matches[1]
        }

            if ($apicId -match '^\d+$') {
                $rawApic = [int]$apicId
                $lpIdx = if ($apicToLp.ContainsKey($rawApic)) { $apicToLp[$rawApic] } else { $rawApic }
                $matchedCore = -1
                if ($lpIdx -ge 0 -and $lpIdx -lt 64) {
                    $threadBit = ([int64]1 -shl $lpIdx)
                    for ($c = 0; $c -lt $coreCount; $c++) {
                        if (($coreMasks[$c] -band $threadBit) -ne 0) {
                            $matchedCore = $c
                            break
                        }
                    }
                }
                if ($matchedCore -ge 0) {
                    $coreInfo = "(Core $matchedCore / LP#$lpIdx)"
                } else {
                    $coreInfo = "(LP#$lpIdx)"
                }
            }

            $humanReadable = "Unknown Hardware Error"
            if ($id -eq 18) { 
                $humanReadable = "[CPU] Cache/Core Error -> Vcore too low or Curve Optimizer too aggressive!" 
            } elseif ($id -eq 19) { 
                $humanReadable = "[IF/SoC] Interconnect Error -> FCLK unstable or VSOC/VDDG too low!" 
            } elseif ($id -eq 47) { 
                $humanReadable = "[RAM] Memory Controller -> tREFI/tRFC too tight or VDDQ too low!" 
            } elseif ($id -in @(1, 17)) {
                $humanReadable = "[PCIe] Bus/Link Error -> Check GPU/NVMe PCIe Gen speed, riser, or ASPM!"
            } else {
                if ($msg -match "Error Type:\s*(.+?)\r?\n") { $humanReadable = $matches[1] }
            }

            $time = $evt.TimeCreated.ToString("yyyy-MM-dd HH:mm:ss")

            $results.Add([PSCustomObject]@{
            UIDisplayName = "WHEA ID $id | APIC: $apicId"
            IsDetected    = $true
            Time          = $time
            EventID       = $id
            ApicID        = "$apicId $coreInfo".Trim()
            ErrorType     = $humanReadable
            RawMessage    = $msg
        })
    }

    if ($xmlParseFailCnt -gt 0 -and (Get-Command -Name Write-GUI -ErrorAction SilentlyContinue)) {
        Write-GUI "    [!] WHEA XML decode failed on $xmlParseFailCnt event(s); used message regex fallback (last error: $lastXmlParseErr)."
    }
    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    return $results
}

function Clear-WHEALogs {
    Write-GUI " -> Clearing System Event Log (WHEA Records)..."
    try {
        $ec = Invoke-UltixExe -FilePath "wevtutil.exe" -Arguments @("cl", "System") -Module "Z7B_Diag"
        if ($ec -ne 0) { throw "wevtutil exited with code $ec" }
        Write-GUI "    [OK] System log successfully wiped."
        return $true
    } catch {
        Write-GUI "    [!] Failed to clear System log: $($_.Exception.Message)"
        return $false
    }
}

function Show-WHEAModal {
    param ([string]$Title, [string]$Description)

    $wheaEngNote = "WHEA ID 18 = Core/Cache Vcore or Curve Optimizer | ID 19 = FCLK/VSOC/VDDG interconnect | ID 47 = RAM/IMC timings | ID 1/17 = PCIe link/ASPM. APIC IDs are mapped to physical cores via kernel HAL registry."
    $modal = New-UltixModalDialog -Title $Title -Width 900 -Height 714 -MinWidth 860 -MinHeight 630 -EngineeringNote $wheaEngNote -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 62

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = $Description
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 12)
    $lblDesc.Size = New-Object System.Drawing.Size(725, 42)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $btnRefresh = New-UltixButton -Parent $modal -Text "Scan Now" -X 755 -Y 15 -Width 115 -Height 35 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Top, Right'

    $listView = New-Object System.Windows.Forms.ListView
    $listView.Location = New-Object System.Drawing.Point(15, 60)
    $listView.Size = New-Object System.Drawing.Size(855, 290)
    $listView.BackColor = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
    $listView.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
    $listView.BorderStyle = "FixedSingle"
    $listView.Font = Get-UltixFont -Role "GridMono"
    $listView.Anchor = 'Top, Bottom, Left, Right'
    $listView.View = [System.Windows.Forms.View]::Details
    $listView.FullRowSelect = $true
    $listView.MultiSelect = $false
    $listView.GridLines = $false
    Enable-UltixDoubleBuffer -Control $listView

    $listView.Columns.Add("Time", 170) | Out-Null
    $listView.Columns.Add("Event ID", 85) | Out-Null
    $listView.Columns.Add("APIC ID", 155) | Out-Null
    $listView.Columns.Add("Error Source / Details", 425) | Out-Null

    $lblRawHdr = New-Object System.Windows.Forms.Label
    $lblRawHdr.Text = "Raw WHEA Event Details (MCA Bank / Transaction Type / Error Source):"
    $lblRawHdr.UseMnemonic = $false
    $lblRawHdr.Location = New-Object System.Drawing.Point(15, 358)
    $lblRawHdr.Size = New-Object System.Drawing.Size(855, 20)
    $lblRawHdr.Font = Get-UltixFont -Role "ModalLabel"
    $lblRawHdr.ForeColor = [System.Drawing.Color]::LightSkyBlue
    $lblRawHdr.Anchor = 'Bottom, Left, Right'

    $txtRawWhea = New-Object System.Windows.Forms.TextBox
    $txtRawWhea.Location = New-Object System.Drawing.Point(15, 380)
    $txtRawWhea.Size = New-Object System.Drawing.Size(855, 160)
    $txtRawWhea.BackColor = [System.Drawing.Color]::FromArgb(255, 20, 22, 25)
    $txtRawWhea.ForeColor = [System.Drawing.Color]::FromArgb(255, 205, 220, 235)
    $txtRawWhea.BorderStyle = "FixedSingle"
    $txtRawWhea.Multiline = $true
    $txtRawWhea.ReadOnly = $true
    $txtRawWhea.WordWrap = $true
    $txtRawWhea.ScrollBars = "Vertical"
    $txtRawWhea.Font = Get-UltixFont -Role "ModalMono"
    $txtRawWhea.Text = "Click any WHEA record above to inspect full raw Event Viewer payload (Ctrl+C to copy)."
    $txtRawWhea.Anchor = 'Bottom, Left, Right'

    $listView.Add_SelectedIndexChanged({
        if ($listView.SelectedItems.Count -gt 0 -and $null -ne $listView.SelectedItems[0].Tag) {
            $rec = $listView.SelectedItems[0].Tag
            $rawBody = if (-not [string]::IsNullOrWhiteSpace($rec.RawMessage)) { $rec.RawMessage.Trim() } else { "(No raw Event Viewer message payload attached.)" }
            $txtRawWhea.Text = "Time: $($rec.Time) | Event ID: $($rec.EventID) | APIC: $($rec.ApicID)`r`nVerdict: $($rec.ErrorType)`r`n--------------------------------------------------------------------------------`r`n$rawBody"
        }
    }.GetNewClosure())

    $btnClear = New-UltixButton -Parent $modal -Text "Wipe Logs (Prepare for Test)" -X 15 -Y 550 -Width 255 -Height 38 -RGB @(150, 60, 60)
    $btnClear.Anchor = 'Bottom, Left'

    $btnCopyRaw = New-UltixButton -Parent $modal -Text "Copy Raw Log" -X 280 -Y 550 -Width 155 -Height 38 -RGB @(45, 85, 125)
    $btnCopyRaw.Anchor = 'Bottom, Left'
    $btnCopyRaw.Add_Click({
        if (-not [string]::IsNullOrWhiteSpace($txtRawWhea.Text)) {
            try {
                [System.Windows.Forms.Clipboard]::SetText($txtRawWhea.Text)
            } catch {
                Write-GUI "    [!] Failed to copy WHEA raw log to clipboard: $($_.Exception.Message)"
                [void][System.Windows.Forms.MessageBox]::Show("Failed to copy WHEA raw log to clipboard (it may be locked by another process).`r`n`r`nError: $($_.Exception.Message)", "Clipboard Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            }
        }
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 750 -Y 550 -Width 120 -Height 38 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Right'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $modal.Add_KeyDown({
        param($src, $e)
        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::C -and $listView.Focused -and -not [string]::IsNullOrWhiteSpace($txtRawWhea.Text)) {
            try {
                [System.Windows.Forms.Clipboard]::SetText($txtRawWhea.Text)
            } catch {
                Write-GUI "    [!] Failed to copy WHEA raw log to clipboard (Ctrl+C): $($_.Exception.Message)"
                [void][System.Windows.Forms.MessageBox]::Show("Failed to copy WHEA raw log to clipboard (it may be locked by another process).`r`n`r`nError: $($_.Exception.Message)", "Clipboard Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
            }
            $e.SuppressKeyPress = $true
        }
    }.GetNewClosure())

    $refreshData = ({
        $uiModal    = $modal
        $uiListView = $listView
        $uiRawBox   = $txtRawWhea
        $bgEven     = [System.Drawing.Color]::FromArgb(255, 28, 30, 34)
        $bgOdd      = [System.Drawing.Color]::FromArgb(255, 36, 39, 45)
        $bgAlert    = [System.Drawing.Color]::FromArgb(255, 50, 26, 28)

        $uiListView.Items.Clear()
        $loadingItem = New-Object System.Windows.Forms.ListViewItem("Scanning...")
        [void]$loadingItem.SubItems.Add("---")
        [void]$loadingItem.SubItems.Add("---")
        [void]$loadingItem.SubItems.Add("Parsing System WHEA Event Log in background Runspace...")
        $loadingItem.BackColor = $bgEven
        $loadingItem.ForeColor = [System.Drawing.Color]::LightSkyBlue
        [void]$uiListView.Items.Add($loadingItem)
        $uiRawBox.Text = "Scanning System Event Log for WHEA-Logger records..."

        $sb = (Get-Command -Name Get-HardwareState_WHEA).ScriptBlock
        $onScanError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }
            $uiListView.Items.Clear()
            $errItem = New-Object System.Windows.Forms.ListViewItem("ERROR")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("---")
            [void]$errItem.SubItems.Add("WHEA scan failed: $ErrMsg")
            $errItem.BackColor = $bgAlert
            $errItem.ForeColor = [System.Drawing.Color]::OrangeRed
            [void]$uiListView.Items.Add($errItem)
            $uiRawBox.Text = "[ERROR] WHEA scan failed:`r`n$ErrMsg"
        }.GetNewClosure())
        Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable @($btnRefresh, $btnClear, $btnCopyRaw) -OnError $onScanError -OnComplete ({
            param($output)
            Update-Progress 0
            if ($null -eq $uiModal -or $uiModal.IsDisposed -or $null -eq $uiListView -or $uiListView.IsDisposed) { return }
            
            $uiListView.BeginUpdate()
            $uiListView.Items.Clear()
            [array]$auditData = @($output | Where-Object { $null -ne $_ })
            
            if ($auditData.Count -gt 0) {
                $rIdx = 0
                foreach ($item in $auditData) {
                    $rowBg = if (($rIdx % 2) -eq 0) { $bgEven } else { $bgOdd }
                    $lvItem = New-Object System.Windows.Forms.ListViewItem([string]$item.Time)
                    $lvItem.BackColor = $rowBg
                    $lvItem.Tag = $item

                    $idSub = $lvItem.SubItems.Add([string]$item.EventID)
                    $idSub.BackColor = $rowBg
                    
                    $apicSub = $lvItem.SubItems.Add([string]$item.ApicID)
                    $apicSub.BackColor = $rowBg
                    if ($item.ApicID -ne "N/A") {
                        $lvItem.UseItemStyleForSubItems = $false
                        $apicSub.ForeColor = [System.Drawing.Color]::FromArgb(255, 255, 150, 150)
                        $apicSub.BackColor = $bgAlert
                    }
                    
                    $errSub = $lvItem.SubItems.Add([string]$item.ErrorType)
                    $errSub.BackColor = $rowBg
                    $errSub.ForeColor = [System.Drawing.Color]::FromArgb(255, 235, 240, 245)
                    [void]$uiListView.Items.Add($lvItem)
                    $rIdx++
                }
                $uiListView.EndUpdate()
                $uiListView.Items[0].Selected = $true
            } else {
                $lvItem = New-Object System.Windows.Forms.ListViewItem("---")
                [void]$lvItem.SubItems.Add("---")
                [void]$lvItem.SubItems.Add("---")
                [void]$lvItem.SubItems.Add("No WHEA errors found. Hardware is perfectly stable.")
                $lvItem.BackColor = $bgEven
                $lvItem.ForeColor = [System.Drawing.Color]::FromArgb(255, 145, 230, 165)
                [void]$uiListView.Items.Add($lvItem)
                $uiListView.EndUpdate()
                $uiRawBox.Text = "Zero Microsoft-Windows-WHEA-Logger records found in the System Event Log.`r`nCPU Curve Optimizer, FCLK, DDR5 memory controller, and PCIe links show no logged hardware faults."
            }
        }.GetNewClosure())
    }.GetNewClosure())
    
    &$refreshData
    $btnRefresh.Add_Click({ &$refreshData }.GetNewClosure())

    $btnClear.Add_Click({
        $confirmMsg = "This will permanently clear the ENTIRE Windows System Event Log (wevtutil cl System), including non-WHEA driver, service, and kernel records.`r`n`r`nProceed with wiping the System Event Log?"
        $confirmRes = [System.Windows.Forms.MessageBox]::Show($modal, $confirmMsg, "Confirm System Event Log Wipe", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning, [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
        if ($confirmRes -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $uiModal   = $modal
        $uiRawBox  = $txtRawWhea
        $uiRefresh = $refreshData
        if ($null -ne $uiRawBox -and -not $uiRawBox.IsDisposed) {
            $uiRawBox.Text = "Clearing Windows System Event Log (wevtutil.exe cl System) in background Runspace..."
        }
        Update-Progress 20

        $sbClear = (Get-Command -Name Clear-WHEALogs).ScriptBlock
        $onClearComplete = ({
            param($output)
            Update-Progress 0
            $cleared = (@($output | Where-Object { $_ -is [bool] }) | Select-Object -Last 1) -eq $true
            if ($null -eq $uiModal -or $uiModal.IsDisposed) { return }

            if ($cleared) {
                & $uiRefresh
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "System Event Log wiped. Ready for next stability test.", "Logs Cleared", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
            } else {
                if ($null -ne $uiRawBox -and -not $uiRawBox.IsDisposed) {
                    $uiRawBox.Text = "[ERROR] Failed to clear the System Event Log (wevtutil returned an error). Check the Main Log or Expert Console for details."
                }
                [void][System.Windows.Forms.MessageBox]::Show($uiModal, "Failed to clear the System Event Log (wevtutil returned an error).`r`n`r`nCheck the Main Log or Expert Console for details.", "Clear Logs Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            }
        }.GetNewClosure())

        $onClearError = ({
            param([string]$ErrMsg)
            Update-Progress 0
            Write-GUI "    [ERROR] Failed to clear System Event Log: $ErrMsg"
            if ($null -eq $uiModal -or $uiModal.IsDisposed) { return }
            if ($null -ne $uiRawBox -and -not $uiRawBox.IsDisposed) {
                $uiRawBox.Text = "[ERROR] Failed to clear System Event Log:`r`n$ErrMsg"
            }
            [void][System.Windows.Forms.MessageBox]::Show($uiModal, "Failed to clear the System Event Log.`r`n`r`nError: $ErrMsg", "Clear Logs Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $sbClear -ControlsToDisable @($btnRefresh, $btnClear, $btnCopyRaw) -OnComplete $onClearComplete -OnError $onClearError
    }.GetNewClosure())

    $modal.Controls.AddRange(@($lblDesc, $listView, $lblRawHdr, $txtRawWhea))
    try {
        [void](Show-UltixModalDialog -Form $modal)
    } finally {
        $modal.Dispose()
    }
}

# ------------------------------------------
# Z7B: USB XHCI ROOT-HUB TOPOLOGY & HID POLLING MAPPER
# ------------------------------------------
function Get-UsbTopologyMap {
    param([bool]$IncludeRawHubs = $false)

    $controllers = [System.Collections.Generic.List[PSCustomObject]]::new()
    [int64[]]$rawCoreMasks = @(Get-UltixPhysicalCoreMasks)
    [uint64[]]$coreMasksU64 = if ($rawCoreMasks.Count -gt 0) {
        @($rawCoreMasks | ForEach-Object { ConvertTo-UltixCoreMaskUInt64 -Mask $_ })
    } else {
        @([uint64]3, [uint64]12)
    }
    [uint64]$core0Mask = if ($coreMasksU64.Count -ge 1) { $coreMasksU64[0] } else { [uint64]3 }

    $pciRoot  = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum\PCI", $false)
    $enumRoot = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SYSTEM\CurrentControlSet\Enum", $false)
    if ($null -eq $pciRoot) {
        if ($null -ne $enumRoot) { $enumRoot.Dispose() }
        return @()
    }

    try {
        foreach ($venName in $pciRoot.GetSubKeyNames()) {
            $venKey = $pciRoot.OpenSubKey($venName, $false)
            if ($null -eq $venKey) { continue }
            try {
                foreach ($instName in $venKey.GetSubKeyNames()) {
                    $instKey = $venKey.OpenSubKey($instName, $false)
                    if ($null -eq $instKey) { continue }
                    try {
                        $svcVal = [string]$instKey.GetValue("Service", "")
                        if ($svcVal -notmatch '^(?i)(USBXHCI|USB4|usbehci)$') { continue }

                        $instanceId = "PCI\$venName\$instName"
                        if ([WinUltix.PnpTree]::GetDeviceConfigStatus($instanceId) -ne 0) { continue }

                        $rawDescAttr = [string]$instKey.GetValue("DeviceDesc", "")
                        $rawFriendly = [string]$instKey.GetValue("FriendlyName", "")
                        $rawCtrlName = if ($rawDescAttr -match '^@usbxhci\.inf,') { $rawDescAttr } elseif (-not [string]::IsNullOrWhiteSpace($rawFriendly)) { $rawFriendly } else { $rawDescAttr }
                        $ctrlName    = Format-UltixDeviceName -RawName $rawCtrlName

                        $locInfo = [string]$instKey.GetValue("LocationInformation", "")
                        $bdfTag  = ""
                        if ($locInfo -match '\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)\)\s*$' -or $locInfo -match '(?<![%\d])(\d+)\D+(?<![%\d])(\d+)\D+(?<![%\d])(\d+)\s*$') {
                            $bdfTag = ("B{0:X2}:{1:X2}.{2}" -f [int]$matches[1], [int]$matches[2], [int]$matches[3])
                        }

                        $parents = @([WinUltix.PnpTree]::GetParentChain($instanceId))
                        $pciBridgeHops = @($parents | Where-Object { $_ -like "PCI\*" }).Count
                        $hopLabel = if ($pciBridgeHops -eq 1) { "1 PCIe Hop" } else { "$pciBridgeHops PCIe Hops" }

                        $routeRank = 2
                        $routingBadge = if ($venName -match 'DEV_43[A-F0-9]{2}' -or $ctrlName -match '(?i)Chipset') {
                            $routeRank = 2
                            if ($pciBridgeHops -ge 3) { "[CHIPSET PCH (Daisy-Chained / $pciBridgeHops Hops)]" }
                            else { "[CHIPSET PCH ($hopLabel)]" }
                        } elseif ($venName -match 'VEN_8086' -and $pciBridgeHops -eq 0 -and $ctrlName -notmatch '(?i)(USB4|Thunderbolt)') {
                            $routeRank = 1
                            "[INTEL PCH INTEGRATED (DMI Link - 0 Bridge Hops)]"
                        } elseif ($pciBridgeHops -le 1) {
                            $routeRank = 0
                            $hopTxt = if ($pciBridgeHops -eq 1) { "1 PCIe Hop" } else { "0 Bridge Hops" }
                            "[CPU DIRECT SoC LANES ($hopTxt - Lowest Latency)]"
                        } else {
                            $routeRank = 2
                            "[SECONDARY / PCH BRIDGE ($hopLabel)]"
                        }

                        $msiOn = $false
                        $msiKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\MessageSignaledInterruptProperties", $false)
                        if ($null -ne $msiKey) {
                            try { $msiOn = ($msiKey.GetValue("MSISupported", $null) -eq 1) } finally { $msiKey.Dispose() }
                        }

                        $irqTag = "Core 0 (Default)"
                        $affKey = $instKey.OpenSubKey("Device Parameters\Interrupt Management\Affinity Policy", $false)
                        if ($null -ne $affKey) {
                            try {
                                $devPol = $affKey.GetValue("DevicePolicy", $null)
                                $rawMaskObj = $affKey.GetValue("AssignmentSetOverride", $null)
                                if ($devPol -eq 5) {
                                    $irqTag = "Spread (All Cores)"
                                } elseif ($devPol -eq 4 -and $null -ne $rawMaskObj) {
                                    [uint64]$mVal = Get-UltixAffinityOverrideMask -RawValue $rawMaskObj
                                    if ($mVal -gt 0) {
                                        $cHint = ""
                                        for ($cIdx = 0; $cIdx -lt $coreMasksU64.Count; $cIdx++) {
                                            $cm = $coreMasksU64[$cIdx]
                                            if (($mVal -band $cm) -eq $mVal) {
                                                $cHint = if ($cIdx -eq 0) { " (C0)" } else { " (C$cIdx Offloaded)" }
                                                break
                                            }
                                        }
                                        if ([string]::IsNullOrEmpty($cHint)) {
                                            $hitCores = [System.Collections.Generic.List[string]]::new()
                                            for ($cIdx = 0; $cIdx -lt $coreMasksU64.Count; $cIdx++) {
                                                if (($mVal -band $coreMasksU64[$cIdx]) -ne 0) { $hitCores.Add("C$cIdx") }
                                            }
                                            if ($hitCores.Count -gt 0) {
                                                $offSuffix = if (($mVal -band $core0Mask) -eq 0) { " Offloaded" } else { "" }
                                                $cHint = " ($($hitCores -join '+')$offSuffix)"
                                            }
                                        }
                                        $irqTag = "0x$($mVal.ToString('X'))$cHint"
                                    }
                                }
                            } finally {
                                $affKey.Dispose()
                            }
                        }

                        $endpoints           = [System.Collections.Generic.List[PSCustomObject]]::new()
                        $hubNames            = [System.Collections.Generic.List[string]]::new()
                        $hasMouse            = $false
                        $hasAudio            = $false
                        $hasCam              = $false
                        $hasStorage          = $false
                        $hasVr               = $false
                        $hasThrottledStorage = $false
                        $throttledLabel      = ""
                        $mouseLabel          = ""
                        $mouseIsHighSpeed    = $false
                        $audioLabel          = ""
                        $storageLabel        = ""
                        $conflictList        = [System.Collections.Generic.List[string]]::new()
                        $seenEpKeys          = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

                        $usbTree     = Get-UltixUsbPhysicalDevices -InstanceId $instanceId -EnumRoot $enumRoot -ProbeHubSpeeds
                        $rootHubInfo = $usbTree.RootHubInfo
                        $physDevices = $usbTree.Devices

                        foreach ($phys in $physDevices) {
                            $epInfo    = Resolve-UltixUsbEndpointInfo -PhysDevice $phys
                            $bestName  = $epInfo.BestName
                            $role      = $epInfo.Role
                            $activeSvc = $epInfo.ActiveService
                            $isHub     = $epInfo.IsHub

                            if ($epInfo.IsStorage) {
                                $hasStorage = $true
                                if ([string]::IsNullOrEmpty($storageLabel)) { $storageLabel = $bestName }
                                $conflictList.Add("Storage: $bestName")
                                if ($epInfo.IsThrottledStorage) {
                                    $hasThrottledStorage = $true
                                    $throttledLabel = "$bestName ($($phys.LinkSpeed))"
                                }
                            } elseif ($epInfo.IsVr) {
                                $hasVr = $true
                            } elseif ($epInfo.IsAudio) {
                                $hasAudio = $true
                                if ([string]::IsNullOrEmpty($audioLabel)) { $audioLabel = $bestName }
                                $conflictList.Add("DAC: $bestName")
                            } elseif ($epInfo.IsCam) {
                                $hasCam = $true
                                $conflictList.Add("Cam: $bestName")
                            } elseif ($epInfo.IsMouse) {
                                $hasMouse = $true
                                $mouseLabel = $bestName
                                if ($epInfo.MouseIsHighSpeed) { $mouseIsHighSpeed = $true }
                            }

                            $portBadge = if ($phys.PortNumber -gt 0) {
                                $pPrefix = if ($phys.Depth -le 2) { "Port #$($phys.PortNumber)" } else { "Hub Port #$($phys.PortNumber)" }
                                if ($phys.LinkSpeed) { " [$pPrefix | $($phys.LinkSpeed)]" } else { " [$pPrefix]" }
                            } else { "" }

                            if ($isHub) {
                                $hubNames.Add($bestName)
                                if (-not $IncludeRawHubs) { continue }
                            }

                            $dedupKey = "$role|$bestName|$($phys.PortNumber)|$($phys.Depth)"
                            if (-not $seenEpKeys.Add($dedupKey)) { continue }

                            $endpoints.Add([PSCustomObject]@{
                                Role       = $role
                                Name       = "$bestName$portBadge"
                                InstanceId = $phys.DevId
                                Service    = $activeSvc
                                Depth      = $phys.Depth
                            })
                        }

                        if (-not $IncludeRawHubs -and $hubNames.Count -gt 0) {
                            $uniqueHubs = @($hubNames | Select-Object -Unique) -join ", "
                            $endpoints.Add([PSCustomObject]@{
                                Role       = "[ONBOARD HUBS]"
                                Name       = "$($hubNames.Count)x Passive USB 2.0/3.x Port Splitters ($uniqueHubs)"
                                InstanceId = "HUB_SUMMARY"
                                Service    = "0% DMA Load"
                                Depth      = 99
                            })
                        }

                        $portMapSummary = if ($venName -match 'DEV_15B8') {
                            "1 Internal SoC Line (USB 2.0 480 Mbps - Unrouted on Desktop PCB)"
                        } elseif ($null -ne $rootHubInfo -and $rootHubInfo.TotalPorts -gt 0) {
                            $ssLabel = if ($ctrlName -match '(?i)(USB4|40G)' -or $venName -match 'DEV_2426') {
                                "USB4 40 Gbps"
                            } elseif ($rootHubInfo.SsPlusPorts -gt 0 -or $ctrlName -match '(?i)(3\.2|3\.1)') {
                                "USB 3.x SuperSpeed (5/10/20 Gbps)"
                            } else {
                                "USB 3.0 SuperSpeed (5 Gbps)"
                            }
                            "$($rootHubInfo.TotalPorts) Logical Lines ($($rootHubInfo.Usb3Ports)x $ssLabel + $($rootHubInfo.Usb2Ports)x USB 2.0 High-Speed [480 Mbps] | Active: $($rootHubInfo.ActivePorts))"
                        } else {
                            "Root Hub port descriptor unavailable"
                        }

                        $isChipsetOrBridge = ($routeRank -eq 2)
                        $statusAdvice = "Optimal Isolation"
                        $severity     = "Green"
                        if ($hasMouse -and ($hasAudio -or $hasCam -or $hasStorage)) {
                            $confTargets  = ($conflictList | Select-Object -Unique) -join ", "
                            $statusAdvice = "[!] CONTENTION: Mouse ($mouseLabel) shares XHCI bus with $confTargets!"
                            $severity     = "Red"
                        } elseif ($hasAudio -and $hasStorage) {
                            $statusAdvice = "[*] Notice: Audio DAC ($audioLabel) shares XHCI bus with Storage ($storageLabel) - move Storage to another controller"
                            $severity     = "Yellow"
                        } elseif ($hasVr -and $isChipsetOrBridge) {
                            $statusAdvice = "[*] Notice: VR HMD is on Chipset PCH ($hopLabel) - move to CPU Direct lanes for stable bandwidth"
                            $severity     = "Yellow"
                        } elseif ($hasMouse -and $isChipsetOrBridge -and $pciBridgeHops -ge 2) {
                            $statusAdvice = "[*] Notice: Mouse ($mouseLabel) is on multi-hop Chipset PCH ($hopLabel) - move to CPU Direct lanes"
                            $severity     = "Yellow"
                        } elseif ($hasMouse -and $isChipsetOrBridge -and $pciBridgeHops -le 1) {
                            if ($mouseIsHighSpeed) {
                                $statusAdvice = "[*] Notice: High-Speed 4K/8KHz-capable Mouse on 1-Hop PCH - CPU Direct lanes preferred"
                                $severity     = "Yellow"
                            } else {
                                $statusAdvice = "Optimal Isolation (1-Hop PCH - Low Latency for 1KHz HID; CPU Direct optional)"
                                $severity     = "Green"
                            }
                        } elseif ($hasThrottledStorage) {
                            $statusAdvice = "[*] Notice: USB Storage [$throttledLabel] is running at USB 2.0 speed - move to a SuperSpeed port/cable"
                            $severity     = "Yellow"
                        } elseif ($endpoints.Count -eq 0) {
                            if ($venName -match 'DEV_15B8') {
                                $statusAdvice = "[Internal SoC USB 2.0 Node - Unrouted on Desktop PCB]"
                            } else {
                                $statusAdvice = "[Idle Root Hub - Free Ports Available]"
                            }
                            $severity = "Gray"
                        }

                        $controllers.Add([PSCustomObject]@{
                            ControllerName     = $ctrlName
                            BdfTag             = $bdfTag
                            InstanceId         = $instanceId
                            RoutingBadge       = $routingBadge
                            PortSummary        = $portMapSummary
                            RouteRank          = $routeRank
                            PciHops            = $pciBridgeHops
                            MsiEnabled         = $msiOn
                            IrqAffinity        = $irqTag
                            Endpoints          = @($endpoints)
                            Advice             = $statusAdvice
                            Severity           = $severity
                            HasAudioStorageMix = ($hasAudio -and $hasStorage -and -not $hasMouse)
                            AudioLabel         = $audioLabel
                            StorageLabel       = $storageLabel
                        })
                    } catch {
                        $controllers.Add([PSCustomObject]@{
                            ControllerName     = "PCI\$venName\$instName"
                            BdfTag             = ""
                            InstanceId         = "PCI\$venName\$instName"
                            RoutingBadge       = "[PROBE WARNING]"
                            PortSummary        = "Controller probe error: $($_.Exception.Message)"
                            RouteRank          = 99
                            PciHops            = 99
                            MsiEnabled         = $false
                            IrqAffinity        = "Unknown"
                            Endpoints          = @()
                            Advice             = "[!] Failed to enumerate this USB controller node"
                            Severity           = "Yellow"
                            HasAudioStorageMix = $false
                            AudioLabel         = ""
                            StorageLabel       = ""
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
        if ($null -ne $enumRoot) { $enumRoot.Dispose() }
    }

    $usableCtrlCount = @($controllers | Where-Object { $_.InstanceId -notmatch 'DEV_15B8' }).Count
    if ($usableCtrlCount -le 2) {
        foreach ($c in $controllers) {
            if ($c.HasAudioStorageMix) {
                $c.Advice = "[*] Shared Bus (2-Ctrl Board): Audio DAC ($($c.AudioLabel)) + Storage ($($c.StorageLabel)) - avoid heavy disk I/O during playback"
            }
        }
    }

    return @($controllers | Sort-Object RouteRank, PciHops, BdfTag, ControllerName)
}

function Show-UsbTopologyModal {
    $usbEngNote = "Read-only PnP/IOCTL topology probe (zero OS or registry modifications). Keep 4K/8KHz mice and VR headsets on [CPU DIRECT SoC] controllers and isolate them from USB Audio DACs or external SSDs."
    $modal = New-UltixModalDialog -Title "WinUltix - USB XHCI Root-Hub Topology & Contention Mapper" -Width 940 -Height 752 -MinWidth 940 -MinHeight 650 -EngineeringNote $usbEngNote -EngineeringNotePosition "Bottom" -EngineeringNoteHeight 62

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = "Maps every physical USB XHCI controller back to the PCIe Root Complex. Keep 4K/8KHz mice and VR headsets on [CPU DIRECT SoC LANES] and isolate them from USB Audio DACs or external SSDs."
    $lblDesc.UseMnemonic = $false
    $lblDesc.Location = New-Object System.Drawing.Point(15, 10)
    $lblDesc.Size = New-Object System.Drawing.Size(895, 40)
    $lblDesc.Font = Get-UltixFont -Role "ModalDesc"
    $lblDesc.ForeColor = [System.Drawing.Color]::FromArgb(255, 220, 225, 232)
    $lblDesc.Anchor = 'Top, Left, Right'

    $rtbMap = New-Object System.Windows.Forms.RichTextBox
    $rtbMap.Location = New-Object System.Drawing.Point(15, 54)
    $rtbMap.Size = New-Object System.Drawing.Size(895, 523)
    $rtbMap.BackColor = [System.Drawing.Color]::FromArgb(255, 18, 18, 18)
    $rtbMap.ForeColor = [System.Drawing.Color]::LightGray
    $rtbMap.BorderStyle = "FixedSingle"
    $rtbMap.ReadOnly = $true
    $rtbMap.Font = Get-UltixFont -Role "ModalMono"
    $rtbMap.Anchor = 'Top, Bottom, Left, Right'

    $chkShowHubs = New-Object System.Windows.Forms.CheckBox
    $chkShowHubs.Text = "Show Raw USB Hub Nodes"
    $chkShowHubs.UseMnemonic = $false
    $chkShowHubs.Location = New-Object System.Drawing.Point(440, 595)
    $chkShowHubs.Size = New-Object System.Drawing.Size(220, 24)
    $chkShowHubs.ForeColor = [System.Drawing.Color]::LightGray
    $chkShowHubs.Font = Get-UltixFont -Role "ModalInput"
    $chkShowHubs.Anchor = 'Bottom, Left'
    $chkShowHubs.Checked = $false

    $appendColored = ({
        param([string]$Text, [System.Drawing.Color]$Color)
        $rtbMap.SelectionStart  = $rtbMap.TextLength
        $rtbMap.SelectionLength = 0
        $rtbMap.SelectionColor  = $Color
        $rtbMap.AppendText($Text)
    }.GetNewClosure())

    $btnRefresh = New-UltixButton -Parent $modal -Text "Rescan USB Tree (Live)" -X 15 -Y 590 -Width 200 -Height 35 -RGB @(60, 100, 150)
    $btnRefresh.Anchor = 'Bottom, Left'

    $btnExportLog = New-UltixButton -Parent $modal -Text "Print Map to Main Log" -X 225 -Y 590 -Width 200 -Height 35 -RGB @(50, 110, 70)
    $btnExportLog.Anchor = 'Bottom, Left'
    $btnExportLog.Add_Click({
        Write-GUI "=== USB XHCI ROOT-HUB & PCIE TOPOLOGY MAP ==="
        foreach ($line in ($rtbMap.Text -split '\r?\n')) {
            if (-not [string]::IsNullOrWhiteSpace($line) -and $line -notmatch '^===') {
                Write-GUI "  $line"
            }
        }
        Write-GUI ""
    }.GetNewClosure())

    $btnClose = New-UltixButton -Parent $modal -Text "Close" -X 790 -Y 590 -Width 120 -Height 35 -RGB @(60, 60, 60)
    $btnClose.Anchor = 'Bottom, Right'
    $btnClose.DialogResult = "Cancel"
    $modal.CancelButton = $btnClose

    $renderTopologyAsync = ({
        $ctxModal  = $modal
        $ctxRtb    = $rtbMap
        $ctxChk    = $chkShowHubs
        $ctxAppend = $appendColored
        $ctxCtrls  = @($btnRefresh, $btnExportLog, $chkShowHubs)

        if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }
        $ctxRtb.Clear()
        & $ctxAppend "Probing USB XHCI controllers, PCIe bridge hops & IOCTL root-hub port speeds in background..." ([System.Drawing.Color]::LightSkyBlue)

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $sb = (Get-Command -Name Get-UsbTopologyMap).ScriptBlock
        $onScanError = ({
            param([string]$ErrMsg)
            $sw.Stop()
            if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }
            $ctxRtb.Clear()
            & $ctxAppend "[ERROR] USB XHCI Topology scan failed:`r`n$ErrMsg`r`n" ([System.Drawing.Color]::OrangeRed)
        }.GetNewClosure())

        Invoke-AsyncTask -ScriptBlock $sb -Arguments @($ctxChk.Checked) -ControlsToDisable $ctxCtrls -OnError $onScanError -OnComplete ({
            param($output)
            $sw.Stop()
            Update-Progress 0
            if ($null -eq $ctxModal -or $ctxModal.IsDisposed -or $null -eq $ctxRtb -or $ctxRtb.IsDisposed) { return }

            $ctxRtb.Clear()
            $scanMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)

            & $ctxAppend "================================================================================`r`n" ([System.Drawing.Color]::FromArgb(255, 70, 70, 70))
            & $ctxAppend ("QUICK WIRING GUIDE & HOW TO READ THIS TOPOLOGY MAP (Scan Time: {0:0.0} ms):`r`n" -f $scanMs) ([System.Drawing.Color]::Gold)
            & $ctxAppend "  1. [CPU DIRECT SoC] : Wired straight to CPU silicon (1 Hop). Best for 4K/8KHz Mice & VR.`r`n" ([System.Drawing.Color]::Cyan)
            & $ctxAppend "  2. [CHIPSET / DMI]  : Routed via motherboard chipset. Ideal for USB Audio DACs, Keyboards & Drives.`r`n" ([System.Drawing.Color]::LightSkyBlue)
            & $ctxAppend "  3. XHCI Isolation   : NEVER share one controller between an 8KHz Mouse and an Audio DAC or USB Drive.`r`n" ([System.Drawing.Color]::LightGreen)
            & $ctxAppend "  4. Logical Lines    : Every physical USB 3.x port contains 2 logical lines (1x SuperSpeed + 1x USB 2.0).`r`n" ([System.Drawing.Color]::Silver)
            & $ctxAppend "  5. Onboard Hubs/MCU : Passive PCB splitters (ASM107x) & static RGB (AURA) do NOT disturb Audio DACs.`r`n" ([System.Drawing.Color]::DarkGray)

            $map = @($output | Where-Object { $null -ne $_ })
            if ($map.Count -eq 0) {
                & $ctxAppend "`r`n[!] No active USB XHCI/EHCI controllers detected.`r`n" ([System.Drawing.Color]::Orange)
                return
            }

            $idx = 0
            foreach ($ctrl in $map) {
                $idx++
                $hdrColor = if ($ctrl.RoutingBadge -match "CPU DIRECT") { [System.Drawing.Color]::Cyan } else { [System.Drawing.Color]::LightSkyBlue }
                & $ctxAppend "================================================================================`r`n" ([System.Drawing.Color]::FromArgb(255, 70, 70, 70))
                $bdfHeader = if (-not [string]::IsNullOrWhiteSpace($ctrl.BdfTag)) { " [$($ctrl.BdfTag)]" } else { "" }
                & $ctxAppend "CONTROLLER #$idx$bdfHeader : $($ctrl.ControllerName)`r`n" $hdrColor
                & $ctxAppend "  PCIe Routing : $($ctrl.RoutingBadge)`r`n" $hdrColor
                & $ctxAppend "  PCI ID & IRQ : $($ctrl.InstanceId) | MSI: $(if($ctrl.MsiEnabled){'ON'}else{'OFF'}) | IRQ: $($ctrl.IrqAffinity)`r`n" ([System.Drawing.Color]::Silver)
                & $ctxAppend "  Root Hub Map : $($ctrl.PortSummary)`r`n" ([System.Drawing.Color]::LightSkyBlue)
                
                $advColor = switch ($ctrl.Severity) {
                    "Red"    { [System.Drawing.Color]::OrangeRed; break }
                    "Yellow" { [System.Drawing.Color]::Gold;      break }
                    "Green"  { [System.Drawing.Color]::LightGreen; break }
                    default  { [System.Drawing.Color]::DarkGray;  break }
                }
                & $ctxAppend "  Assessment   : $($ctrl.Advice)`r`n" $advColor

                if ($ctrl.Endpoints.Count -gt 0) {
                    & $ctxAppend "  Connected Endpoints:`r`n" ([System.Drawing.Color]::White)
                    foreach ($ep in $ctrl.Endpoints) {
                        $epColor = switch -Wildcard ($ep.Role) {
                            "*MOUSE*"   { [System.Drawing.Color]::LightGreen; break }
                            "*AUDIO*"   { [System.Drawing.Color]::Violet;     break }
                            "*VR*"      { [System.Drawing.Color]::Cyan;       break }
                            "*STORAGE*" { [System.Drawing.Color]::Orange;     break }
                            "*ONBOARD*" { [System.Drawing.Color]::DarkGray;   break }
                            "*HUB*"     { [System.Drawing.Color]::DarkGray;   break }
                            default     { [System.Drawing.Color]::LightGray;  break }
                        }
                        & $ctxAppend ("    +-- {0,-15} {1} ({2})`r`n" -f $ep.Role, $ep.Name, $ep.Service) $epColor
                    }
                } else {
                    & $ctxAppend "    +-- (No active external USB endpoints attached)`r`n" ([System.Drawing.Color]::DarkGray)
                }
                & $ctxAppend "`r`n" ([System.Drawing.Color]::LightGray)
            }
            $ctxRtb.SelectionStart = 0
            $ctxRtb.ScrollToCaret()
        }.GetNewClosure())
    }.GetNewClosure())

    $chkShowHubs.Add_CheckedChanged({ &$renderTopologyAsync }.GetNewClosure())
    $btnRefresh.Add_Click({ &$renderTopologyAsync }.GetNewClosure())

    $modal.Controls.AddRange(@($lblDesc, $rtbMap, $chkShowHubs))
    &$renderTopologyAsync
    try {
        [void](Show-UltixModalDialog -Form $modal)
    } finally {
        $modal.Dispose()
    }
}
