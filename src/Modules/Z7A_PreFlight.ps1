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

    # Ensure local WinUltix.ico cache exists across all 3 launch modes (src\, standalone .exe, and irm | iex)
    if (-not (Test-Path -LiteralPath $icoPath)) {
        if (-not [string]::IsNullOrWhiteSpace($ScriptDir)) {
            $parentDir = Split-Path -Path $ScriptDir -Parent
            foreach ($cand in @((Join-Path $ScriptDir "assets\WinUltix.ico"), (Join-Path $parentDir "assets\WinUltix.ico"))) {
                if (Test-Path -LiteralPath $cand) {
                    Copy-Item -LiteralPath $cand -Destination $icoPath -Force -ErrorAction SilentlyContinue
                    break
                }
            }
        }
        # Fallback for standalone WinUltix.exe: persist embedded PE icon from memory to AppData cache
        if (-not (Test-Path -LiteralPath $icoPath)) {
            Initialize-WinUltixIcon
            if ($null -ne $global:UltixAppIcon) {
                try {
                    $fs = [System.IO.File]::Create($icoPath)
                    try { $global:UltixAppIcon.Save($fs) } finally { $fs.Dispose() }
                } catch { }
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
`$frm.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
`$icoFile = "`$env:LOCALAPPDATA\WinUltix\WinUltix.ico"
if (Test-Path -LiteralPath `$icoFile) {
    try { `$frm.Icon = New-Object System.Drawing.Icon(`$icoFile, 32, 32) } catch { }
}
`$frm.Add_HandleCreated({ [WinUltix.PreFlightNative]::EnableDarkTitleBar(`$this.Handle) })

`$lblStatus = New-Object System.Windows.Forms.Label
`$lblStatus.Location = New-Object System.Drawing.Point(20, 12)
`$lblStatus.Size = New-Object System.Drawing.Size(320, 22)
`$lblStatus.Font = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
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
`$res = `$frm.ShowDialog()
`$doAff  = `$chkAff.Checked
`$doCppc = `$chkCPPC.Checked
if (`$null -ne `$frm.Icon) { `$frm.Icon.Dispose() }
`$frm.Dispose()

if (`$res -eq "Yes") {
    if (`$doAff -and (Test-Path -LiteralPath `$c)) { 
        (Get-ItemProperty -LiteralPath `$c).PSObject.Properties | Where-Object { `$_.Name -match '\.exe`$' } | ForEach-Object { 
            `$n = `$_.Name -replace '\.exe`$',''
            foreach (`$proc in @(Get-Process -Name `$n -ErrorAction SilentlyContinue)) {
                try {
                    `$proc.ProcessorAffinity = [System.IntPtr]([int64]$maskInt64)
                    `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
                } catch {} finally {
                    `$proc.Dispose()
                }
            }
        } 
    }
    
    if (`$doCppc) {
        if (-not (Test-Path -LiteralPath `$p)) { New-Item -Path `$p -Force | Out-Null }
        `$e  = Get-Pcfg '36687f9e-e3a5-4dbf-b1dc-15eb381c6863'
        `$d  = Get-Pcfg '4b92d758-5a24-4851-a470-815d78aee119'
        `$pr = Get-Pcfg '7b224883-b3cc-4d79-819f-8374152cbe7c'
        
        if (`$null -ne `$e -and `$null -ne `$d -and `$null -ne `$pr -and -not (`$e -eq 0 -and `$d -eq 100 -and `$pr -eq 100) -and -not (`$e -eq 0 -and `$d -eq 0 -and `$pr -eq 0)) {
            Set-ItemProperty -LiteralPath `$p -Name 'EPP' -Value `$e -Type DWord -Force
            Set-ItemProperty -LiteralPath `$p -Name 'Demote' -Value `$d -Type DWord -Force
            Set-ItemProperty -LiteralPath `$p -Name 'Promote' -Value `$pr -Type DWord -Force
        }
        
        `$tsCmd = "`$bp='HKLM:\SOFTWARE\WinUltix\CPPC'; if(Test-Path -LiteralPath `$bp){ `$r=Get-ItemProperty -LiteralPath `$bp; if(`$null -ne `$r.EPP){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$r.EPP}; if(`$null -ne `$r.Demote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$r.Demote}; if(`$null -ne `$r.Promote){powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$r.Promote}; powercfg.exe /setactive SCHEME_CURRENT }; Unregister-ScheduledTask -TaskName 'WinUltix_CPPC_Failsafe' -Confirm:`$false -ErrorAction SilentlyContinue"
        `$tsAction = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -Command `"`$tsCmd`""
        `$tsTriggers = @((New-ScheduledTaskTrigger -AtStartup), (New-ScheduledTaskTrigger -AtLogon))
        `$tsPrincipal = New-ScheduledTaskPrincipal -UserId "NT AUTHORITY\SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Action `$tsAction -Trigger `$tsTriggers -Principal `$tsPrincipal -Force | Out-Null

        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 0; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 0
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 100; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 100
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c 100; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c 100; powercfg.exe /setactive SCHEME_CURRENT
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
                    try {
                        `$proc.ProcessorAffinity = `$sys
                        `$proc.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal
                    } catch {} finally {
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
                    Remove-ItemProperty -LiteralPath `$p -Name 'EPP', 'Demote', 'Promote' -Force -ErrorAction SilentlyContinue
                } else {
                    `$e = `$reg.EPP; `$d = `$reg.Demote; `$pr = `$reg.Promote
                }
            }
        }
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$e; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 36687f9e-e3a5-4dbf-b1dc-15eb381c6863 `$e
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$d; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 4b92d758-5a24-4851-a470-815d78aee119 `$d
        powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$pr; powercfg.exe /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR 7b224883-b3cc-4d79-819f-8374152cbe7c `$pr; powercfg.exe /setactive SCHEME_CURRENT
        
        Unregister-ScheduledTask -TaskName "WinUltix_CPPC_Failsafe" -Confirm:`$false -ErrorAction SilentlyContinue | Out-Null
    }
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
                $Shortcut.IconLocation = if (Test-Path -LiteralPath $icoPath) { "$icoPath, 0" } else { "shell32.dll, 137" }
                $Shortcut.Save()
            } finally {
                if ($null -ne $Shortcut) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($Shortcut) } catch {} }
                if ($null -ne $WshShell) { try { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($WshShell) } catch {} }
            }
        } -SuccessOutput "Generated PreFlight.ps1 & Desktop shortcut ($($topo.Label))" -Module "Z7_Hardware")

        Write-GUI " -> Generated Pre-Flight shortcut on Desktop ($($topo.Label))."
        [void][System.Windows.Forms.MessageBox]::Show("Pre-Flight Shortcut generated on Desktop.", "Success", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
    } catch {
        Write-GUI "    [!] Failed to generate Pre-Flight shortcut: $($_.Exception.Message)"
        [void][System.Windows.Forms.MessageBox]::Show("Failed to construct COM object or write file.`r`n`r`nError: $($_.Exception.Message)", "Shortcut Generation Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
    }
}
