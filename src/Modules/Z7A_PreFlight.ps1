# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z7A_PREFLIGHT.PS1 - PRE-FLIGHT GAME MODE GENERATOR
# Z7A_PreFlight: Standalone Pre-Flight Game Mode generator (PerMonitorV2 DPI-aware desktop shortcut & PowerShell toggle for Affinity Lasso + Max CPPC with SYSTEM Dead Man's Switch).
# ==========================================

function New-PreFlightShortcut {
    $appDataFolder = "$env:LOCALAPPDATA\WinUltix"
    if (-not (Test-Path -LiteralPath $appDataFolder)) {
        try { New-Item -Path $appDataFolder -ItemType Directory -Force -ErrorAction Stop | Out-Null }
        catch {
            Write-GUI "    [!] Failed to create WinUltix AppData directory '$appDataFolder': $($_.Exception.Message)"
            [void][System.Windows.Forms.MessageBox]::Show("Failed to create WinUltix AppData directory.`r`n`r`nError: $($_.Exception.Message)", "Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            return
        }
    }
    
    $ps1Path = "$appDataFolder\PreFlight.ps1"
    $icoPath = "$appDataFolder\WinUltix.ico"

    # Ensure local WinUltix.ico cache exists and is non-empty across all 3 launch modes (src\, standalone .exe, and irm | iex)
    $hasValidIco = (Test-Path -LiteralPath $icoPath) -and ((Get-Item -LiteralPath $icoPath -ErrorAction SilentlyContinue).Length -gt 0)
    if (-not $hasValidIco) {
        if (Test-Path -LiteralPath $icoPath) {
            try { Remove-Item -LiteralPath $icoPath -Force -ErrorAction Stop }
            catch { Write-GUI "    [!] Failed to remove stale 0-byte icon cache '$icoPath': $($_.Exception.Message)" }
        }

        $resolvedScriptDir = $null
        foreach ($scopeName in @('Global', 'Script')) {
            $dirVar = Get-Variable -Name 'ScriptDir' -Scope $scopeName -ErrorAction SilentlyContinue
            if ($null -ne $dirVar -and -not [string]::IsNullOrWhiteSpace([string]$dirVar.Value)) {
                $resolvedScriptDir = [string]$dirVar.Value
                break
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($resolvedScriptDir)) {
            $parentDir = Split-Path -Path $resolvedScriptDir -Parent
            foreach ($cand in @((Join-Path $resolvedScriptDir "assets\WinUltix.ico"), (Join-Path $parentDir "assets\WinUltix.ico"))) {
                if (Test-Path -LiteralPath $cand) {
                    try {
                        Copy-Item -LiteralPath $cand -Destination $icoPath -Force -ErrorAction Stop
                        $hasValidIco = (Test-Path -LiteralPath $icoPath) -and ((Get-Item -LiteralPath $icoPath -ErrorAction SilentlyContinue).Length -gt 0)
                    } catch {
                        Write-GUI "    [!] Failed to copy WinUltix icon cache from '$cand': $($_.Exception.Message)"
                    }
                    break
                }
            }
        }

        # Fallback for standalone WinUltix.exe: persist embedded PE icon from memory to AppData cache
        if (-not $hasValidIco) {
            Initialize-WinUltixIcon
            if ($null -ne $global:UltixAppIcon) {
                $saveOk = $false
                try {
                    $fs = [System.IO.File]::Create($icoPath)
                    try {
                        $global:UltixAppIcon.Save($fs)
                        $saveOk = $true
                    } finally {
                        $fs.Dispose()
                    }
                } catch {
                    Write-GUI "    [!] Failed to persist embedded WinUltix icon cache '$icoPath': $($_.Exception.Message)"
                }

                $hasValidIco = $saveOk -and (Test-Path -LiteralPath $icoPath) -and ((Get-Item -LiteralPath $icoPath -ErrorAction SilentlyContinue).Length -gt 0)
                if (-not $hasValidIco -and (Test-Path -LiteralPath $icoPath)) {
                    try { Remove-Item -LiteralPath $icoPath -Force -ErrorAction Stop }
                    catch { Write-GUI "    [!] Failed to delete corrupt 0-byte icon cache '$icoPath': $($_.Exception.Message)" }
                }
            }
        }
    }

    $topo = Get-CPUTopologyProfile
    $maskInt64 = $topo.Mask.ToInt64()

    $affState  = if ($topo.IsSupported) { "`$true" } else { "`$false" }
    $affString = if ($topo.IsSupported) { "Affinity Lasso ($($topo.CoreDesc))" } else { "Affinity Lasso (Unsupported CPU - Disabled)" }
    $affColor  = if ($topo.IsSupported) { "White" } else { "DarkGray" }

    $code = @"
`$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not `$isAdmin) {
    `$argList = '-NoProfile -ExecutionPolicy Bypass -File "' + `$PSCommandPath + '"'
    Start-Process powershell.exe -ArgumentList `$argList -Verb RunAs -WindowStyle Minimized
    exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ([System.Management.Automation.PSTypeName]'WinUltix.PreFlightNative').Type) {
    Add-Type -TypeDefinition @'
    using System;
    using System.Runtime.InteropServices;
    namespace WinUltix {
        public static class PreFlightNative {
            [DllImport("dwmapi.dll", PreserveSig = true)]
            private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

            [DllImport("user32.dll", SetLastError = true)]
            private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

            public static void EnableDarkTitleBar(IntPtr handle) {
                if (handle == IntPtr.Zero) return;
                int useDark = 1;
                if (DwmSetWindowAttribute(handle, 20, ref useDark, sizeof(int)) != 0) {
                    DwmSetWindowAttribute(handle, 19, ref useDark, sizeof(int));
                }
            }

            public static void EnableGdiDpiScaling() {
                try { SetProcessDpiAwarenessContext(new IntPtr(-5)); } catch { }
            }
        }
    }
'@ -ErrorAction SilentlyContinue
}

[WinUltix.PreFlightNative]::EnableGdiDpiScaling()
[System.Windows.Forms.Application]::EnableVisualStyles()

`$c = 'HKCU:\Software\WinUltix\AffinityLasso'
`$p = 'HKLM:\SOFTWARE\WinUltix\CPPC'
function Get-Pcfg (`$g) {
    `$out = powercfg.exe /qh SCHEME_CURRENT SUB_PROCESSOR `$g 2>`$null
    if (-not `$out) { return `$null }
    `$hexLines = @(`$out -match ':\s*(0x[0-9a-fA-F]+)\s*`$')
    if (`$hexLines.Count -ge 2 -and `$hexLines[-2] -match '(0x[0-9a-fA-F]+)\s*`$') {
        return [convert]::ToInt32(`$matches[1], 16)
    } elseif (`$hexLines.Count -eq 1 -and `$hexLines[0] -match '(0x[0-9a-fA-F]+)\s*`$') {
        return [convert]::ToInt32(`$matches[1], 16)
    }
    return `$null
}

function Invoke-PcfgApply ([int]`$ValEpp, [int]`$ValDemote, [int]`$ValPromote) {
    `$cmds = @(
        @('/setacvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '36687f9e-e3a5-4dbf-b1dc-15eb381c6863', [string]`$ValEpp),
        @('/setdcvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '36687f9e-e3a5-4dbf-b1dc-15eb381c6863', [string]`$ValEpp),
        @('/setacvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '4b92d758-5a24-4851-a470-815d78aee119', [string]`$ValDemote),
        @('/setdcvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '4b92d758-5a24-4851-a470-815d78aee119', [string]`$ValDemote),
        @('/setacvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '7b224883-b3cc-4d79-819f-8374152cbe7c', [string]`$ValPromote),
        @('/setdcvalueindex', 'SCHEME_CURRENT', 'SUB_PROCESSOR', '7b224883-b3cc-4d79-819f-8374152cbe7c', [string]`$ValPromote),
        @('/setactive', 'SCHEME_CURRENT')
    )
    `$okCount = 0
    `$failures = [System.Collections.Generic.List[string]]::new()
    foreach (`$argArr in `$cmds) {
        `$outText = (& powercfg.exe @argArr 2>&1 | Out-String).Trim()
        `$ec = `$LASTEXITCODE
        if (`$ec -eq 0) {
            `$okCount++
        } else {
            `$cmdLine = `$argArr -join ' '
            `$detail = if ([string]::IsNullOrWhiteSpace(`$outText)) { "exit code `$ec" } else { "exit code `$ec (`$outText)" }
            `$failures.Add("powercfg `$cmdLine -> `$detail")
        }
    }
    return [PSCustomObject]@{ OkCount = `$okCount; Total = `$cmds.Count; Failures = `$failures }
}

`$curEpp = Get-Pcfg '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'
`$failsafeTask = Get-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -ErrorAction SilentlyContinue
`$isEngaged = ((`$null -ne `$failsafeTask) -or (`$curEpp -eq 0))
`$eppDisp = if (`$null -ne `$curEpp) { "`$curEpp%" } else { "N/A" }

`$frm = New-Object System.Windows.Forms.Form
`$frm.Text = "WinUltix - Pre-Flight Game Mode"
`$frm.Size = New-Object System.Drawing.Size(370, 215)
`$frm.StartPosition = "CenterScreen"
`$frm.FormBorderStyle = "FixedDialog"
`$frm.MaximizeBox = `$false
`$frm.MinimizeBox = `$false
`$frm.TopMost = `$true
`$frm.BackColor = [System.Drawing.Color]::FromArgb(255, 30, 30, 30)
`$frm.ForeColor = [System.Drawing.Color]::White
`$frmFont = New-Object System.Drawing.Font("Segoe UI", 9.5)
`$frm.Font = `$frmFont
`$icoFile = "`$env:LOCALAPPDATA\WinUltix\WinUltix.ico"
if (Test-Path -LiteralPath `$icoFile) {
    try { `$frm.Icon = New-Object System.Drawing.Icon(`$icoFile, 32, 32) }
    catch { Write-Warning ("Failed to load Pre-Flight window icon: " + `$_.Exception.Message) }
}
`$frm.Add_HandleCreated({ [WinUltix.PreFlightNative]::EnableDarkTitleBar(`$this.Handle) })

`$lblStatus = New-Object System.Windows.Forms.Label
`$lblStatus.Location = New-Object System.Drawing.Point(20, 12)
`$lblStatus.Size = New-Object System.Drawing.Size(320, 22)
`$lblStatusFont = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
`$lblStatus.Font = `$lblStatusFont
if (`$isEngaged) {
    `$lblStatus.Text = "STATUS: ENGAGED [EPP: `$eppDisp | ARMED]"
    `$lblStatus.ForeColor = [System.Drawing.Color]::LightGreen
} else {
    `$lblStatus.Text = "STATUS: RELEASED [EPP: `$eppDisp | STANDBY]"
    `$lblStatus.ForeColor = [System.Drawing.Color]::LightSkyBlue
}

`$chkAff = New-Object System.Windows.Forms.CheckBox
`$chkAff.Text = "$affString"
`$chkAff.Location = New-Object System.Drawing.Point(20, 42)
`$chkAff.Size = New-Object System.Drawing.Size(320, 25)
`$chkAff.Checked = $affState
`$chkAff.Enabled = $affState
`$chkAff.ForeColor = [System.Drawing.Color]::$affColor

`$chkCPPC = New-Object System.Windows.Forms.CheckBox
`$chkCPPC.Text = "Max CPPC (EPP 0%, Disable C-States)"
`$chkCPPC.Location = New-Object System.Drawing.Point(20, 72)
`$chkCPPC.Size = New-Object System.Drawing.Size(320, 25)
`$chkCPPC.Checked = `$true

`$btnEngage = New-Object System.Windows.Forms.Button
`$btnEngage.Text = "ENGAGE"
`$btnEngage.Location = New-Object System.Drawing.Point(20, 118)
`$btnEngage.Size = New-Object System.Drawing.Size(100, 32)
`$btnEngage.BackColor = [System.Drawing.Color]::FromArgb(255, 135, 50, 50)
`$btnEngage.FlatStyle = "Flat"
`$btnEngage.DialogResult = "Yes"

`$btnRelease = New-Object System.Windows.Forms.Button
`$btnRelease.Text = "RELEASE"
`$btnRelease.Location = New-Object System.Drawing.Point(128, 118)
`$btnRelease.Size = New-Object System.Drawing.Size(100, 32)
`$btnRelease.BackColor = [System.Drawing.Color]::FromArgb(255, 45, 85, 125)
`$btnRelease.FlatStyle = "Flat"
`$btnRelease.DialogResult = "No"

`$btnCancel = New-Object System.Windows.Forms.Button
`$btnCancel.Text = "Cancel"
`$btnCancel.Location = New-Object System.Drawing.Point(236, 118)
`$btnCancel.Size = New-Object System.Drawing.Size(100, 32)
`$btnCancel.BackColor = [System.Drawing.Color]::FromArgb(255, 55, 58, 64)
`$btnCancel.FlatStyle = "Flat"
`$btnCancel.DialogResult = "Cancel"

`$frm.Controls.AddRange(@(`$lblStatus, `$chkAff, `$chkCPPC, `$btnEngage, `$btnRelease, `$btnCancel))
`$frm.CancelButton = `$btnCancel
`$res    = [System.Windows.Forms.DialogResult]::Cancel
`$doAff  = `$false
`$doCppc = `$false
try {
    `$res    = `$frm.ShowDialog()
    `$doAff  = `$chkAff.Checked
    `$doCppc = `$chkCPPC.Checked
} finally {
    if (`$null -ne `$frm.Icon) { `$frm.Icon.Dispose() }
    `$frm.Dispose()
    if (`$null -ne `$lblStatusFont) { `$lblStatusFont.Dispose() }
    if (`$null -ne `$frmFont) { `$frmFont.Dispose() }
}

`$affErrors  = [System.Collections.Generic.List[string]]::new()
`$cppcErrors = [System.Collections.Generic.List[string]]::new()

if (`$res -eq "Yes") {
    if (`$doAff -and (Test-Path -LiteralPath `$c)) {
        (Get-ItemProperty -LiteralPath `$c).PSObject.Properties | Where-Object { `$_.Name -match '\.exe`$' } | ForEach-Object {
            `$n = `$_.Name -replace '\.exe`$',''
            foreach (`$proc in @(Get-Process -Name `$n -ErrorAction SilentlyContinue)) {
                `$procId = `$proc.Id
                try {
                    `$proc.ProcessorAffinity = [System.IntPtr]([int64]$maskInt64)
                    `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
                } catch {
                    `$errEntry = "`$n (PID `$procId): " + `$_.Exception.Message
                    `$affErrors.Add(`$errEntry)
                    Write-Warning "Affinity engage failed for `$errEntry"
                } finally {
                    `$proc.Dispose()
                }
            }
        }
    }

    if (`$doCppc) {
        `$failsafeArmed = `$false
        try {
            if (-not (Test-Path -LiteralPath `$p)) { New-Item -Path `$p -Force -ErrorAction Stop | Out-Null }
            `$e  = Get-Pcfg '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'
            `$d  = Get-Pcfg '4b92d758-5a24-4851-a470-815d78aee119'
            `$pr = Get-Pcfg '7b224883-b3cc-4d79-819f-8374152cbe7c'

            if (`$null -ne `$e -and `$null -ne `$d -and `$null -ne `$pr -and -not (`$e -eq 0 -and `$d -eq 100 -and `$pr -eq 100) -and -not (`$e -eq 0 -and `$d -eq 0 -and `$pr -eq 0)) {
                Set-ItemProperty -LiteralPath `$p -Name 'EPP' -Value `$e -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath `$p -Name 'Demote' -Value `$d -Type DWord -Force -ErrorAction Stop
                Set-ItemProperty -LiteralPath `$p -Name 'Promote' -Value `$pr -Type DWord -Force -ErrorAction Stop
            }

            `$tsCmd = '`$bp=''HKLM:\SOFTWARE\WinUltix\CPPC''; if(Test-Path -LiteralPath `$bp){ `$r=Get-ItemProperty -LiteralPath `$bp; if(`$null -ne `$r.EPP){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP}; if(`$null -ne `$r.Demote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote}; if(`$null -ne `$r.Promote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote}; powercfg.exe /setactive SCHEME_CURRENT }; Unregister-ScheduledTask -TaskName ''WinUltix_CPPC_Failsafe'' -Confirm:`$false -ErrorAction SilentlyContinue'
            `$tsAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ('-NoProfile -Command "' + `$tsCmd + '"') -ErrorAction Stop
            `$tsTriggers = @((New-ScheduledTaskTrigger -AtStartup -ErrorAction Stop), (New-ScheduledTaskTrigger -AtLogon -ErrorAction Stop))
            `$tsPrincipal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest -ErrorAction Stop
            Register-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Action `$tsAction -Trigger `$tsTriggers -Principal `$tsPrincipal -Force -ErrorAction Stop | Out-Null
            `$failsafeArmed = `$true
        } catch {
            `$cppcErrors.Add("Aborted Max CPPC engage because WinUltix_CPPC_Failsafe could not be armed: " + `$_.Exception.Message)
        }

        if (`$failsafeArmed) {
            `$pcfgRes = Invoke-PcfgApply -ValEpp 0 -ValDemote 100 -ValPromote 100
            if (`$pcfgRes.OkCount -lt `$pcfgRes.Total) {
                `$okCnt = `$pcfgRes.OkCount
                `$totCnt = `$pcfgRes.Total
                `$cppcErrors.Add("Max CPPC engage partially failed (`$okCnt/`$totCnt powercfg calls succeeded; Failsafe remains ARMED):")
                foreach (`$failLine in `$pcfgRes.Failures) { `$cppcErrors.Add(`$failLine) }
            }
        }
    }
} elseif (`$res -eq "No") {
    if (`$doAff) {
        `$lpCount = [Environment]::ProcessorCount
        `$fullMaskVal = if (`$lpCount -ge 64) { -1 } else { ([int64]1 -shl `$lpCount) - 1 }
        `$sys = [System.IntPtr]`$fullMaskVal
        if (Test-Path -LiteralPath `$c) {
            (Get-ItemProperty -LiteralPath `$c).PSObject.Properties | Where-Object { `$_.Name -match '\.exe`$' } | ForEach-Object {
                `$n = `$_.Name -replace '\.exe`$',''
                foreach (`$proc in @(Get-Process -Name `$n -ErrorAction SilentlyContinue)) {
                    `$procId = `$proc.Id
                    try {
                        `$proc.ProcessorAffinity = `$sys
                        `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal
                    } catch {
                        `$errEntry = "`$n (PID `$procId): " + `$_.Exception.Message
                        `$affErrors.Add(`$errEntry)
                        Write-Warning "Affinity release failed for `$errEntry"
                    } finally {
                        `$proc.Dispose()
                    }
                }
            }
        }
    }

    if (`$doCppc) {
        `$e = 50; `$d = 40; `$pr = 60
        if (Test-Path -LiteralPath `$p) {
            `$reg = Get-ItemProperty -LiteralPath `$p -ErrorAction SilentlyContinue
            if (`$null -ne `$reg.EPP -and `$null -ne `$reg.Demote -and `$null -ne `$reg.Promote) {
                if (`$reg.EPP -eq 0 -and `$reg.Demote -eq 0 -and `$reg.Promote -eq 0) {
                    try {
                        Remove-ItemProperty -LiteralPath `$p -Name 'EPP', 'Demote', 'Promote' -Force -ErrorAction Stop
                    } catch {
                        `$cppcErrors.Add("Failed to purge corrupt 0/0/0 CPPC backup values: " + `$_.Exception.Message)
                    }
                } else {
                    `$e = `$reg.EPP; `$d = `$reg.Demote; `$pr = `$reg.Promote
                }
            }
        }

        `$pcfgRes = Invoke-PcfgApply -ValEpp `$e -ValDemote `$d -ValPromote `$pr
        if (`$pcfgRes.OkCount -eq `$pcfgRes.Total) {
            `$existingFailsafe = Get-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -ErrorAction SilentlyContinue
            if (`$null -ne `$existingFailsafe) {
                try {
                    Unregister-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Confirm:`$false -ErrorAction Stop | Out-Null
                } catch {
                    `$cppcErrors.Add("CPPC restored (7/7), but failed to unregister WinUltix_CPPC_Failsafe: " + `$_.Exception.Message)
                }
            }
        } else {
            `$okCnt = `$pcfgRes.OkCount
            `$totCnt = `$pcfgRes.Total
            `$cppcErrors.Add("CPPC release incomplete (`$okCnt/`$totCnt powercfg calls succeeded) - WinUltix_CPPC_Failsafe kept ARMED:")
            foreach (`$failLine in `$pcfgRes.Failures) { `$cppcErrors.Add(`$failLine) }
        }
    }
}

if (`$cppcErrors.Count -gt 0 -or `$affErrors.Count -gt 0) {
    `$reportLines = [System.Collections.Generic.List[string]]::new()
    if (`$cppcErrors.Count -gt 0) {
        `$reportLines.Add("CPPC / Dead Man's Switch errors:")
        foreach (`$ce in `$cppcErrors) { `$reportLines.Add(" - `$ce") }
    }
    if (`$affErrors.Count -gt 0) {
        if (`$reportLines.Count -gt 0) { `$reportLines.Add("") }
        `$affErrCount = `$affErrors.Count
        `$reportLines.Add("Affinity Lasso warnings (`$affErrCount process(es)):")
        `$shown = 0
        foreach (`$ae in `$affErrors) {
            if (`$shown -ge 10) {
                `$remaining = `$affErrCount - `$shown
                `$reportLines.Add(" ... and `$remaining more.")
                break
            }
            `$reportLines.Add(" - `$ae")
            `$shown++
        }
    }
    `$msgIcon = if (`$cppcErrors.Count -gt 0) { [System.Windows.Forms.MessageBoxIcon]::Error } else { [System.Windows.Forms.MessageBoxIcon]::Warning }
    [void][System.Windows.Forms.MessageBox]::Show((`$reportLines -join [Environment]::NewLine), "WinUltix Pre-Flight Report", [System.Windows.Forms.MessageBoxButtons]::OK, `$msgIcon)
}
"@

    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        $lnkPath = "$desktop\WinUltix Pre-Flight Mode.lnk"
        [void](Invoke-UltixStep -Command "New-PreFlightShortcut '$lnkPath'" -Action {
            Set-Content -LiteralPath $ps1Path -Value $code -Encoding UTF8 -ErrorAction Stop
            $WshShell = $null
            $Shortcut = $null
            try {
                $WshShell = New-Object -ComObject WScript.Shell -ErrorAction Stop
                $Shortcut = $WshShell.CreateShortcut($lnkPath)
                $Shortcut.TargetPath = "powershell.exe"
                $Shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$ps1Path`""
                $Shortcut.WindowStyle = 7
                $Shortcut.IconLocation = if ($hasValidIco -and (Test-Path -LiteralPath $icoPath)) { "$icoPath, 0" } else { "shell32.dll, 137" }
                $Shortcut.Save()
            } finally {
                if ($null -ne $Shortcut) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($Shortcut) } catch {} }
                if ($null -ne $WshShell) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($WshShell) } catch {} }
            }
        } -SuccessOutput "Generated PreFlight.ps1 & Desktop shortcut ($($topo.Label))" -Module "Z7A_PreFlight")

        Write-GUI " -> Generated Pre-Flight shortcut on Desktop ($($topo.Label))."
        [void][System.Windows.Forms.MessageBox]::Show("Pre-Flight Shortcut generated on Desktop.", "Success", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    } catch {
        Write-GUI "    [!] Failed to generate Pre-Flight shortcut: $($_.Exception.Message)"
        [void][System.Windows.Forms.MessageBox]::Show("Failed to construct COM object or write file.`r`n`r`nError: $($_.Exception.Message)", "Shortcut Generation Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
    }
}
