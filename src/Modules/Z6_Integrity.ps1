# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# Z6_INTEGRITY.PS1 - SYSTEM INTEGRITY MODULE
# Z6_Integrity: System First-Aid & OS repair (ChkDisk + DISM + SFC with fast health audit, WinSxS ResetBase compression, WMI repository salvage, Windows Update & CryptSvc reset, Network Stack refresh, Print Spooler First-Aid, and Icon Cache rebuild).
# ==========================================

# ------------------------------------------
# Z6: UI CONFIRMATION HELPER
# ------------------------------------------
function Confirm-Z6Operation {
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [Parameter(Mandatory=$true)][string]$Message,
        [System.Windows.Forms.MessageBoxIcon]$Icon = [System.Windows.Forms.MessageBoxIcon]::Question
    )
    $ans = if ($null -ne $global:form -and -not $global:form.IsDisposed -and -not $global:form.InvokeRequired) {
        [System.Windows.Forms.MessageBox]::Show($global:form, $Message, "WinUltix - $Title", [System.Windows.Forms.MessageBoxButtons]::YesNo, $Icon)
    } else {
        [System.Windows.Forms.MessageBox]::Show($Message, "WinUltix - $Title", [System.Windows.Forms.MessageBoxButtons]::YesNo, $Icon)
    }
    return ($ans -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Unlock-UltixProtectedDoSvc {
    param(
        [int]$TargetStart = 2,
        [switch]$ForceTargetStart,
        [switch]$StartService,
        [string]$Module = "Z6_Integrity"
    )
    $sPath = "HKLM:\SYSTEM\CurrentControlSet\Services\dosvc"
    if (-not (Test-Path -LiteralPath $sPath)) { return $false }

    $curSt     = (Get-ItemProperty -LiteralPath $sPath -Name "Start" -ErrorAction SilentlyContinue).Start
    $wasLocked = ($curSt -eq 4)
    $resolved  = if ($null -eq $curSt -or $wasLocked -or $ForceTargetStart.IsPresent) { $TargetStart } else { [int]$curSt }

    Set-ProtectedServiceStart -ServiceName "dosvc" -StartValue $resolved -StartService:$StartService -Module $Module

    if ($wasLocked) {
        Set-UltixRebootRequired -Reason "Services (TI)"
        Write-GUI "    [*] Unlocked TI-protected DoSvc from Start=4 -> $resolved (Reboot recommended to finalize SCM state)."
    }
    return $wasLocked
}

# ------------------------------------------
# Z6: ASYNC EXTERNAL CONSOLE HELPER (REAL EXIT CODE LATCH)
# ------------------------------------------
function Start-ExternalConsoleAsync {
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [Parameter(Mandatory=$true)][string]$CommandChain,
        [AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [switch]$UnlockTrustedInstaller
    )

    $validControls = @($ControlsToDisable | Where-Object { $null -ne $_ })
    Write-GUI " -> Launching external maintenance console: $Title..."
    Update-Progress 20

    Invoke-AsyncTask -ControlsToDisable $validControls -ScriptBlock {
        param($CmdTitle, $CmdChain, $NeedUnlockTI)
        if ($NeedUnlockTI) {
            [void](Unlock-UltixTrustedInstaller -Module "Z6_Integrity")
        }
        # /v:on enables delayed expansion (!ERRORLEVEL! / !WUX_ERR! / !WUX_REBOOT!)
        # Separates 3010 (REBOOT_REQUIRED) from hard errors so neither masks the other
        $cbsRebootKey      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
        $hadRebootBefore   = Test-Path -LiteralPath $cbsRebootKey
        $safeTitle         = $CmdTitle -replace '["&|<>^]', ''
        $fullArgs          = "/v:on /c `"title $safeTitle & color 0A & set WUX_ERR=0 & set WUX_REBOOT=0 & $CmdChain & if !WUX_ERR! EQU 0 (if !WUX_REBOOT! EQU 1 (set WUX_ERR=3010) else (if !ERRORLEVEL! NEQ 0 set WUX_ERR=!ERRORLEVEL!)) & echo. & if !WUX_REBOOT! EQU 1 (echo [!] Servicing flagged Reboot Required [3010].) & echo Operation finished (Exit Code: !WUX_ERR!). Press any key to close... & pause >nul & exit /b !WUX_ERR!`""

        Write-UltixExpertCommand -CommandText "cmd.exe $fullArgs" -Module "Z6_Integrity"
        $exitCode = -1
        $proc = Start-Process -FilePath "cmd.exe" -ArgumentList $fullArgs -PassThru -ErrorAction Stop
        try {
            $proc.WaitForExit()
            $exitCode = $proc.ExitCode
        } finally {
            $proc.Dispose()
        }
        $rebootLatched = ($exitCode -eq 3010) -or (-not $hadRebootBefore -and (Test-Path -LiteralPath $cbsRebootKey))
        Write-UltixExpertResult -OutputText "External maintenance console [$CmdTitle] closed (RebootPending=$rebootLatched)" -ExitCode $exitCode -Module "Z6_Integrity"

        return [PSCustomObject]@{
            UltixExtConsoleResult = $true
            Title                 = $CmdTitle
            ExitCode              = $exitCode
            RebootRequired        = $rebootLatched
        }
    } -Arguments @($Title, $CommandChain, $UnlockTrustedInstaller.IsPresent) -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $res = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixExtConsoleResult").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $res) {
            if ($res.RebootRequired) {
                Set-UltixRebootRequired -Reason "Servicing/DISM"
            }
            $code = [int]$res.ExitCode
            if ($code -eq 0) {
                Write-GUI " -> [$($res.Title)] completed successfully (Exit Code: 0).`n"
            } elseif ($code -eq 3010) {
                Write-GUI " -> [$($res.Title)] completed (Exit Code: 3010 - Reboot Required to finalize changes).`n"
            } else {
                $hexCode = "0x{0:X8}" -f $code
                $rbNote  = if ($res.RebootRequired) { " | Reboot Required flag was also latched by CBS/DISM." } else { "" }
                Write-GUI " -> [!] [$($res.Title)] finished with non-zero Exit Code: $code ($hexCode).$rbNote`n"
            }
        }
    }.GetNewClosure())
}

# ------------------------------------------
# Z6: SYSTEM INTEGRITY ENGINE (REAL-TIME $ULTIXSYNC WORKERS)
# ------------------------------------------
function Get-WinSxSState {
    if ($null -ne $UltixSync) { $UltixSync.Progress = 5 }

    Unlock-UltixTrustedInstaller -Module "Z6_Integrity"

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = "dism.exe"
    $psi.Arguments              = "/Online /Cleanup-Image /AnalyzeComponentStore /English"
    $psi.UseShellExecute        = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.RedirectStandardInput  = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow         = $true

    $sbOutput       = [System.Text.StringBuilder]::new()
    $dismStderr     = ""
    $exitCode       = -1
    $proc           = $null
    $stderrTask     = $null
    $loggedFinalize = $false
    $hasTableEnd    = $false
    $launchError    = ""

    Write-UltixExpertCommand -CommandText "dism.exe /Online /Cleanup-Image /AnalyzeComponentStore /English" -Module "Z6_Integrity"

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -ne $proc) {
            try {
                $proc.StandardInput.Close()
            } catch {
                # Stdin pipe may already be closed if dism.exe exited immediately
                $null = $_
            }
            $stderrTask = $proc.StandardError.ReadToEndAsync()

            $charBuf  = New-Object char[] 1024
            $readTask = $proc.StandardOutput.ReadAsync($charBuf, 0, $charBuf.Length)
            $idleTicksAfterTable = 0

            while ($true) {
                if ($readTask.Wait(250)) {
                    $charsRead = $readTask.Result
                    if ($charsRead -le 0) { break }

                    $chunk = [string]::new($charBuf, 0, $charsRead)
                    [void]$sbOutput.Append($chunk)

                    $pctMatches = [regex]::Matches($chunk, '(\d{1,3})\.\d+%')
                    if ($pctMatches.Count -gt 0) {
                        $lastPct = [int]$pctMatches[$pctMatches.Count - 1].Groups[1].Value
                        if ($null -ne $UltixSync) {
                            $UltixSync.Progress = [math]::Max(5, [math]::Min(99, $lastPct))
                            if ($lastPct -ge 100 -and -not $loggedFinalize) {
                                $loggedFinalize = $true
                                $UltixSync.Logs.Enqueue("  [*] 100% scan reached - waiting for CBS (TiWorker) to finalize WinSxS size table...")
                            }
                        }
                    }

                    $readTask = $proc.StandardOutput.ReadAsync($charBuf, 0, $charBuf.Length)
                    $idleTicksAfterTable = 0
                } else {
                    $curText = $sbOutput.ToString()
                    # Locale-independent table completion check: 2 colon-separated lines after the YYYY-MM-DD HH:MM:SS timestamp
                    $hasTableEnd = (
                        $curText -match '(?s)\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}.*?:\s*\d+\s*\r?\n[^\r\n:]+:\s*\S+' -or
                        $curText -match '(?im)Recommended.*?:\s*\S+'
                    )

                    if ($proc.HasExited) {
                        $idleTicksAfterTable++
                        if ($idleTicksAfterTable -ge 2) { break }
                    } elseif ($hasTableEnd) {
                        $idleTicksAfterTable++
                        # Break if DismHost.exe / TiWorker.exe holds an inherited stdout pipe handle after table completion
                        if ($idleTicksAfterTable -ge 6) { break }
                    }
                }
            }

            [void]$proc.WaitForExit(3000)
            if ($proc.HasExited) {
                $exitCode = $proc.ExitCode
            } elseif ($hasTableEnd) {
                $exitCode = 0
            } else {
                $exitCode = -1
            }

            if ($null -ne $stderrTask -and $stderrTask.Wait(1000)) {
                $dismStderr = ($stderrTask.Result -replace '\x00', '').Trim()
            }
        }
    } catch {
        $launchError = $_.Exception.Message
        if ($null -ne $UltixSync) {
            $UltixSync.Logs.Enqueue(" [!] DISM component store analysis failed: $launchError")
        }
    } finally {
        if ($null -ne $proc) { $proc.Dispose() }
    }

    if ($null -ne $UltixSync) { $UltixSync.Progress = 100 }
    $dismOutput = $sbOutput.ToString()

    $errorMessage = ""
    if ($exitCode -ne 0) {
        if (-not [string]::IsNullOrWhiteSpace($dismStderr)) {
            $errorMessage = ($dismStderr -replace '\s+', ' ').Trim()
        } elseif ($dismOutput -match '(?im)(Error:\s*[^\r\n]+(?:\r?\n[^\r\n]+)?)') {
            $errorMessage = ($matches[1] -replace '\s+', ' ').Trim()
        } elseif (-not [string]::IsNullOrWhiteSpace($launchError)) {
            $errorMessage = $launchError
        } else {
            $errorMessage = ($dismOutput -replace '\s+', ' ').Trim()
        }
        if ($errorMessage.Length -gt 220) { $errorMessage = $errorMessage.Substring(0, 217) + "..." }
    }

    # 100% locale-independent positional extraction: in DISM AnalyzeComponentStore table,
    # the 2nd colon-separated size entry (Bytes/KB/MB/GB/TB) is always Actual Size of Component Store
    $sizeMatches = @([regex]::Matches($dismOutput, '(?im):\s*([\d\.,]+\s*(?:[TGMK]B|Bytes))\b'))
    $actualSize  = if ($exitCode -ne 0) {
        "Unavailable (DISM Error)"
    } elseif ($sizeMatches.Count -ge 2) {
        $sizeMatches[1].Groups[1].Value.Trim()
    } elseif ($sizeMatches.Count -eq 1) {
        $sizeMatches[0].Groups[1].Value.Trim()
    } else {
        "Unknown"
    }

    # Extract integer count of Reclaimable Packages (line immediately following YYYY-MM-DD HH:MM:SS timestamp)
    $reclaimableCount = 0
    if ($exitCode -eq 0 -and $dismOutput -match '(?s)\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\s*\r?\n[^\r\n:]+:\s*(\d+)\b') {
        $reclaimableCount = [int]$matches[1]
    }
    $recommended = ($exitCode -eq 0) -and (
        $reclaimableCount -gt 0 -or
        ($dismOutput -match "(?im)Recommended.*?:\s*(Yes|True|1)\b")
    )

    $rebootPending = Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
    if ($exitCode -eq 0) {
        Write-UltixExpertResult -OutputText "Actual Size: $actualSize | Reclaimable Packages: $reclaimableCount | Cleanup Recommended: $recommended" -ExitCode 0 -Module "Z6_Integrity"
    } else {
        Write-UltixExpertResult -OutputText "DISM AnalyzeComponentStore failed: $errorMessage" -ExitCode $exitCode -Module "Z6_Integrity"
    }

    return [PSCustomObject]@{
        UIDisplayName = "WinSxS Payload (Actual Size: $actualSize)"
        IsDetected    = $recommended
        ActionData    = $actualSize
        RebootPending = $rebootPending
        ExitCode      = $exitCode
        ErrorMessage  = $errorMessage
    }
}

function Optimize-WinSXS {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    $rebootPending = Test-Path -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"
    $msg = "This operation runs 'DISM /StartComponentCleanup /ResetBase' in an external console:`n`n" +
           "  - Permanently deletes superseded Windows Update backup layers (cannot be uninstalled afterward).`n" +
           "  - Causes heavy disk/CPU I/O and typically takes 5 to 20 minutes.`n"
    if ($rebootPending) {
        $msg += "`n[!] WARNING: A pending CBS servicing reboot was detected. Running /ResetBase before rebooting may fail with error 0x800f0806.`n"
    }
    $msg += "`nDo you want to proceed?"

    if (-not (Confirm-Z6Operation -Title "WinSxS ResetBase" -Message $msg -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning))) {
        Write-GUI " -> WinSxS ResetBase cancelled by user.`n"
        return
    }

    $cmd = "echo Aggressive WinSxS compression in progress [ResetBase]... & dism /online /cleanup-image /startcomponentcleanup /resetbase & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 set WUX_ERR=!STEP_EC!)"
    Start-ExternalConsoleAsync -Title "WinUltix - WinSxS ResetBase" -CommandChain $cmd -ControlsToDisable $ControlsToDisable -UnlockTrustedInstaller
}

function Invoke-SystemHealthAudit {
    param([AllowEmptyCollection()][System.Windows.Forms.Control[]]$ControlsToDisable = @())

    Write-GUI "--- AUDIT: OS Image, CBS & NTFS Volume Health (Background Thread) ---"
    Update-Progress 15

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
        $UltixSync.Progress = 35
        $dismExit = Invoke-UltixExe -FilePath "dism.exe" -Arguments @("/Online", "/Cleanup-Image", "/CheckHealth", "/English") -Module "Z6_Integrity"

        # 100% locale-independent CBS corruption registry markers + DISM exit code
        $cbsKey     = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing"
        $cbsProps   = Get-ItemProperty -LiteralPath $cbsKey -Name "CorruptionFlags", "StoreCorrupt", "UnavailableRepairCount" -ErrorAction SilentlyContinue
        $hasRegCorr = ($null -ne $cbsProps) -and (
            ($null -ne $cbsProps.CorruptionFlags -and $cbsProps.CorruptionFlags -ne 0) -or
            ($null -ne $cbsProps.StoreCorrupt -and $cbsProps.StoreCorrupt -ne 0) -or
            ($null -ne $cbsProps.UnavailableRepairCount -and $cbsProps.UnavailableRepairCount -gt 0)
        )
        $isHealthy = ($dismExit -eq 0 -and -not $hasRegCorr)

        # Zero-WMI, 100% locale-independent NTFS Dirty Bit verification via kernel32!DeviceIoControl (FSCTL_IS_VOLUME_DIRTY)
        $UltixSync.Progress = 70
        $sysDrive  = $env:SystemDrive.TrimEnd('\')
        $dirtyCode = -1
        try {
            $dirtyCode = Invoke-UltixStep -Command "[WinUltix.NativeMethods]::IsVolumeDirty('$sysDrive') (FSCTL_IS_VOLUME_DIRTY)" -Action {
                $dc = [WinUltix.NativeMethods]::IsVolumeDirty($sysDrive)
                if ($dc -lt 0) {
                    throw "CreateFileW/DeviceIoControl failed (returned -1)"
                }
                return $dc
            } -Module "Z6_Integrity"
        } catch {
            $dirtyCode = -1
        }
        $isDirty = ($dirtyCode -eq 1)

        $UltixSync.Progress = 90
        $cbsReboot = Test-Path -LiteralPath "$cbsKey\RebootPending"
        $sfcPend   = Test-Path -LiteralPath "$cbsKey\PackagesPending"

        $UltixSync.Progress = 100
        return [PSCustomObject]@{
            UltixHealthAuditResult = $true
            ImageHealthy           = $isHealthy
            DismExitCode           = [int]$dismExit
            NtfsDirty              = $isDirty
            NtfsDirtyCode          = [int]$dirtyCode
            DriveName              = $sysDrive
            CbsReboot              = $cbsReboot
            SfcPending             = $sfcPend
        }
    } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $res = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixHealthAuditResult").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $res) {
            if ($res.ImageHealthy) {
                Write-GUI "  [OK] DISM CheckHealth: No component store corruption detected (CBS Store Clean)."
            } else {
                $dHex = "0x{0:X8}" -f ([int]$res.DismExitCode)
                Write-GUI "  [!] WARNING: DISM/CBS flagged store corruption or query error (DISM Exit: $($res.DismExitCode) / $dHex)! Run 'Scan System' repair."
            }

            if ($res.NtfsDirtyCode -eq 0) {
                Write-GUI "  [OK] NTFS Volume ($($res.DriveName)): Clean (VolumeDirty = False)."
            } elseif ($res.NtfsDirtyCode -eq 1) {
                Write-GUI "  [!] WARNING: NTFS Volume ($($res.DriveName)) has Dirty Bit set! Run 'Scan System' repair."
            } else {
                Write-GUI "  [!] Could not query NTFS dirty bit on $($res.DriveName) (FSCTL_IS_VOLUME_DIRTY returned -1)."
            }

            if ($res.CbsReboot -or $res.SfcPending) {
                Write-GUI "  [!] CBS Servicing Status: Pending reboot / package repair detected.`n"
            } else {
                Write-GUI "  [OK] CBS Servicing Queue: Clean (Zero pending repairs).`n"
            }
        }
    }.GetNewClosure())
}

function Repair-SystemIntegrity {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    $sysDrive = $env:SystemDrive.TrimEnd('\')
    $msg = "This operation will open an external maintenance console and execute:`n`n" +
           "  1. Online CheckDisk Scan (chkdsk $sysDrive /scan)`n" +
           "  2. DISM Image Repair (DISM /Online /Cleanup-Image /RestoreHealth)`n" +
           "  3. System File Checker (sfc /scannow)`n`n" +
           "Full verification typically takes 5 to 15 minutes. Do you want to proceed?"
    if (-not (Confirm-Z6Operation -Title "System Integrity Repair" -Message $msg)) {
        Write-GUI " -> System Integrity Repair cancelled by user.`n"
        return
    }

    $cmd = "echo [1/3] Running Online CheckDisk Scan... & chkdsk $sysDrive /scan & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 1 [ChkDisk] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!)) & echo. & echo [2/3] Running DISM RestoreHealth... & dism /online /cleanup-image /restorehealth & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 2 [DISM] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!)) & echo. & echo [3/3] Running SFC Scan... & sfc /scannow & set STEP_EC=!ERRORLEVEL! & if !STEP_EC! EQU 3010 (set WUX_REBOOT=1) else (if !STEP_EC! NEQ 0 (echo [!] Step 3 [SFC] failed with Exit Code !STEP_EC! & if !WUX_ERR! EQU 0 set WUX_ERR=!STEP_EC!))"
    Start-ExternalConsoleAsync -Title "WinUltix - System Integrity Repair" -CommandChain $cmd -ControlsToDisable $ControlsToDisable -UnlockTrustedInstaller
}

function Clear-NetworkStack {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    $msg = "This operation will flush DNS/ARP caches, reset WinHTTP proxy, reset the Winsock catalog, and reset the TCP/IPv4 & IPv6 stack.`n`n" +
           "  - Active downloads, VPN tunnels, and remote sessions may drop immediately.`n" +
           "  - A system reboot is recommended afterward to finalize Winsock changes.`n`n" +
           "Do you want to proceed?"
    if (-not (Confirm-Z6Operation -Title "Refresh Network Stack" -Message $msg -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning))) {
        Write-GUI " -> Network Stack refresh cancelled by user.`n"
        return
    }

    Write-GUI " -> Initiating Full Network Stack Refresh (Background Thread)..."
    Update-Progress 10

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        try {
            $failedSteps     = [System.Collections.Generic.List[string]]::new()
            $rebootTriggered = $false

            $UltixSync.Progress = 25
            $UltixSync.Logs.Enqueue(" -> [1/4] Flushing DNS Resolver Cache (ipconfig /flushdns)...")
            $ecDns = Invoke-UltixExe -FilePath "ipconfig.exe" -Arguments @("/flushdns") -Module "Z6_Integrity"
            if ($ecDns -ne 0) {
                $failedSteps.Add("ipconfig /flushdns (Exit $ecDns)")
                $UltixSync.Logs.Enqueue("    [!] ipconfig /flushdns failed (Exit Code: $ecDns).")
            }

            $UltixSync.Progress = 50
            $UltixSync.Logs.Enqueue(" -> [2/4] Clearing ARP routing tables & resetting WinHTTP proxy...")
            $ecArp = Invoke-UltixExe -FilePath "arp.exe" -Arguments @("-d", "*") -Module "Z6_Integrity"
            if ($ecArp -ne 0) {
                $failedSteps.Add("arp -d * (Exit $ecArp)")
                $UltixSync.Logs.Enqueue("    [!] arp -d * returned non-zero Exit Code: $ecArp.")
            }

            $ecProxy = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winhttp", "reset", "proxy") -Module "Z6_Integrity"
            if ($ecProxy -ne 0) {
                $failedSteps.Add("netsh winhttp reset proxy (Exit $ecProxy)")
                $UltixSync.Logs.Enqueue("    [!] netsh winhttp reset proxy failed (Exit Code: $ecProxy).")
            }

            $UltixSync.Progress = 75
            $UltixSync.Logs.Enqueue(" -> [3/4] Resetting Winsock Catalog (netsh winsock reset)...")
            $ecWinsock = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winsock", "reset") -Module "Z6_Integrity"
            if ($ecWinsock -eq 0) {
                Set-UltixRebootRequired -Reason "Winsock"
                $rebootTriggered = $true
            } else {
                $failedSteps.Add("netsh winsock reset (Exit $ecWinsock)")
                $UltixSync.Logs.Enqueue("    [!] netsh winsock reset failed (Exit Code: $ecWinsock).")
            }

            $UltixSync.Progress = 95
            $UltixSync.Logs.Enqueue(" -> [4/4] Resetting TCP/IPv4 & IPv6 Stack (netsh int ip/ipv6 reset)...")
            $ecIp4 = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("int", "ip", "reset") -Module "Z6_Integrity"
            if ($ecIp4 -ne 0) {
                $failedSteps.Add("netsh int ip reset (Exit $ecIp4)")
                $UltixSync.Logs.Enqueue("    [!] netsh int ip reset failed (Exit Code: $ecIp4).")
            }

            $ecIp6 = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("int", "ipv6", "reset") -Module "Z6_Integrity"
            if ($ecIp6 -ne 0) {
                $failedSteps.Add("netsh int ipv6 reset (Exit $ecIp6)")
                $UltixSync.Logs.Enqueue("    [!] netsh int ipv6 reset failed (Exit Code: $ecIp6).")
            }

            if (-not $rebootTriggered -and ($ecIp4 -eq 0 -or $ecIp6 -eq 0)) {
                Set-UltixRebootRequired -Reason "TCP/IP Stack"
                $rebootTriggered = $true
            }

            $UltixSync.Progress = 100
            if ($failedSteps.Count -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [OK] Network stack refreshed (6/6 commands succeeded; reboot recommended to finalize Winsock/TCP-IP reset).")
            } elseif ($failedSteps.Count -lt 6) {
                $rbNote = if ($rebootTriggered) { " Reboot recommended to finalize succeeded stack resets." } else { "" }
                $UltixSync.Logs.Enqueue(" -> [!] Network stack refresh completed with $($failedSteps.Count)/6 error(s): $($failedSteps -join ', ').$rbNote")
            } else {
                $UltixSync.Logs.Enqueue(" -> [ERROR] Network stack refresh failed (all 6 commands returned non-zero exit codes).")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] Network stack refresh failed: $($_.Exception.Message)")
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Repair-PrintSubsystem {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    Write-GUI " -> Initiating Print Subsystem First-Aid (Background Thread)..."
    Update-Progress 10

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        try {
            $errCount = 0
            $UltixSync.Progress = 20

            # Auto-heal if Spooler was disabled (Start=4) by Gaming Heavy Service Profile
            $spoolReg = "HKLM:\SYSTEM\CurrentControlSet\Services\Spooler"
            $curStart = (Get-ItemProperty -LiteralPath $spoolReg -Name "Start" -ErrorAction SilentlyContinue).Start
            if ($curStart -eq 4) {
                Unlock-UltixTrustedInstaller -Module "Z6_Integrity"
                Set-ProtectedServiceStart -ServiceName "Spooler" -StartValue 2 -Module "Z6_Integrity"
                $UltixSync.Logs.Enqueue(" -> Re-enabled Print Spooler service (Was locked to Disabled by Gaming Profile).")
            }

            $spoolStopped = Stop-UltixService -ServiceName "Spooler" -Module "Z6_Integrity" -PassThru
            $spoolKill    = Stop-UltixProcess -Name "spoolsv" -Module "Z6_Integrity" -PassThru
            if (-not $spoolStopped -and -not $spoolKill.AllTerminated) {
                $errCount++
                $UltixSync.Logs.Enqueue(" -> [!] Print Spooler / spoolsv.exe could not be fully stopped (queue files may remain locked).")
            } elseif ($spoolKill.Killed -gt 0) {
                $UltixSync.Logs.Enqueue(" -> Terminated $($spoolKill.Killed) locked spoolsv.exe process(es).")
            } else {
                $UltixSync.Logs.Enqueue(" -> Stopped Print Spooler service.")
            }

            Start-Sleep -Milliseconds 800
            $UltixSync.Progress = 50

            $spoolPath = "$env:windir\System32\spool\PRINTERS"
            if (Test-Path -LiteralPath $spoolPath) {
                $queueState = @{ Purged = 0; Locked = [System.Collections.Generic.List[string]]::new() }
                try {
                    [void](Invoke-UltixStep -Command "Remove-Item '$spoolPath\*.SHD,*.SPL,*.TMP' -Force" -Action {
                        foreach ($f in @(Get-ChildItem -Path "$spoolPath\*" -Include "*.SHD", "*.SPL", "*.TMP" -File -Force -ErrorAction SilentlyContinue)) {
                            try {
                                $f.Attributes = 'Normal'
                                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                                $queueState.Purged++
                            } catch {
                                $queueState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
                            }
                        }
                        if ($queueState.Locked.Count -gt 0) {
                            throw "Purged $($queueState.Purged) file(s), but $($queueState.Locked.Count) locked: $(($queueState.Locked | Select-Object -First 4) -join '; ')"
                        }
                        return "Purged $($queueState.Purged) orphaned print queue file(s)"
                    } -SuccessOutput "Purged orphaned print queue files" -Module "Z6_Integrity")
                    $UltixSync.Logs.Enqueue(" -> Purged $($queueState.Purged) orphaned .SHD/.SPL/.TMP print queue file(s).")
                } catch {
                    $errCount++
                    $UltixSync.Logs.Enqueue(" -> [!] Print queue cleanup partial/failed: $($_.Exception.Message)")
                }
            }

            $UltixSync.Progress = 80
            $printWorkflow = @(Get-Service -Name "PrintWorkflowUserSvc_*" -ErrorAction SilentlyContinue)
            if ($printWorkflow.Count -gt 0) {
                $wfNames = [System.Collections.Generic.List[string]]::new()
                try {
                    foreach ($wfSvc in $printWorkflow) {
                        if ($null -ne $wfSvc -and $wfSvc.Status -ne 'Stopped') { $wfNames.Add($wfSvc.Name) }
                    }
                } finally {
                    foreach ($wfSvc in $printWorkflow) {
                        if ($null -ne $wfSvc) { $wfSvc.Dispose() }
                    }
                }

                if ($wfNames.Count -gt 0) {
                    $wfStopped = Stop-UltixService -ServiceName "PrintWorkflowUserSvc" -IncludePerUserInstances -Module "Z6_Integrity" -PassThru
                    if (-not $wfStopped) {
                        $errCount++
                        $UltixSync.Logs.Enqueue("    [!] One or more PrintWorkflowUserSvc instances could not be stopped cleanly.")
                    }

                    $wfStarted = 0
                    foreach ($wfName in $wfNames) {
                        try {
                            [void](Invoke-UltixStep -Command "Start-Service -Name '$wfName'" -Action {
                                Start-Service -Name $wfName -WarningAction SilentlyContinue -ErrorAction Stop
                            } -SuccessOutput "Started $wfName" -Module "Z6_Integrity")
                            $wfStarted++
                        } catch {
                            $errCount++
                            $UltixSync.Logs.Enqueue("    [!] Failed to restart ${wfName}: $($_.Exception.Message)")
                        }
                    }
                    if ($wfStarted -eq $wfNames.Count) {
                        $UltixSync.Logs.Enqueue(" -> Restarted $wfStarted active PrintWorkflowUserSvc instance(s).")
                    } else {
                        $UltixSync.Logs.Enqueue(" -> [!] Restarted $wfStarted/$($wfNames.Count) active PrintWorkflowUserSvc instance(s).")
                    }
                }
            }

            [void](Invoke-UltixStep -Command "Start-Service -Name 'Spooler'" -Action {
                Start-Service -Name "Spooler" -WarningAction SilentlyContinue -ErrorAction Stop
            } -SuccessOutput "Print Spooler service started" -Module "Z6_Integrity")
            $UltixSync.Progress = 100
            if ($errCount -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [OK] Print Spooler service is back online.")
            } else {
                $UltixSync.Logs.Enqueue(" -> [!] Print Spooler is back online, but $errCount warning(s)/error(s) occurred during reset (see log above).")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] Failed to reset print subsystem: $($_.Exception.Message)")
            try {
                [void](Invoke-UltixStep -Command "Start-Service -Name 'Spooler' (Recovery)" -Action {
                    Start-Service -Name "Spooler" -WarningAction SilentlyContinue -ErrorAction Stop
                } -SuccessOutput "Recovered Print Spooler service" -Module "Z6_Integrity")
            } catch {
                $UltixSync.Logs.Enqueue(" [!] Spooler recovery start also failed: $($_.Exception.Message)")
            }
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Repair-WindowsUpdateSubsystem {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    $msg = "This operation will stop Windows Update / BITS / CryptSvc services, purge pending BITS queues (qmgr*.dat), clear Catroot2 & SoftwareDistribution\DataStore (update history), and re-register 21 core COM DLLs.`n`n" +
           "Do you want to proceed?"
    if (-not (Confirm-Z6Operation -Title "Reset Windows Update & CryptSvc" -Message $msg)) {
        Write-GUI " -> Windows Update subsystem reset cancelled by user.`n"
        return
    }

    Write-GUI " -> Initiating Windows Update & Cryptographic First-Aid (Background Thread)..."
    Update-Progress 5

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $wuServices    = @("dosvc", "bits", "wuauserv", "cryptSvc", "msiserver")
        $unstoppedSvcs = [System.Collections.Generic.List[string]]::new()
        $regFailList   = [System.Collections.Generic.List[string]]::new()
        $stageErrors   = 0

        try {
            Unlock-UltixTrustedInstaller -Module "Z6_Integrity"

            # Stage 1: Stop WU, BITS, Cryptographic & MSI services via unified SCM stopper
            $UltixSync.Progress = 15
            $UltixSync.Logs.Enqueue(" -> [1/5] Stopping wuauserv, cryptSvc, bits, dosvc, and msiserver...")
            foreach ($svc in $wuServices) {
                $stopped = Stop-UltixService -ServiceName $svc -Module "Z6_Integrity" -PassThru
                if (-not $stopped) {
                    $unstoppedSvcs.Add($svc)
                    $UltixSync.Logs.Enqueue("    [!] Service '$svc' did not reach Stopped state (cache files may remain locked).")
                }
            }
            Start-Sleep -Milliseconds 500

            # Stage 2: Purge corrupted BITS queue files (qmgr*.dat)
            $UltixSync.Progress = 35
            $bitsPaths = @(
                "$env:ProgramData\Microsoft\Network\Downloader",
                "$env:ALLUSERSPROFILE\Application Data\Microsoft\Network\Downloader"
            ) | Select-Object -Unique

            $qmgrState = @{ Purged = 0; Locked = [System.Collections.Generic.List[string]]::new() }
            try {
                [void](Invoke-UltixStep -Command "Remove-Item '$env:ProgramData\Microsoft\Network\Downloader\qmgr*' -Force" -Action {
                    foreach ($bPath in $bitsPaths) {
                        if (Test-Path -LiteralPath $bPath) {
                            foreach ($f in @(Get-ChildItem -Path "$bPath\qmgr*" -File -Force -ErrorAction SilentlyContinue)) {
                                try {
                                    $f.Attributes = 'Normal'
                                    Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                                    $qmgrState.Purged++
                                } catch {
                                    $qmgrState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
                                }
                            }
                        }
                    }
                    if ($qmgrState.Locked.Count -gt 0) {
                        throw "Purged $($qmgrState.Purged) file(s), but $($qmgrState.Locked.Count) locked: $(($qmgrState.Locked | Select-Object -First 4) -join '; ')"
                    }
                    return "Purged $($qmgrState.Purged) BITS transfer queue file(s)"
                } -SuccessOutput "Purged BITS transfer queue files" -Module "Z6_Integrity")
                $UltixSync.Logs.Enqueue(" -> [2/5] Purged $($qmgrState.Purged) corrupted BITS transfer queue file(s) (qmgr*.dat).")
            } catch {
                $stageErrors++
                $UltixSync.Logs.Enqueue(" -> [2/5] [!] BITS queue cleanup partial/failed: $($_.Exception.Message)")
            }

            # Stage 3: Reset Catroot2 signature cache & SoftwareDistribution DataStore
            $UltixSync.Progress = 55
            $catroot2    = "$env:windir\System32\catroot2"
            $dataStore   = "$env:windir\SoftwareDistribution\DataStore"
            $cacheDel    = 0
            $cacheSkip   = 0
            $cacheErrors = [System.Collections.Generic.List[string]]::new()
            foreach ($targetDir in @($catroot2, $dataStore)) {
                if ([System.IO.Directory]::Exists($targetDir)) {
                    $dirTag = Split-Path -Path $targetDir -Leaf
                    $rmRes  = Remove-UltixDirectoryTree -Path $targetDir -KeepRoot -Module "Z6_Integrity"
                    $cacheDel  += [int]$rmRes.Deleted
                    $cacheSkip += [int]$rmRes.Skipped
                    if ($rmRes.Skipped -gt 0) {
                        $errDetail = if (-not [string]::IsNullOrWhiteSpace($rmRes.FirstError)) { " ($($rmRes.FirstError))" } else { "" }
                        $cacheErrors.Add("${dirTag}: $($rmRes.Skipped) skipped$errDetail")
                    }
                }
            }
            if ($cacheSkip -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [3/5] Flushed Catroot2 cryptographic catalog cache and WU DataStore ($cacheDel object(s)).")
            } else {
                $stageErrors++
                $UltixSync.Logs.Enqueue(" -> [3/5] [!] Catroot2/DataStore flush partial ($cacheDel removed, $cacheSkip locked/skipped): $($cacheErrors -join '; ').")
            }

            # Stage 4: Per-DLL re-registration of active Win10/11 Cryptographic & WU COM DLLs with real exit verification
            $UltixSync.Progress = 75
            $modernDlls = @(
                "atl.dll", "urlmon.dll", "jscript.dll", "vbscript.dll", "scrrun.dll",
                "msxml3.dll", "msxml6.dll", "actxprxy.dll", "softpub.dll", "wintrust.dll",
                "dssenh.dll", "rsaenh.dll", "cryptdlg.dll", "oleaut32.dll", "ole32.dll",
                "shell32.dll", "wuapi.dll", "wuaueng.dll", "wups.dll", "wups2.dll", "qmgr.dll"
            )

            $regOkCount   = 0
            $regSkipCount = 0
            foreach ($dll in $modernDlls) {
                $dllFull = "$env:windir\System32\$dll"
                if ([System.IO.File]::Exists($dllFull)) {
                    $ecReg = Invoke-UltixExe -FilePath "regsvr32.exe" -Arguments @("/s", $dllFull) -Module "Z6_Integrity"
                    if ($ecReg -eq 0) {
                        $regOkCount++
                    } elseif ($ecReg -eq 4) {
                        # Exit 4 (FAIL_ENTRYPOINT): DLL does not export DllRegisterServer on this Windows build
                        $regSkipCount++
                    } else {
                        $regFailList.Add("$dll (Exit $ecReg)")
                    }
                }
            }
            $regApplicable = $regOkCount + $regFailList.Count
            $skipNote      = if ($regSkipCount -gt 0) { " ($regSkipCount N/A on this OS build)" } else { "" }
            if ($regFailList.Count -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [4/5] Re-registered $regOkCount/$regApplicable self-registering Cryptographic & WU COM DLL(s)$skipNote.")
            } else {
                $UltixSync.Logs.Enqueue(" -> [4/5] [!] Re-registered $regOkCount/$regApplicable COM DLL(s)$skipNote; $($regFailList.Count) failed: $($regFailList -join ', ').")
            }
        } catch {
            $stageErrors++
            $UltixSync.Logs.Enqueue(" [!] Error during Windows Update subsystem repair: $($_.Exception.Message)")
        } finally {
            # Stage 5: Deterministic per-service restoration with live Running verification
            $UltixSync.Progress = 95
            $svcDefaults   = [ordered]@{ "cryptSvc" = 2; "bits" = 3; "wuauserv" = 3; "dosvc" = 2; "msiserver" = 3 }
            $restoreErrors = [System.Collections.Generic.List[string]]::new()

            foreach ($svc in $svcDefaults.Keys) {
                try {
                    $sPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
                    if (-not (Test-Path -LiteralPath $sPath)) { continue }
                    $startNow = ($svc -in @("cryptSvc", "bits", "wuauserv", "dosvc"))

                    if ($svc -eq "dosvc") {
                        [void](Unlock-UltixProtectedDoSvc -TargetStart $svcDefaults[$svc] -StartService:$startNow -Module "Z6_Integrity")
                    } else {
                        $curSt    = (Get-ItemProperty -LiteralPath $sPath -Name "Start" -ErrorAction SilentlyContinue).Start
                        $targetSt = if ($null -eq $curSt -or $curSt -eq 4) { $svcDefaults[$svc] } else { [int]$curSt }
                        Set-ProtectedServiceStart -ServiceName $svc -StartValue $targetSt -StartService:$startNow -Module "Z6_Integrity"
                    }

                    if ($startNow) {
                        $scObj = $null
                        try {
                            $scObj = Get-Service -Name $svc -ErrorAction Stop
                            for ($waitIdx = 0; $waitIdx -lt 5 -and $scObj.Status -eq 'StartPending'; $waitIdx++) {
                                Start-Sleep -Milliseconds 300
                                $scObj.Refresh()
                            }
                            if ($scObj.Status -ne 'Running') {
                                $restoreErrors.Add("$svc (Status: $($scObj.Status))")
                                $UltixSync.Logs.Enqueue("    [!] Service '$svc' is not running after restore (Current: $($scObj.Status)).")
                            }
                        } finally {
                            if ($null -ne $scObj) { $scObj.Dispose() }
                        }
                    }
                } catch {
                    $restoreErrors.Add("$svc ($($_.Exception.Message))")
                    $UltixSync.Logs.Enqueue("    [!] Failed to restore service '$svc': $($_.Exception.Message)")
                }
            }

            $UltixSync.Progress = 100
            if ($restoreErrors.Count -eq 0 -and $stageErrors -eq 0 -and $regFailList.Count -eq 0 -and $unstoppedSvcs.Count -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [5/5] [OK] Windows Update, Delivery Optimization & Cryptographic services restored and online.")
            } elseif ($restoreErrors.Count -gt 0) {
                $UltixSync.Logs.Enqueue(" -> [5/5] [!] Service restoration completed with $($restoreErrors.Count) failure(s): $($restoreErrors -join '; ').")
            } else {
                $UltixSync.Logs.Enqueue(" -> [5/5] [!] Services restored and online, but earlier repair stages reported warnings/errors (Unstopped=$($unstoppedSvcs.Count), CacheErr=$stageErrors, ComErr=$($regFailList.Count)).")
            }
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Invoke-WMIAudit {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    Write-GUI "--- AUDIT: WMI / CIM Repository Health (Background Thread) ---"
    Update-Progress 20

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $UltixSync.Progress = 40
        $verifyOut = ""
        $verifyOk  = $false
        try {
            $vRes = Invoke-UltixExe -FilePath "winmgmt.exe" -Arguments @("/verifyrepository") -Module "Z6_Integrity" -CaptureOutput
            if ($vRes.ExitCode -eq 0) {
                $verifyOut = if (-not [string]::IsNullOrWhiteSpace($vRes.StdOut)) { $vRes.StdOut.Trim() } else { $vRes.StdErr.Trim() }
                $verifyOk  = $true
            } else {
                $verifyErr = if (-not [string]::IsNullOrWhiteSpace($vRes.StdErr)) { $vRes.StdErr.Trim() } else { $vRes.StdOut.Trim() }
                $verifyOut = "Exit Code $($vRes.ExitCode): $verifyErr"
                $verifyOk  = $false
            }
        } catch {
            $verifyOut = $_.Exception.Message
            $verifyOk  = $false
        }

        $UltixSync.Progress = 75
        $cimHealthy = $false
        try {
            [void](Invoke-UltixStep -Command "Test-CimNamespaces (root\cimv2, root\StandardCimv2)" -Action {
                $null = Get-CimInstance -Namespace "root\cimv2" -ClassName Win32_OperatingSystem -Property Caption -ErrorAction Stop
                $null = Get-CimInstance -Namespace "root\StandardCimv2" -ClassName MSFT_NetAdapter -ErrorAction Stop
            } -SuccessOutput "Core CIM namespaces responded normally" -Module "Z6_Integrity")
            $cimHealthy = $true
        } catch {
            $cimHealthy = $false
        }

        $UltixSync.Progress = 100
        return [PSCustomObject]@{
            UltixWmiAuditResult = $true
            VerifyOutput        = $verifyOut
            VerifyHealthy       = $verifyOk
            CimHealthy          = $cimHealthy
        }
    } -OnComplete {
        param($taskOut)
        Update-Progress 0
        $res = @($taskOut | Where-Object { $_ -is [PSCustomObject] -and $_.PSObject.Properties.Match("UltixWmiAuditResult").Count -gt 0 }) | Select-Object -Last 1
        if ($null -ne $res) {
            if ($res.VerifyHealthy) {
                Write-GUI "  [OK] winmgmt /verifyrepository: $($res.VerifyOutput)"
            } else {
                Write-GUI "  [!] WARNING: winmgmt /verifyrepository failed: $($res.VerifyOutput)"
            }
            if ($res.CimHealthy) {
                Write-GUI "  [OK] Core CIM namespaces (root\cimv2 & root\StandardCimv2) responded normally.`n"
            } else {
                Write-GUI "  [!] WARNING: CIM namespace query failed! Run 'Verify & Salvage WMI Repository' immediately.`n"
            }
        }
    }
}

function Repair-WMIRepository {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    Write-GUI " -> Initiating WMI / CIM Repository Salvage (Background Thread)..."
    Update-Progress 15

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        try {
            $salvageFailed = $false
            $wmiReg        = "HKLM:\SYSTEM\CurrentControlSet\Services\Winmgmt"
            $wmiStart      = (Get-ItemProperty -LiteralPath $wmiReg -Name "Start" -ErrorAction SilentlyContinue).Start
            if ($wmiStart -eq 4) {
                Set-ProtectedServiceStart -ServiceName "Winmgmt" -StartValue 2 -StartService -Module "Z6_Integrity"
            } else {
                [void](Invoke-UltixStep -Command "Start-Service -Name 'Winmgmt'" -Action {
                    Start-Service -Name "Winmgmt" -WarningAction SilentlyContinue -ErrorAction Stop
                } -SuccessOutput "Winmgmt service running" -Module "Z6_Integrity")
            }

            $UltixSync.Progress = 25
            $UltixSync.Logs.Enqueue(" -> [1/3] Running winmgmt /verifyrepository...")
            try {
                $vRes = Invoke-UltixExe -FilePath "winmgmt.exe" -Arguments @("/verifyrepository") -Module "Z6_Integrity" -CaptureOutput
                if ($vRes.ExitCode -eq 0) {
                    $verifyOut = if (-not [string]::IsNullOrWhiteSpace($vRes.StdOut)) { $vRes.StdOut.Trim() } else { $vRes.StdErr.Trim() }
                    $UltixSync.Logs.Enqueue("    [*] Status: $verifyOut")
                } else {
                    $verifyErr = if (-not [string]::IsNullOrWhiteSpace($vRes.StdErr)) { $vRes.StdErr.Trim() } else { $vRes.StdOut.Trim() }
                    $UltixSync.Logs.Enqueue("    [!] Verification flagged repository error (proceeding to salvage): Exit Code $($vRes.ExitCode): $verifyErr")
                }
            } catch {
                $UltixSync.Logs.Enqueue("    [!] Verification flagged repository error (proceeding to salvage): $($_.Exception.Message)")
            }

            $UltixSync.Progress = 55
            $UltixSync.Logs.Enqueue(" -> [2/3] Executing non-destructive winmgmt /salvagerepository...")
            try {
                $sRes = Invoke-UltixExe -FilePath "winmgmt.exe" -Arguments @("/salvagerepository") -Module "Z6_Integrity" -CaptureOutput
                if ($sRes.ExitCode -eq 0) {
                    $salvageOut = if (-not [string]::IsNullOrWhiteSpace($sRes.StdOut)) { $sRes.StdOut.Trim() } else { $sRes.StdErr.Trim() }
                    $UltixSync.Logs.Enqueue("    [*] Result: $salvageOut")
                } else {
                    $salvageFailed = $true
                    $salvageErr = if (-not [string]::IsNullOrWhiteSpace($sRes.StdErr)) { $sRes.StdErr.Trim() } else { $sRes.StdOut.Trim() }
                    $UltixSync.Logs.Enqueue("    [!] winmgmt /salvagerepository failed: Exit Code $($sRes.ExitCode): $salvageErr")
                }
            } catch {
                $salvageFailed = $true
                $UltixSync.Logs.Enqueue("    [!] winmgmt /salvagerepository failed: $($_.Exception.Message)")
            }

            $UltixSync.Progress = 85
            $UltixSync.Logs.Enqueue(" -> [3/3] Refreshing WMI Performance Adapter (wmiadap /f)...")
            $ecAdap = Invoke-UltixExe -FilePath "wmiadap.exe" -Arguments @("/f") -Module "Z6_Integrity"
            if ($ecAdap -ne 0) {
                $UltixSync.Logs.Enqueue("    [!] wmiadap.exe /f returned non-zero Exit Code: $ecAdap.")
            }

            $UltixSync.Progress = 100
            if (-not $salvageFailed -and $ecAdap -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [OK] WMI Repository verification and salvage routine finished cleanly.")
            } else {
                $UltixSync.Logs.Enqueue(" -> [!] WMI Repository salvage completed with errors (SalvageFailed=$salvageFailed, wmiadap Exit=$ecAdap).")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] WMI repair failed: $($_.Exception.Message)")
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Clear-ShellIconCache {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    Write-GUI " -> Initiating Shell Icon & Thumbnail Cache First-Aid (Background Thread)..."
    Update-Progress 15

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        $purgeState = @{ Icons = 0; Thumbs = 0; Locked = [System.Collections.Generic.List[string]]::new() }
        $ieExit     = -1
        $errCount   = 0

        try {
            $UltixSync.Progress = 20
            $UltixSync.Logs.Enqueue(" -> [1/4] Stopping Explorer shell to release memory-mapped .db handles...")
            $expStop = Stop-UltixProcess -Name "explorer" -Module "Z6_Integrity" -PassThru
            if (-not $expStop.AllTerminated) {
                $errCount++
                $UltixSync.Logs.Enqueue("    [!] $($expStop.Failed) explorer.exe instance(s) could not be terminated (some .db files may remain locked).")
            }
            Start-Sleep -Milliseconds 600

            $UltixSync.Progress = 50
            $explorerCacheDir = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
            try {
                [void](Invoke-UltixStep -Command "Remove-Item '$explorerCacheDir\iconcache*.db,thumbcache*.db' -Force" -Action {
                    if (Test-Path -LiteralPath $explorerCacheDir) {
                        foreach ($f in @(Get-ChildItem -Path "$explorerCacheDir\iconcache*.db" -File -Force -ErrorAction SilentlyContinue)) {
                            try {
                                $f.Attributes = 'Normal'
                                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                                $purgeState.Icons++
                            } catch {
                                $purgeState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
                            }
                        }
                        foreach ($f in @(Get-ChildItem -Path "$explorerCacheDir\thumbcache*.db" -File -Force -ErrorAction SilentlyContinue)) {
                            try {
                                $f.Attributes = 'Normal'
                                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                                $purgeState.Thumbs++
                            } catch {
                                $purgeState.Locked.Add("$($f.Name) ($($_.Exception.Message))")
                            }
                        }
                    }

                    $legacyIconDb = "$env:LOCALAPPDATA\IconCache.db"
                    if (Test-Path -LiteralPath $legacyIconDb) {
                        try {
                            $item = Get-Item -LiteralPath $legacyIconDb -Force -ErrorAction Stop
                            if ($null -ne $item) { $item.Attributes = 'Normal' }
                            Remove-Item -LiteralPath $legacyIconDb -Force -ErrorAction Stop
                            $purgeState.Icons++
                        } catch {
                            $purgeState.Locked.Add("IconCache.db ($($_.Exception.Message))")
                        }
                    }

                    if ($purgeState.Locked.Count -gt 0) {
                        throw "Purged $($purgeState.Icons) icon + $($purgeState.Thumbs) thumb DB(s), but $($purgeState.Locked.Count) locked: $(($purgeState.Locked | Select-Object -First 4) -join '; ')"
                    }
                    return "Purged $($purgeState.Icons) iconcache and $($purgeState.Thumbs) thumbcache DB(s)"
                } -SuccessOutput "Purged icon and thumbnail cache databases" -Module "Z6_Integrity")
                $UltixSync.Logs.Enqueue(" -> [2/4] Purged $($purgeState.Icons) iconcache_*.db and $($purgeState.Thumbs) thumbcache_*.db file(s).")
            } catch {
                $errCount++
                $UltixSync.Logs.Enqueue(" -> [2/4] [!] Icon/Thumbnail DB purge partial/failed: $($_.Exception.Message)")
            }

            $UltixSync.Progress = 75
            $UltixSync.Logs.Enqueue(" -> [3/4] Restarting Explorer shell before triggering ie4uinit.exe rebuild...")
            Restart-UltixExplorerSafe -Module "Z6_Integrity"
            Start-Sleep -Milliseconds 1000

            $UltixSync.Progress = 90
            $ieExit = Invoke-UltixExe -FilePath "ie4uinit.exe" -Arguments @("-show") -Module "Z6_Integrity"
            if ($ieExit -ne 0) {
                $errCount++
                $UltixSync.Logs.Enqueue("    [!] ie4uinit.exe -show returned non-zero Exit Code: $ieExit.")
            }

            $UltixSync.Progress = 100
            if ($errCount -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [4/4] [OK] Shell Icon & Thumbnail caches rebuilt cleanly.")
            } else {
                $UltixSync.Logs.Enqueue(" -> [4/4] [!] Icon/Thumbnail cache rebuild finished with warnings (Locked DBs: $($purgeState.Locked.Count), ie4uinit Exit: $ieExit).")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] Failed to rebuild Icon/Thumbnail cache: $($_.Exception.Message)")
        } finally {
            # Safety net: guarantee Explorer is restored even if an unexpected exception interrupted earlier stages
            Restart-UltixExplorerSafe -Module "Z6_Integrity"
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Repair-TimeSynchronization {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    Write-GUI " -> Initiating Time & NTP Clock Synchronization First-Aid (Background Thread)..."
    Update-Progress 10

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        try {
            $stepErrors = [System.Collections.Generic.List[string]]::new()

            $UltixSync.Progress = 25
            $UltixSync.Logs.Enqueue(" -> [1/4] Re-registering Windows Time service (W32Time) & unlocking SCM configuration...")
            $w32Stopped = Stop-UltixService -ServiceName "W32Time" -Module "Z6_Integrity" -PassThru
            if (-not $w32Stopped) {
                $UltixSync.Logs.Enqueue("    [!] W32Time did not reach Stopped state before re-registration.")
            }

            $ecUnreg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/unregister") -Module "Z6_Integrity"
            if ($ecUnreg -ne 0) {
                $stepErrors.Add("w32tm /unregister (Exit $ecUnreg)")
                $UltixSync.Logs.Enqueue("    [!] w32tm /unregister returned Exit Code $ecUnreg (continuing with /register).")
            }
            Start-Sleep -Milliseconds 300

            $ecReg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/register") -Module "Z6_Integrity"
            if ($ecReg -ne 0) {
                $stepErrors.Add("w32tm /register (Exit $ecReg)")
                $UltixSync.Logs.Enqueue("    [!] w32tm /register failed (Exit Code: $ecReg).")
            }
            Set-ProtectedServiceStart -ServiceName "W32Time" -StartValue 3 -Module "Z6_Integrity"

            $UltixSync.Progress = 55
            $UltixSync.Logs.Enqueue(" -> [2/4] Starting Windows Time service & configuring resilient NTP pool (Cloudflare / Pool.ntp / MS)...")
            [void](Invoke-UltixStep -Command "Start-Service -Name 'W32Time'" -Action {
                Start-Service -Name "W32Time" -WarningAction SilentlyContinue -ErrorAction Stop
            } -SuccessOutput "W32Time service started" -Module "Z6_Integrity")

            $ntpPeers = "pool.ntp.org,0x8 time.cloudflare.com,0x8 time.windows.com,0x9"
            $ecCfg = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/config", "/manualpeerlist:$ntpPeers", "/syncfromflags:manual", "/reliable:yes", "/update") -Module "Z6_Integrity"
            if ($ecCfg -ne 0) {
                $stepErrors.Add("w32tm /config (Exit $ecCfg)")
                $UltixSync.Logs.Enqueue("    [!] w32tm /config failed (Exit Code: $ecCfg).")
            }

            $UltixSync.Progress = 85
            $UltixSync.Logs.Enqueue(" -> [3/4] Triggering immediate NTP clock resynchronization (w32tm /resync /rediscover)...")
            $ecResync = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/resync", "/rediscover") -Module "Z6_Integrity"
            if ($ecResync -ne 0) {
                $stepErrors.Add("w32tm /resync (Exit $ecResync)")
                $UltixSync.Logs.Enqueue("    [!] w32tm /resync /rediscover failed (Exit Code: $ecResync; check internet/UDP 123).")
            }

            $srcOut = ""
            $srcOk  = $false
            try {
                $srcRes = Invoke-UltixExe -FilePath "w32tm.exe" -Arguments @("/query", "/source") -Module "Z6_Integrity" -CaptureOutput
                if ($srcRes.ExitCode -eq 0) {
                    $srcOut = if (-not [string]::IsNullOrWhiteSpace($srcRes.StdOut)) { $srcRes.StdOut.Trim() } else { $srcRes.StdErr.Trim() }
                    $srcOk  = $true
                } else {
                    $srcErr = if (-not [string]::IsNullOrWhiteSpace($srcRes.StdErr)) { $srcRes.StdErr.Trim() } else { $srcRes.StdOut.Trim() }
                    $srcOut = "Exit Code $($srcRes.ExitCode): $srcErr"
                    $stepErrors.Add("w32tm /query /source")
                    $UltixSync.Logs.Enqueue("    [!] Failed to query active NTP source: $srcOut")
                }
            } catch {
                $srcOut = $_.Exception.Message
                $stepErrors.Add("w32tm /query /source")
                $UltixSync.Logs.Enqueue("    [!] Failed to query active NTP source: $srcOut")
            }

            # Locale-independent check: manual NTP peers always contain a domain/IPv4 dot or IPv6 colon,
            # whereas localized CMOS/free-running oscillators (e.g. "Local CMOS Clock", "Lokalny zegar CMOS") do not.
            $hasValidNtpPeer = ($srcOut -match '(?i)([a-z0-9-]+\.[a-z0-9.-]+|:[0-9a-f]*:)')
            $isLocalFallback = (
                [string]::IsNullOrWhiteSpace($srcOut) -or
                $srcOut -match '(?i)(Local CMOS Clock|Free-running System Clock)' -or
                (-not $hasValidNtpPeer)
            )

            $UltixSync.Progress = 100
            if ($ecResync -ne 0 -or -not $srcOk -or $isLocalFallback) {
                $reason = if ($isLocalFallback -and $srcOk) {
                    "Clock fell back to local hardware oscillator ($srcOut) - no external NTP sync achieved"
                } else {
                    "Active NTP sync failed (Source: $srcOut)"
                }
                $UltixSync.Logs.Enqueue(" -> [4/4] [!] $reason. Verify internet connectivity and outbound UDP port 123.")
                if ($stepErrors.Count -gt 0) {
                    $UltixSync.Logs.Enqueue("    [!] Reported errors: $($stepErrors -join ', ').")
                }
            } elseif ($stepErrors.Count -eq 0) {
                $UltixSync.Logs.Enqueue(" -> [4/4] [OK] System clock synchronized (Active NTP Source: $srcOut).")
            } else {
                $UltixSync.Logs.Enqueue(" -> [4/4] [!] System clock synchronized (Active NTP Source: $srcOut), with $($stepErrors.Count) earlier warning(s): $($stepErrors -join ', ').")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] Time synchronization repair failed: $($_.Exception.Message)")
        }
    } -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

function Repair-UwpGamingRuntime {
    param([System.Windows.Forms.Control[]]$ControlsToDisable)

    $msg = "This operation will unlock core Store/Xbox services, close running Microsoft Store & WinGet processes, reset WinHTTP/WinINet proxy settings, re-register Store/WinGet/Xbox manifests, and refresh the WinGet source index (source2.msix).`n`n" +
           "Do you want to proceed?"
    if (-not (Confirm-Z6Operation -Title "Repair UWP, Store & Gaming Services" -Message $msg)) {
        Write-GUI " -> UWP & Gaming Services repair cancelled by user.`n"
        return
    }

    Write-GUI " -> Initiating UWP, Store, WinGet & Xbox Gaming Services First-Aid (Background Thread)..."
    Update-Progress 10

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -ScriptBlock {
        param($AppVersion)
        try {
            $errCount       = 0
            $errorNotes     = [System.Collections.Generic.List[string]]::new()
            $skippedOffline = $false

            Unlock-UltixTrustedInstaller -Module "Z6_Integrity"

            $UltixSync.Progress = 15
            $UltixSync.Logs.Enqueue(" -> [1/4] Unlocking & starting UWP, Delivery Optimization (DoSvc) & Xbox Gaming Services...")
            $svcMap = [ordered]@{
                "AppXSvc"             = 3
                "ClipSVC"             = 3
                "StateRepository"     = 3
                "LicenseManager"      = 3
                "InstallService"      = 3
                "TokenBroker"         = 3
                "wlidsvc"             = 3
                "NlaSvc"              = 2
                "netprofm"            = 3
                "Wcmsvc"              = 2
                "WinHttpAutoProxySvc" = 3
                "dosvc"               = 2
                "bits"                = 3
                "wuauserv"            = 3
                "GamingServices"      = 3
                "GamingServicesNet"   = 3
            }
            $svcErrs = 0
            foreach ($svc in $svcMap.Keys) {
                $sPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$svc"
                if (-not (Test-Path -LiteralPath $sPath)) { continue }
                try {
                    if ($svc -eq "dosvc") {
                        [void](Unlock-UltixProtectedDoSvc -TargetStart $svcMap[$svc] -ForceTargetStart -StartService -Module "Z6_Integrity")
                    } else {
                        $curSt    = (Get-ItemProperty -LiteralPath $sPath -Name "Start" -ErrorAction SilentlyContinue).Start
                        $targetSt = if ($null -eq $curSt -or $curSt -eq 4) { $svcMap[$svc] } else { [int]$curSt }
                        Set-ProtectedServiceStart -ServiceName $svc -StartValue $targetSt -StartService -Module "Z6_Integrity"
                    }
                } catch {
                    $svcErrs++
                    $errCount++
                    $UltixSync.Logs.Enqueue("    [!] Service '$svc' unlock/start failed: $($_.Exception.Message)")
                }
            }
            if ($svcErrs -gt 0) {
                $errorNotes.Add("Services ($svcErrs failed)")
            }

            # Clear any accidental Deprovisioned registry locks blocking Store, WinGet, or Xbox packages
            $deprovRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned"
            if (Test-Path -LiteralPath $deprovRoot) {
                $deprovTargets = [System.Collections.Generic.List[string]]::new()
                foreach ($deprovKey in @(Get-ChildItem -LiteralPath $deprovRoot -ErrorAction SilentlyContinue)) {
                    try {
                        $childName = $deprovKey.PSChildName
                        if ($childName -match '(?i)(Winget|DesktopAppInstaller|WindowsStore|StorePurchaseApp|Xbox|GamingServices|VCLibs|UI\.Xaml|WindowsAppRuntime)') {
                            $deprovTargets.Add($childName)
                        }
                    } finally {
                        if ($null -ne $deprovKey -and $deprovKey -is [System.IDisposable]) {
                            $deprovKey.Dispose()
                        }
                    }
                }

                $deprovErrs = 0
                foreach ($deprovName in $deprovTargets) {
                    $deprovPath = "$deprovRoot\$deprovName"
                    try {
                        Remove-UltixRegItem -Path $deprovPath -IgnoreMissing -EscalateAcl -Module "Z6_Integrity"
                    } catch {
                        $deprovErrs++
                        $errCount++
                        $UltixSync.Logs.Enqueue("    [!] Could not remove Deprovisioned lock '$deprovName': $($_.Exception.Message)")
                    }
                }
                if ($deprovErrs -gt 0) {
                    $errorNotes.Add("Deprovisioned locks ($deprovErrs failed)")
                }
            }

            $UltixSync.Progress = 35
            $UltixSync.Logs.Enqueue(" -> [2/4] Flushing corrupted Microsoft Store LocalCache & running wsreset -i...")
            $procRes = Stop-UltixProcess -Name @("WinStore.App", "StoreExperienceHost", "WindowsPackageManagerServer", "winget") -Module "Z6_Integrity" -PassThru
            if (-not $procRes.AllTerminated) {
                $errCount++
                $errorNotes.Add("Store process stop")
                $UltixSync.Logs.Enqueue("    [!] $($procRes.Failed) Store/WinGet process(es) could not be terminated.")
            }

            $storeCache = @(Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\Microsoft.WindowsStore_*\LocalCache" -Directory -ErrorAction SilentlyContinue)
            if ($storeCache.Count -gt 0) {
                $storeDel    = 0
                $storeSkip   = 0
                $storeErrors = [System.Collections.Generic.List[string]]::new()
                foreach ($dir in $storeCache) {
                    $rmRes      = Remove-UltixDirectoryTree -Path $dir.FullName -KeepRoot -Module "Z6_Integrity"
                    $storeDel  += [int]$rmRes.Deleted
                    $storeSkip += [int]$rmRes.Skipped
                    if ($rmRes.Skipped -gt 0) {
                        $errDetail = if (-not [string]::IsNullOrWhiteSpace($rmRes.FirstError)) { " ($($rmRes.FirstError))" } else { "" }
                        $storeErrors.Add("$($dir.FullName): $($rmRes.Skipped) skipped$errDetail")
                    }
                }
                if ($storeSkip -eq 0) {
                    $UltixSync.Logs.Enqueue("    [*] Purged $storeDel Microsoft Store LocalCache item(s).")
                } else {
                    $errCount++
                    $errorNotes.Add("Store LocalCache")
                    $UltixSync.Logs.Enqueue("    [!] Store LocalCache cleanup partial ($storeDel removed, $storeSkip locked/skipped): $($storeErrors -join '; ').")
                }
            }

            try {
                [void](Invoke-UltixStep -Command "wsreset.exe -i" -Action {
                    $wsPsi = New-Object System.Diagnostics.ProcessStartInfo
                    $wsPsi.FileName        = "wsreset.exe"
                    $wsPsi.Arguments       = "-i"
                    $wsPsi.UseShellExecute = $false
                    $wsPsi.CreateNoWindow  = $true

                    $wsProc = [System.Diagnostics.Process]::Start($wsPsi)
                    if ($null -eq $wsProc) {
                        throw [System.InvalidOperationException]::new("Failed to launch wsreset.exe -i")
                    }
                    try {
                        $exited = $wsProc.WaitForExit(10000)
                        if (-not $exited) {
                            throw "Timed out after 10s waiting for wsreset.exe -i"
                        }
                        $wsExit = $wsProc.ExitCode
                        if ($wsExit -ne 0) {
                            throw "wsreset.exe -i exited with code $wsExit"
                        }
                    } finally {
                        $wsProc.Dispose()
                    }
                } -SuccessOutput "Microsoft Store reset (wsreset -i) completed (Exit Code: 0)" -Module "Z6_Integrity")
            } catch {
                $errCount++
                $errorNotes.Add("wsreset -i")
                $UltixSync.Logs.Enqueue("    [!] wsreset.exe -i warning/failure: $($_.Exception.Message)")
            }

            $UltixSync.Progress = 50
            $UltixSync.Logs.Enqueue(" -> [3/4] Re-registering Store, WinGet (DesktopAppInstaller) & Xbox manifests...")
            # Strictly target Store, WinGet & Xbox packages (skipping running Shell hosts & 40+ redundant framework builds)
            $corePattern = "^(?i).*(WindowsStore|StorePurchaseApp|DesktopAppInstaller|Winget\.Source|XboxIdentityProvider|XboxGameCallableUI|GamingServices)$"
            $targetPkgs  = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $corePattern })

            $reRegCount = 0
            $reRegFails = 0
            $pkgTotal   = [math]::Max(1, $targetPkgs.Count)
            $pkgIdx     = 0
            foreach ($pkg in $targetPkgs) {
                $pkgIdx++
                $UltixSync.Progress = 50 + [int](($pkgIdx / $pkgTotal) * 25)
                if (-not [string]::IsNullOrWhiteSpace($pkg.InstallLocation)) {
                    $manifest = Join-Path $pkg.InstallLocation "AppxManifest.xml"
                    if ([System.IO.File]::Exists($manifest)) {
                        try {
                            [void](Invoke-UltixStep -Command "Add-AppxPackage -DisableDevelopmentMode -Register '$manifest'" -Action {
                                Add-AppxPackage -DisableDevelopmentMode -Register $manifest -ErrorAction Stop
                            } -SuccessOutput "Registered $($pkg.Name)" -Module "Z6_Integrity")
                            $reRegCount++
                        } catch {
                            $reRegFails++
                            $errCount++
                            $UltixSync.Logs.Enqueue("    [!] Failed to re-register $($pkg.Name): $($_.Exception.Message)")
                        }
                    }
                }
            }
            if ($reRegFails -eq 0) {
                $UltixSync.Logs.Enqueue("    [OK] Re-registered $reRegCount Store, WinGet & Xbox manifest(s).")
            } else {
                $errorNotes.Add("Appx manifests ($reRegFails failed)")
                $UltixSync.Logs.Enqueue("    [!] Re-registered $reRegCount manifest(s), but $reRegFails failed (see warnings above).")
            }

            # Stage 4: Clear dead WinHTTP/WinINet proxy locks & repair WinGet repository index (source2.msix)
            $UltixSync.Progress = 80
            $UltixSync.Logs.Enqueue(" -> [4/4] Resetting WinHTTP proxy locks & repairing WinGet source index (source2.msix)...")
            $ecProxy = Invoke-UltixExe -FilePath "netsh.exe" -Arguments @("winhttp", "reset", "proxy") -Module "Z6_Integrity"
            if ($ecProxy -ne 0) {
                $errCount++
                $errorNotes.Add("winhttp proxy reset (Exit $ecProxy)")
                $UltixSync.Logs.Enqueue("    [!] netsh winhttp reset proxy failed (Exit Code: $ecProxy).")
            }
            try {
                Set-UltixRegValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -Name "ProxyEnable" -Value 0 -Type DWord -Module "Z6_Integrity"
            } catch {
                $errCount++
                $errorNotes.Add("WinINet ProxyEnable reset")
                $UltixSync.Logs.Enqueue("    [!] Failed to reset WinINet ProxyEnable registry value: $($_.Exception.Message)")
            }
            $tmpMsix    = Join-Path $env:TEMP "WinUltix_WingetSource2.msix"
            $sourceUrl  = "https://cdn.winget.microsoft.com/cache/source2.msix"
            $activeNics = @(Get-UltixActiveNetworkAdapters)

            if ($activeNics.Count -eq 0 -or -not [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()) {
                $skippedOffline = $true
                $UltixSync.Logs.Enqueue("    [*] Offline environment detected (no routed gateway) - skipping remote WinGet source2.msix download.")
            } else {
                try {
                    $dlBytes = Invoke-UltixStep -Command "HttpWebRequest GET '$sourceUrl' (Timeout: 10s/15s) -> '$tmpMsix'" -Action {
                        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
                        $req = [System.Net.HttpWebRequest]::Create($sourceUrl)
                        $req.Method           = "GET"
                        $req.Timeout          = 10000
                        $req.ReadWriteTimeout = 15000
                        $rawVer = if (-not [string]::IsNullOrWhiteSpace($AppVersion)) { $AppVersion } elseif (-not [string]::IsNullOrWhiteSpace($Global:AppVersion)) { $Global:AppVersion } else { "3.33" }
                        $req.UserAgent        = "WinUltix-Integrity/$($rawVer -replace '^v', '')"

                        $resp = $null
                        $inStream = $null
                        $outStream = $null
                        try {
                            $resp      = $req.GetResponse()
                            $inStream  = $resp.GetResponseStream()
                            $outStream = [System.IO.File]::Create($tmpMsix)
                            $inStream.CopyTo($outStream)
                            $outStream.Flush()
                            return [int64]$outStream.Length
                        } finally {
                            if ($null -ne $outStream) { $outStream.Dispose() }
                            if ($null -ne $inStream)  { $inStream.Dispose() }
                            if ($null -ne $resp)      { $resp.Dispose() }
                        }
                    } -Module "Z6_Integrity"

                    $UltixSync.Progress = 92
                    if ([System.IO.File]::Exists($tmpMsix) -and $dlBytes -gt 1048576) {
                        [void](Invoke-UltixStep -Command "Add-AppxPackage -Path '$tmpMsix' -ForceApplicationShutdown" -Action {
                            Add-AppxPackage -Path $tmpMsix -ForceApplicationShutdown -ErrorAction Stop
                        } -SuccessOutput "Installed WinGet v2 index package (source2.msix)" -Module "Z6_Integrity")
                        $UltixSync.Logs.Enqueue("    [OK] Installed fresh WinGet v2 index package (source2.msix).")
                    } else {
                        $errCount++
                        $errorNotes.Add("source2.msix skipped (<=1 MB)")
                        $UltixSync.Logs.Enqueue("    [!] Skipped WinGet source2.msix installation: downloaded payload is missing or below 1 MB safety threshold ($dlBytes bytes).")
                    }
                } catch {
                    $errCount++
                    $errorNotes.Add("source2.msix refresh")
                    $UltixSync.Logs.Enqueue("    [!] WinGet source2.msix refresh failed/skipped: $($_.Exception.Message)")
                } finally {
                    if (Test-Path -LiteralPath $tmpMsix) {
                        Remove-Item -LiteralPath $tmpMsix -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            $UltixSync.Progress = 100
            if ($errCount -eq 0 -and -not $skippedOffline) {
                $UltixSync.Logs.Enqueue(" -> [OK] Store, WinGet & Xbox Gaming runtime repair completed with zero errors.")
            } elseif ($errCount -eq 0 -and $skippedOffline) {
                $UltixSync.Logs.Enqueue(" -> [OK] Local Store, WinGet & Xbox repair completed (offline mode: remote source2.msix refresh skipped).")
            } else {
                $UltixSync.Logs.Enqueue(" -> [!] Store, WinGet & Xbox Gaming runtime repair finished with $errCount error(s)/warning(s): $($errorNotes -join ', ').")
            }
        } catch {
            $UltixSync.Logs.Enqueue(" [!] UWP & Gaming runtime repair failed: $($_.Exception.Message)")
        }
    } -Arguments @($Global:AppVersion) -OnComplete {
        param($nullOut)
        Update-Progress 0
        Write-GUI ""
    }
}

# ------------------------------------------
# Z6: UI INITIALIZATION (INTEGRITY & SYSTEM FIRST-AID)
# ------------------------------------------
function Initialize-Z6UI {
    param([System.Windows.Forms.TabControl]$TabControl)

    $tabWinSXS = New-Object System.Windows.Forms.TabPage
    $tabWinSXS.Text = "Integrity"
    $tabWinSXS.BackColor = [System.Drawing.Color]::FromArgb(255, 40, 40, 42)

    $allTabButtons = [System.Collections.Generic.List[System.Windows.Forms.Control]]::new()

    # 1. System Scan (ChkDisk + DISM + SFC) + Fast Health Audit [?]
    $rowCheckSystem = New-UltixActionRow -Parent $tabWinSXS -Y 20 -MainRGB @(55, 58, 64) `
        -Text "Scan System (ChkDisk + SFC + DISM)" `
        -Description "System First-Aid: Scans core Windows OS files for corruption and replaces damaged components using ChkDisk, DISM RestoreHealth, and SFC." `
        -AuditDescription "AUDIT: Runs a fast (<3s) DISM /CheckHealth scan, checks the NTFS dirty bit via native FSCTL_IS_VOLUME_DIRTY, and inspects CBS pending repair flags." `
        -OnClick ({ Repair-SystemIntegrity -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
        -OnAudit ({ Invoke-SystemHealthAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 2. WinSxS ResetBase + Audit [?]
    $rowWinSxS = New-UltixActionRow -Parent $tabWinSXS -Y 70 -MainRGB @(135, 50, 50) `
        -Text "WinSxS Store Compression (ResetBase)" `
        -Description "WinSxS Deep Clean: Permanently deletes superseded Windows Update backup layers (/ResetBase) to reclaim gigabytes of disk space." `
        -AuditDescription "AUDIT: Streams real-time DISM AnalyzeComponentStore progress in a background Runspace and checks for pending CBS reboots." `
        -OnClick ({ Optimize-WinSXS -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
        -OnAudit ({
            Write-GUI "--- AUDIT: CBS Component Store (Background Thread) ---"
            Write-GUI " -> Analyzing CBS Component Store (WinSxS)... Expect heavy I/O."
            Update-Progress 5

            $sb = (Get-Command -Name Get-WinSxSState).ScriptBlock
            Invoke-AsyncTask -ScriptBlock $sb -ControlsToDisable $allTabButtons.ToArray() -OnComplete ({
                param($output)
                Update-Progress 0
                $auditResult = @($output | Where-Object {
                    $_ -is [PSCustomObject] -and
                    $_.PSObject.Properties.Match("ExitCode").Count -gt 0 -and
                    $_.PSObject.Properties.Match("ActionData").Count -gt 0
                }) | Select-Object -Last 1
                if ($null -ne $auditResult) {
                    if ($auditResult.ExitCode -ne 0) {
                        $hexCode = "0x{0:X8}" -f ([int]$auditResult.ExitCode)
                        Write-GUI "  [ERROR] DISM AnalyzeComponentStore failed (Exit Code: $($auditResult.ExitCode) / $hexCode)."
                        if (-not [string]::IsNullOrWhiteSpace($auditResult.ErrorMessage)) {
                            Write-GUI "  [!] DISM Details: $($auditResult.ErrorMessage)"
                        }
                        if ($auditResult.RebootPending) {
                            Write-GUI "  [!] WARNING: Pending CBS reboot detected - reboot first and re-run the audit."
                        }
                        Write-GUI ""
                        return
                    }

                    Write-GUI "  [*] Actual Store Size: $($auditResult.ActionData)"
                    if ($auditResult.RebootPending) {
                        Write-GUI "  [!] WARNING: Pending CBS reboot detected! Reboot before running ResetBase to avoid 0x800f0806."
                    }
                    if ($auditResult.IsDetected) {
                        Write-GUI "  [!] Cleanup Recommended by OS."
                    } else {
                        Write-GUI "  [OK] CBS reports no mandatory cleanup, though I can still force ResetBase payload amputation."
                    }
                    Write-GUI ""
                }
            }.GetNewClosure())
        }.GetNewClosure())

    # 3. WMI / CIM Repository Salvage + Audit [?]
    $rowWMI = New-UltixActionRow -Parent $tabWinSXS -Y 120 -MainRGB @(55, 58, 64) `
        -Text "Verify & Salvage WMI Repository" `
        -Description "WMI First-Aid: Verifies CIM repository consistency, runs non-destructive 'winmgmt /salvagerepository', and refreshes WMI performance counters." `
        -AuditDescription "AUDIT: Runs 'winmgmt /verifyrepository' and tests live CIM queries against root\cimv2 and root\StandardCimv2." `
        -OnClick ({ Repair-WMIRepository -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure()) `
        -OnAudit ({ Invoke-WMIAudit -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 4. Windows Update & Cryptographic Subsystem First-Aid
    $btnFixWU = New-UltixButton -Parent $tabWinSXS -X 15 -Y 170 -RGB @(55, 58, 64) `
        -Text "Reset Windows Update & CryptSvc" `
        -Description "WU First-Aid: Stops wuauserv/bits/cryptSvc, purges corrupted qmgr*.dat queues, resets Catroot2 & DataStore, and batch re-registers 21 core COM DLLs." `
        -OnClick ({ Repair-WindowsUpdateSubsystem -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 5. Network Stack Refresh
    $btnNetFix = New-UltixButton -Parent $tabWinSXS -X 15 -Y 220 -RGB @(55, 58, 64) `
        -Text "Refresh Network Stack (DNS / Winsock)" `
        -Description "Network First-Aid: Flushes DNS cache, clears ARP tables, resets WinHTTP proxy, resets Winsock catalog, and resets TCP/IPv4 & IPv6 stack." `
        -OnClick ({ Clear-NetworkStack -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 6. Print Subsystem First-Aid
    $btnFixPrinters = New-UltixButton -Parent $tabWinSXS -X 15 -Y 270 -RGB @(55, 58, 64) `
        -Text "Reset Print Subsystem (Spooler)" `
        -Description "Printer First-Aid: Auto-unlocks Spooler if disabled, kills deadlocked spoolsv.exe, purges stuck .SPL/.SHD files, and restarts PrintWorkflowUserSvc." `
        -OnClick ({ Repair-PrintSubsystem -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 7. Shell Icon & Thumbnail Cache First-Aid
    $btnFixIcons = New-UltixButton -Parent $tabWinSXS -X 15 -Y 320 -RGB @(55, 58, 64) `
        -Text "Rebuild Shell Icon & Thumbnail Cache" `
        -Description "Shell First-Aid: Gracefully cycles Explorer, purges corrupted iconcache_*.db and thumbcache_*.db files, and forces a clean rebuild via ie4uinit." `
        -OnClick ({ Clear-ShellIconCache -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 8. Time & NTP Clock Sync First-Aid
    $btnFixTime = New-UltixButton -Parent $tabWinSXS -X 15 -Y 370 -RGB @(55, 58, 64) `
        -Text "Repair Time & NTP Clock Sync (w32time)" `
        -Description "Time First-Aid: Re-registers W32Time service, configures resilient Cloudflare/NTP.org peers, and forces immediate clock resynchronization." `
        -OnClick ({ Repair-TimeSynchronization -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    # 9. UWP Shell, Store, WinGet & Xbox Gaming Services First-Aid
    $btnFixUwp = New-UltixButton -Parent $tabWinSXS -X 15 -Y 420 -RGB @(45, 85, 125) `
        -Text "Repair UWP, Store & Gaming Services" `
        -Description "UWP, WinGet & Gaming First-Aid: Unlocks ClipSVC/AppXSvc/InstallService/DoSvc, runs silent wsreset -i, and re-registers Shell, Store, WinGet & Xbox manifests." `
        -OnClick ({ Repair-UwpGamingRuntime -ControlsToDisable $allTabButtons.ToArray() }.GetNewClosure())

    foreach ($row in @($rowCheckSystem, $rowWinSxS, $rowWMI)) {
        $allTabButtons.AddRange($row.Controls)
    }
    $allTabButtons.AddRange([System.Windows.Forms.Control[]]@(
        $btnFixWU, $btnNetFix, $btnFixPrinters, $btnFixIcons, $btnFixTime, $btnFixUwp
    ))

    $TabControl.Controls.Add($tabWinSXS)
}