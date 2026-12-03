# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# CORE_ENGINE.PS1 - OS WRAPPERS, NETWORK DATA & RUNSPACE ENGINE
# Zero-WMI OS/registry/service/process wrappers, Expert Console audit streamers, DNS/DoH catalog & active NIC resolver, and async Runspace dispatcher ($UltixSync).
# ==========================================

# ------------------------------------------
# 1. SHARED SYSTEM & WORKER UTILITIES (AUTO-INJECTED INTO RUNSPACES)
# ------------------------------------------
function Get-UltixUserProfiles {
    $results  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $seenSids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $profListRoot = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList"
    if (Test-Path -LiteralPath $profListRoot) {
        foreach ($subKey in (Get-ChildItem -LiteralPath $profListRoot -ErrorAction SilentlyContinue)) {
            try {
                $sid = $subKey.PSChildName
                if ($sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$') { continue }

                $rawPath = (Get-ItemProperty -LiteralPath $subKey.PSPath -Name "ProfileImagePath" -ErrorAction SilentlyContinue).ProfileImagePath
                if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }

                $localPath = [System.Environment]::ExpandEnvironmentVariables($rawPath).TrimEnd('\')
                if (-not [System.IO.Directory]::Exists($localPath)) { continue }

                $userName = [System.IO.Path]::GetFileName($localPath)
                if ($userName -match '^(?i)(Public|Default.*|All Users|systemprofile|LocalService|NetworkService)$') { continue }

                $hiveRoot = "Registry::HKEY_USERS\$sid"
                $isLoaded = (Test-Path -LiteralPath $hiveRoot)

                if ($seenSids.Add($sid)) {
                    $results.Add([PSCustomObject]@{
                        SID          = $sid
                        UserName     = $userName
                        LocalPath    = $localPath
                        HiveRoot     = $hiveRoot
                        IsHiveLoaded = $isLoaded
                    })
                }
            } finally {
                if ($null -ne $subKey -and $subKey -is [System.IDisposable]) {
                    $subKey.Dispose()
                }
            }
        }
    }

    # Zero-WMI fallback if registry ProfileList enumeration returned zero profiles
    if ($results.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $results.Add([PSCustomObject]@{
            SID          = "CurrentUser"
            UserName     = $env:USERNAME
            LocalPath    = $env:USERPROFILE.TrimEnd('\')
            HiveRoot     = "HKCU:"
            IsHiveLoaded = (Test-Path -LiteralPath "HKCU:\Software")
        })
    }

    return @($results)
}

function Get-UltixFastSize {
    param([Parameter(Mandatory=$true)][AllowEmptyCollection()][string[]]$TargetPaths)
    [int64]$totalBytes = 0

    foreach ($rawPath in $TargetPaths) {
        if ([string]::IsNullOrWhiteSpace($rawPath)) { continue }

        try {
            if ([System.IO.File]::Exists($rawPath)) {
                $totalBytes += ([System.IO.FileInfo]::new($rawPath)).Length
                continue
            }
        } catch { }

        if (-not [System.IO.Directory]::Exists($rawPath)) { continue }

        $dirStack = [System.Collections.Generic.Stack[string]]::new()
        $dirStack.Push($rawPath)

        while ($dirStack.Count -gt 0) {
            $currentDir = $dirStack.Pop()

            try {
                foreach ($filePath in [System.IO.Directory]::EnumerateFiles($currentDir)) {
                    try {
                        $totalBytes += ([System.IO.FileInfo]::new($filePath)).Length
                    } catch [System.UnauthorizedAccessException] {
                    } catch { }
                }
            } catch [System.UnauthorizedAccessException] {
            } catch { }

            try {
                foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($currentDir)) {
                    try {
                        $attr = [System.IO.File]::GetAttributes($subDir)
                        if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                            $dirStack.Push($subDir)
                        }
                    } catch [System.UnauthorizedAccessException] {
                    } catch { }
                }
            } catch [System.UnauthorizedAccessException] {
            } catch { }
        }
    }
    return $totalBytes
}

function Grant-UltixRegistryKeyAccess {
    param(
        [Parameter(Mandatory=$true)][string]$RegistryPath,
        [switch]$Recursive,
        [switch]$PassThru
    )
    if ([string]::IsNullOrWhiteSpace($RegistryPath)) {
        if ($PassThru.IsPresent) { return $false }
        throw [System.ArgumentException]::new("RegistryPath cannot be empty.")
    }

    $baseHive   = $null
    $subKeyPath = ""
    if ($RegistryPath -match '^(?i)(HKLM:\\|Registry::HKEY_LOCAL_MACHINE\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::LocalMachine
        $subKeyPath = $matches[2]
    } elseif ($RegistryPath -match '^(?i)(HKCU:\\|Registry::HKEY_CURRENT_USER\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::CurrentUser
        $subKeyPath = $matches[2]
    } elseif ($RegistryPath -match '^(?i)(HKCR:\\|Registry::HKEY_CLASSES_ROOT\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::ClassesRoot
        $subKeyPath = $matches[2]
    } elseif ($RegistryPath -match '^(?i)(HKU:\\|Registry::HKEY_USERS\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::Users
        $subKeyPath = $matches[2]
    }
    if ($null -eq $baseHive -or [string]::IsNullOrWhiteSpace($subKeyPath)) {
        if ($PassThru.IsPresent) { return $false }
        throw [System.ArgumentException]::new("Unsupported registry path format: $RegistryPath")
    }

    try {
        [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeTakeOwnershipPrivilege")
        [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeRestorePrivilege")
        $adminSid = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid, $null)

        $grantSingleKey = {
            param([string]$RelPath)
            $ownError = $null
            $keyOwn   = $null
            try {
                $keyOwn = $baseHive.OpenSubKey(
                    $RelPath,
                    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                    [System.Security.AccessControl.RegistryRights]::TakeOwnership
                )
                if ($null -ne $keyOwn) {
                    try {
                        $aclOwn = $keyOwn.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
                        $aclOwn.SetOwner($adminSid)
                        $keyOwn.SetAccessControl($aclOwn)
                    } finally {
                        $keyOwn.Dispose()
                    }
                }
            } catch {
                $ownError = $_
            }

            $keyAcl = $baseHive.OpenSubKey(
                $RelPath,
                [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                ([System.Security.AccessControl.RegistryRights]::ReadPermissions -bor [System.Security.AccessControl.RegistryRights]::ChangePermissions)
            )
            if ($null -eq $keyAcl) {
                if ($null -ne $ownError) { throw $ownError.Exception }
                throw [System.IO.IOException]::new("Registry key not found: $RelPath")
            }

            try {
                $acl = $keyAcl.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
                $rule = New-Object System.Security.AccessControl.RegistryAccessRule(
                    $adminSid,
                    [System.Security.AccessControl.RegistryRights]::FullControl,
                    ([System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit),
                    [System.Security.AccessControl.PropagationFlags]::None,
                    [System.Security.AccessControl.AccessControlType]::Allow
                )
                $acl.SetAccessRule($rule)
                $keyAcl.SetAccessControl($acl)
            } finally {
                $keyAcl.Dispose()
            }
        }

        & $grantSingleKey $subKeyPath

        if ($Recursive.IsPresent) {
            $stack = [System.Collections.Generic.Stack[string]]::new()
            $stack.Push($subKeyPath)
            while ($stack.Count -gt 0) {
                $curRel  = $stack.Pop()
                $enumKey = $baseHive.OpenSubKey($curRel, $false)
                if ($null -eq $enumKey) { continue }
                try {
                    foreach ($childName in $enumKey.GetSubKeyNames()) {
                        $childRel = "$curRel\$childName"
                        try {
                            & $grantSingleKey $childRel
                            $stack.Push($childRel)
                        } catch {
                            # Volatile or kernel-locked child subkey; subsequent deletion step surfaces any hard failure
                            $null = $_
                        }
                    }
                } finally {
                    $enumKey.Dispose()
                }
            }
        }

        if ($PassThru.IsPresent) { return $true }
    } catch {
        if ($PassThru.IsPresent) { return $false }
        throw
    }
}

function Set-ProtectedServiceStart {
    param(
        [Parameter(Mandatory=$true)][string]$ServiceName,
        [Parameter(Mandatory=$true)][int]$StartValue,
        [switch]$StartService,
        [string]$Module = ""
    )
    $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
    if (-not (Test-Path -LiteralPath $regPath)) { return }

    $startFlag = if ($StartService.IsPresent) { " -StartService" } else { "" }
    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        Write-UltixExpertCommand -CommandText "Set-ProtectedServiceStart -ServiceName '$ServiceName' -StartValue $StartValue$startFlag" -Module $Module
    }

    $escalatedAcl = $false
    try {
        Set-ItemProperty -LiteralPath $regPath -Name "Start" -Value $StartValue -Type DWord -Force -ErrorAction Stop
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        $escalatedAcl = $true
        try {
            Grant-UltixRegistryKeyAccess -RegistryPath $regPath
            Set-ItemProperty -LiteralPath $regPath -Name "Start" -Value $StartValue -Type DWord -Force -ErrorAction Stop
        } catch {
            if (-not [string]::IsNullOrWhiteSpace($Module)) {
                Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            }
            throw
        }
    } catch {
        if (-not [string]::IsNullOrWhiteSpace($Module)) {
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        }
        throw
    }

    # Synchronize live in-memory SCM database (services.exe) via ChangeServiceConfigW
    $scmSynced = $false
    $hasScmApi = ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("SetServiceConfigLive")))
    if ($hasScmApi) {
        $scmSynced = [WinUltix.PrivilegeEnabler]::SetServiceConfigLive($ServiceName, $StartValue, $false)
    }

    $startRequested = ($StartService.IsPresent -and $StartValue -ne 4)
    $liveStarted    = $false
    $startErrMsg    = ""

    if ($startRequested) {
        if ($hasScmApi) {
            $liveStarted = [WinUltix.PrivilegeEnabler]::SetServiceConfigLive($ServiceName, -1, $true)
        }
        if (-not $liveStarted) {
            try {
                Start-Service -Name $ServiceName -WarningAction SilentlyContinue -ErrorAction Stop
                $liveStarted = $true
            } catch {
                $startErrMsg = $_.Exception.Message
            }
        }
    }

    $aclNote   = if ($escalatedAcl) { " | ACL: TrustedInstaller Bypassed" } else { "" }
    $scmNote   = if ($scmSynced) { " | Live SCM: Synced" } else { " | Live SCM: Not Synced (Reboot required or SCM access denied)" }
    $startNote = if ($startRequested) {
        if ($liveStarted) { " | Started" } else { " | Start Failed: $startErrMsg" }
    } else {
        ""
    }
    $exitCode  = if ($scmSynced -and (-not $startRequested -or $liveStarted)) { 0 } else { 1 }

    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        Write-UltixExpertResult -OutputText "$ServiceName -> Start=$StartValue$scmNote$startNote$aclNote" -ExitCode $exitCode -Module $Module
    }
    if ($exitCode -ne 0) {
        if (-not $scmSynced) {
            Write-GUI "    [!] ${ServiceName}: Registry Start=$StartValue saved, but live SCM sync failed (reboot required or PPL-protected)."
            Set-UltixRebootRequired -Reason "Services ($ServiceName)"
        }
        if ($startRequested -and -not $liveStarted) {
            Write-GUI "    [!] ${ServiceName}: Failed to start service ($startErrMsg)."
        }
    }
}

function Stop-UltixService {
    param(
        [Parameter(Mandatory=$true)][string]$ServiceName,
        [switch]$IncludePerUserInstances,
        [string]$Module = "",
        [switch]$PassThru
    )
    $targets = [System.Collections.Generic.List[object]]::new()
    try {
        $mainSvc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
        if ($null -ne $mainSvc) { $targets.Add($mainSvc) }
        if ($IncludePerUserInstances.IsPresent) {
            foreach ($subSvc in @(Get-Service -Name "${ServiceName}_*" -ErrorAction SilentlyContinue)) {
                $targets.Add($subSvc)
            }
        }
        if ($targets.Count -eq 0) {
            if ($PassThru.IsPresent) { return $true }
            return
        }

        $runningTargets = @($targets | Where-Object { $_.Status -ne 'Stopped' })
        if ($runningTargets.Count -eq 0) {
            if ($PassThru.IsPresent) { return $true }
            return
        }

        if (-not [string]::IsNullOrWhiteSpace($Module)) {
            Write-UltixExpertCommand -CommandText "Stop-UltixService -ServiceName '$ServiceName'" -Module $Module
        }

        $usedScmFallback = $false
        $hasStopLive     = ($null -ne ([WinUltix.PrivilegeEnabler].GetMethod("StopServiceLive")))
        foreach ($svc in $runningTargets) {
            Stop-Service -InputObject $svc -Force -WarningAction SilentlyContinue -ErrorAction SilentlyContinue
            $svc.Refresh()
            if ($svc.Status -ne 'Stopped' -and $hasStopLive) {
                $usedScmFallback = $true
                $ctrlAccepted = [WinUltix.PrivilegeEnabler]::StopServiceLive($svc.ServiceName)
                if ($ctrlAccepted) {
                    Start-Sleep -Milliseconds 150
                    $svc.Refresh()
                    for ($waitStep = 0; $waitStep -lt 6 -and $svc.Status -eq 'StopPending'; $waitStep++) {
                        Start-Sleep -Milliseconds 150
                        $svc.Refresh()
                    }
                } else {
                    $svc.Refresh()
                }
            }
        }

        $stillActive = @($runningTargets | Where-Object { $_.Status -ne 'Stopped' })
        $allStopped  = ($stillActive.Count -eq 0)
        $exitCode    = if ($allStopped) { 0 } else { 1 }
        $finalStates = ($runningTargets | ForEach-Object { "$($_.ServiceName)=$($_.Status)" }) -join ", "
        $scmNote     = if ($usedScmFallback) { " | Live SCM ControlService" } else { "" }
        $diagNote    = if (-not $allStopped) { " | Failed to stop $($stillActive.Count)/$($runningTargets.Count) instance(s) (PPL/kernel-protected or StopPending)" } else { "" }

        if (-not [string]::IsNullOrWhiteSpace($Module)) {
            Write-UltixExpertResult -OutputText "$finalStates$scmNote$diagNote" -ExitCode $exitCode -Module $Module
        }
        if ($PassThru.IsPresent) { return $allStopped }
    } finally {
        foreach ($t in $targets) {
            if ($null -ne $t) { $t.Dispose() }
        }
    }
}

function Stop-UltixProcess {
    param(
        [Parameter(Mandatory=$true)][string[]]$Name,
        [string]$Module = "",
        [switch]$PassThru
    )
    $procs = @(Get-Process -Name $Name -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) {
        if ($PassThru.IsPresent) {
            return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true }
        }
        return 0
    }

    $killedCount = 0
    $exitedCount = 0
    $failedCount = 0
    $procNames   = ($procs | Select-Object -ExpandProperty ProcessName -Unique) -join ","
    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        Write-UltixExpertCommand -CommandText "Stop-Process -Name '$procNames' -Force" -Module $Module
    }

    try {
        foreach ($p in $procs) {
            try {
                if ($p.HasExited) {
                    $exitedCount++
                } else {
                    $p.Kill()
                    $killedCount++
                }
            } catch {
                try {
                    Stop-Process -Id $p.Id -Force -ErrorAction Stop
                    $killedCount++
                } catch {
                    $probe = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
                    if ($null -eq $probe) {
                        $exitedCount++
                    } else {
                        $probe.Dispose()
                        $failedCount++
                    }
                }
            }
        }
    } finally {
        foreach ($p in $procs) {
            if ($null -ne $p) { $p.Dispose() }
        }
    }

    $allTerminated = ($failedCount -eq 0)
    $exitCode      = if ($allTerminated) { 0 } else { 1 }
    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        if ($failedCount -gt 0) {
            $summary = "Terminated $killedCount/$($procs.Count) instance(s) ($procNames) | Failed/Denied: $failedCount"
        } elseif ($exitedCount -gt 0) {
            $summary = "Terminated $killedCount instance(s), $exitedCount already exited ($procNames)"
        } else {
            $summary = "Terminated $killedCount instance(s) ($procNames)"
        }
        Write-UltixExpertResult -OutputText $summary -ExitCode $exitCode -Module $Module
    }

    if ($PassThru.IsPresent) {
        return [PSCustomObject]@{
            Found         = $procs.Count
            Killed        = $killedCount
            Exited        = $exitedCount
            Failed        = $failedCount
            AllTerminated = $allTerminated
        }
    }
    return $killedCount
}

function Unlock-UltixTrustedInstaller {
    param([string]$Module = "CORE")
    $tiRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\TrustedInstaller"
    $tiStart   = (Get-ItemProperty -LiteralPath $tiRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
    if ($tiStart -eq 4) {
        Set-ProtectedServiceStart -ServiceName "TrustedInstaller" -StartValue 3 -Module $Module
    }
}

function Grant-UltixDirectoryAdminAccess {
    param(
        [Parameter(Mandatory=$true)][string]$TargetPath,
        [string]$Module = "CORE",
        [switch]$PassThru
    )
    if ([string]::IsNullOrWhiteSpace($TargetPath)) {
        if ($PassThru.IsPresent) { return $false }
        return
    }
    try {
        [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeTakeOwnershipPrivilege")
        [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeRestorePrivilege")
        [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeBackupPrivilege")
    } catch { }
    # 100% locale-independent ownership & ACL grant via well-known Administrators SID (*S-1-5-32-544)
    $ecOwner = Invoke-UltixExe -FilePath "icacls.exe" -Arguments @($TargetPath, "/setowner", "*S-1-5-32-544", "/T", "/C", "/Q") -Module $Module
    $ecGrant = Invoke-UltixExe -FilePath "icacls.exe" -Arguments @($TargetPath, "/grant", "*S-1-5-32-544:F", "/T", "/C", "/Q") -Module $Module
    if ($PassThru.IsPresent) {
        return ($ecOwner -eq 0 -and $ecGrant -eq 0)
    }
}

function Get-UltixPowerAcIndex {
    param(
        [Parameter(Mandatory=$true)][string]$SettingGuid,
        [string]$SubGroupGuid = "SUB_PROCESSOR",
        [switch]$IncludeHidden
    )
    $queryFlag = if ($IncludeHidden -or $SubGroupGuid -eq "SUB_PROCESSOR") { "/qh" } else { "/q" }
    $out = powercfg.exe $queryFlag SCHEME_CURRENT $SubGroupGuid $SettingGuid 2>$null
    if (-not $out) { return $null }

    # In powercfg output, the last two hex lines are always Current AC [-2] and Current DC [-1]
    $hexLines = @($out -match ':\s*(0x[0-9a-fA-F]+)\s*$')
    if ($hexLines.Count -ge 2 -and $hexLines[-2] -match '(0x[0-9a-fA-F]+)\s*$') {
        return [convert]::ToInt32($matches[1], 16)
    } elseif ($hexLines.Count -eq 1 -and $hexLines[0] -match '(0x[0-9a-fA-F]+)\s*$') {
        return [convert]::ToInt32($matches[1], 16)
    }
    return $null
}

function Update-ShellEnvironment {
    param(
        [array]$ModifiedItems = @(),
        [switch]$ForceExplorerRestart,
        [string]$Module = "CORE"
    )

    $needsExplorerRestart = $ForceExplorerRestart.IsPresent
    $needsSearchRestart   = $false

    foreach ($item in $ModifiedItems) {
        if ($null -ne $item.ActionData) {
            if ($item.ActionData.RestartShell -eq $true)  { $needsExplorerRestart = $true }
            if ($item.ActionData.RestartSearch -eq $true) { $needsSearchRestart   = $true }
        }
    }

    try {
        [void](Invoke-UltixStep -Command "[WinUltix.ShellInterop]::BroadcastShellRefresh()" -Action {
            [WinUltix.ShellInterop]::BroadcastShellRefresh()
        } -SuccessOutput "Broadcasted WM_SETTINGCHANGE & SHChangeNotify" -Module $Module)
    } catch {
        Write-GUI "    [!] Shell broadcast refresh failed: $($_.Exception.Message)"
    }

    if ($needsSearchRestart) {
        [void](Stop-UltixProcess -Name "SearchHost" -Module $Module)
        Write-GUI " -> Refreshed Windows Search UI host (SearchHost.exe)."
    }

    if ($needsExplorerRestart) {
        Write-GUI " -> Policy change requires shell reload. Restarting explorer.exe..."
        [void](Stop-UltixProcess -Name "explorer" -Module $Module)
        Start-Sleep -Milliseconds 400
        $expProcs = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
        if ($expProcs.Count -eq 0) {
            try {
                [void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
                    Start-Process -FilePath "explorer.exe" -ErrorAction Stop
                } -SuccessOutput "Explorer shell restarted" -Module $Module)
            } catch {
                Write-GUI "    [!] Failed to restart explorer.exe: $($_.Exception.Message)"
            }
        } else {
            foreach ($ep in $expProcs) { if ($null -ne $ep) { $ep.Dispose() } }
        }
    } else {
        Write-GUI " -> Shell & Taskbar refreshed live via Win32 WM_SETTINGCHANGE / SHChangeNotify."
    }
}

function Format-UltixDeviceName {
    param([AllowEmptyString()][string]$RawName)
    if ([string]::IsNullOrWhiteSpace($RawName)) { return "" }
    $clean = $RawName.Trim()

    # 100% locale-independent canonical normalization for standard Windows inbox .inf tokens
    if ($clean -match '^@([^,;]+),([^;]+);(.+)$') {
        $infFile  = $matches[1].Trim().ToLowerInvariant()
        $infToken = $matches[2].Trim().ToLowerInvariant()
        $restPart = $matches[3].Trim()

        switch ($infFile) {
            "usbxhci.inf" {
                if ($restPart -match ';\(([^,]+),([^,]+),([^)]+)\)\s*$') {
                    return "$($matches[1].Trim()) USB $($matches[2].Trim()) eXtensible Host Controller - $($matches[3].Trim()) (Microsoft)"
                }
            }
            "hdaudbus.inf" { return "High Definition Audio Controller" }
            "hdaudio.inf"  { return "High Definition Audio Device" }
            "stornvme.inf" { return "Standard NVM Express Controller" }
            "mshdc.inf" {
                if ($infToken -match 'storahci|ahci') { return "Standard SATA AHCI Controller" }
            }
            "usb.inf" {
                if ($infToken -match 'composite') { return "USB Composite Device" }
            }
            "input.inf" {
                if ($infToken -match 'hid\.devicedesc') { return "USB Input Device" }
            }
            "keyboard.inf" {
                if ($infToken -match 'hid\.keyboarddevice') { return "HID Keyboard Device" }
            }
            "msmouse.inf" {
                if ($infToken -match 'hid\.mousedevice') { return "HID-compliant mouse" }
            }
            "hidclass.inf" { return "HID-compliant device" }
            "hidserv.inf"  { return "HID-compliant consumer control device" }
            "usbhub3.inf" {
                if ($infToken -match 'usb30hub') { return "Generic SuperSpeed USB Hub" }
                if ($infToken -match 'usb20hub') { return "Generic USB Hub" }
            }
        }
        $clean = $restPart
    }

    # Resolve parameterized INF templates like '%1 USB %2 eXtensible Host Controller - %3 (Microsoft);(Intel(R),3.0,1.0)'
    $lastSemi = $clean.LastIndexOf(';')
    if ($lastSemi -gt 0 -and $lastSemi -lt ($clean.Length - 1)) {
        $basePart = $clean.Substring(0, $lastSemi).Trim()
        $paramRaw = $clean.Substring($lastSemi + 1).Trim()
        if ($paramRaw.StartsWith("(") -and $paramRaw.EndsWith(")") -and $paramRaw.Length -gt 2) {
            $paramRaw = $paramRaw.Substring(1, $paramRaw.Length - 2).Trim()
        }

        if (-not [string]::IsNullOrWhiteSpace($paramRaw)) {
            $paramList = @($paramRaw.Split(','))
            if ($basePart -match '%\d+') {
                for ($i = 0; $i -lt $paramList.Count; $i++) {
                    $token = "%$($i + 1)"
                    $basePart = $basePart.Replace($token, $paramList[$i].Trim())
                }
                $clean = $basePart.Trim()
            } else {
                if ($basePart -notmatch [regex]::Escape($paramRaw)) {
                    $clean = "$basePart ($paramRaw)"
                } else {
                    $clean = $basePart
                }
            }
        }
    }
    return $clean.Trim()
}

# ------------------------------------------
# 2. EXPERT CONSOLE STREAMERS & AUDITED SYSTEM WRAPPERS
# ------------------------------------------
function Write-UltixExpertCommand {
    param(
        [Parameter(Mandatory=$true)][string]$CommandText,
        [string]$Module = "CORE"
    )
    if (-not [WinUltix.ExpertConsole]::IsVisible) { return }
    $ts = [DateTime]::Now.ToString("HH:mm:ss")
    $modPadded = "[$Module]".PadRight(15)
    # 93 = Bright Yellow/Amber for executed commands
    [WinUltix.ExpertConsole]::WriteLine("[$ts] $modPadded > $CommandText", "93")
}

function Write-UltixExpertResult {
    param(
        [AllowEmptyString()][string]$OutputText,
        [int]$ExitCode = 0,
        [string]$Module = "CORE"
    )
    if (-not [WinUltix.ExpertConsole]::IsVisible) { return }
    $ts = [DateTime]::Now.ToString("HH:mm:ss")
    $modPad = " " * 15
    $color = if ($ExitCode -eq 0) { "90" } else { "91" }
    $cleanOut = if ([string]::IsNullOrWhiteSpace($OutputText)) { "OK (No stdout)" } else { $OutputText.Trim() }
    # Exact 29-char prefix alignment matching command column
    [WinUltix.ExpertConsole]::WriteLine("[$ts] $modPad|-> [EXIT: $ExitCode] $cleanOut", $color)
}

function Set-UltixRegValue {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Name = "",
        [Parameter(Mandatory=$true)]$Value,
        [string]$Type = "DWord",
        [string]$Module = "CORE"
    )
    $isDefaultVal = ($Name -eq "" -or $Name -eq "(Default)")
    $fmtVal = if ($Type -eq "Binary" -and $Value -is [byte[]]) {
        $hexPreview = ($Value | Select-Object -First 4 | ForEach-Object { "0x{0:X2}" -f $_ }) -join ","
        if ($Value.Length -gt 4) { "[byte[]]($hexPreview,..[$($Value.Length)B])" } else { "[byte[]]($hexPreview)" }
    } elseif ($Type -eq "MultiString" -and $Value -is [array]) {
        "@(" + (($Value | ForEach-Object { "'$_'" }) -join ",") + ")"
    } elseif ($Type -in @("String", "ExpandString") -or $isDefaultVal) {
        "'$(([string]$Value).Replace("'", "''"))'"
    } else {
        "$Value"
    }

    if ($isDefaultVal) {
        Write-UltixExpertCommand -CommandText "Set-Item -LiteralPath '$Path' -Value $fmtVal -Force" -Module $Module
    } else {
        Write-UltixExpertCommand -CommandText "Set-ItemProperty -LiteralPath '$Path' -Name '$Name' -Value $fmtVal -Type $Type -Force" -Module $Module
    }

    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            New-Item -Path $Path -Force -ErrorAction Stop | Out-Null
        }

        if ($isDefaultVal) {
            Set-Item -LiteralPath $Path -Value ([string]$Value) -Force -ErrorAction Stop | Out-Null
            Write-UltixExpertResult -OutputText "(Default) = '$Value'" -ExitCode 0 -Module $Module
        } else {
            $writeVal = $Value
            if ($Type -eq "DWord" -and ($writeVal -is [long] -or $writeVal -is [uint32] -or $writeVal -is [uint64]) -and $writeVal -gt [int]::MaxValue -and $writeVal -le [uint32]::MaxValue) {
                $writeVal = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$writeVal), 0)
            }
            Set-ItemProperty -LiteralPath $Path -Name $Name -Value $writeVal -Type $Type -Force -ErrorAction Stop | Out-Null
            Write-UltixExpertResult -OutputText "$Name = $fmtVal ($Type)" -ExitCode 0 -Module $Module
        }
    } catch {
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    }
}

function Remove-UltixRegItem {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Name = "",
        [switch]$IgnoreMissing,
        [string]$Module = "CORE"
    )
    $isKeyDelete = [string]::IsNullOrEmpty($Name)
    if (-not (Test-Path -LiteralPath $Path)) {
        if ($IgnoreMissing.IsPresent) { return }
    }

    if ($isKeyDelete) {
        Write-UltixExpertCommand -CommandText "Remove-Item -LiteralPath '$Path' -Recurse -Force" -Module $Module
    } else {
        Write-UltixExpertCommand -CommandText "Remove-ItemProperty -LiteralPath '$Path' -Name '$Name' -Force" -Module $Module
    }

    try {
        if ($isKeyDelete) {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop | Out-Null
            Write-UltixExpertResult -OutputText "Deleted key: $Path" -ExitCode 0 -Module $Module
        } else {
            Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop | Out-Null
            Write-UltixExpertResult -OutputText "Deleted value: $Name" -ExitCode 0 -Module $Module
        }
    } catch [System.Management.Automation.PSArgumentException], [System.Management.Automation.ItemNotFoundException] {
        if ($IgnoreMissing.IsPresent) {
            Write-UltixExpertResult -OutputText "Already absent (No-op)" -ExitCode 0 -Module $Module
            return
        }
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    } catch {
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    }
}

function Invoke-UltixExe {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$Module = "CORE"
    )
    $argLine = ($Arguments | ForEach-Object {
        if ($_ -eq "") {
            '""'
        } elseif ($_ -match '\s' -and $_ -notmatch '^".*"$') {
            $safeArg = $_ -replace '\\+$', '$0$0'
            "`"$safeArg`""
        } else {
            $_
        }
    }) -join " "
    Write-UltixExpertCommand -CommandText "$FilePath $argLine".Trim() -Module $Module

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $argLine
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -eq $proc) {
            throw [System.InvalidOperationException]::new("Process failed to start: $FilePath")
        }
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $stdout = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $ec = $proc.ExitCode

        $rawMsg = if ($ec -ne 0 -and -not [string]::IsNullOrWhiteSpace($stderr)) {
            $stderr
        } elseif (-not [string]::IsNullOrWhiteSpace($stdout)) {
            $stdout
        } else {
            $stderr
        }

        $cleanOut = ($rawMsg -replace '\x00', '' -replace '\s+', ' ').Trim()
        if ($cleanOut.Length -gt 180) { $cleanOut = $cleanOut.Substring(0, 177) + "..." }

        Write-UltixExpertResult -OutputText $cleanOut -ExitCode $ec -Module $Module
        return $ec
    } catch {
        $errMsg = $_.Exception.Message
        if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
            $errMsg = $_.Exception.InnerException.Message
        }
        Write-UltixExpertResult -OutputText "Process launch failed ($FilePath): $errMsg" -ExitCode 1 -Module $Module
        throw
    } finally {
        if ($null -ne $proc) { $proc.Dispose() }
    }
}

function Invoke-UltixStep {
    param(
        [Parameter(Mandatory=$true)][string]$Command,
        [Parameter(Mandatory=$true)][scriptblock]$Action,
        [string]$SuccessOutput = "Completed",
        [string]$Module = "CORE"
    )
    Write-UltixExpertCommand -CommandText $Command -Module $Module
    try {
        $res = & $Action
        $msg = if ($res -is [string] -and -not [string]::IsNullOrWhiteSpace($res)) {
            ($res -replace '\s+', ' ').Trim()
        } else {
            $SuccessOutput
        }
        Write-UltixExpertResult -OutputText $msg -ExitCode 0 -Module $Module
        if ($null -ne $res) { return $res }
    } catch {
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    }
}

# ------------------------------------------
# 3. ZERO-WMI DNS CATALOG & ACTIVE NETWORK ADAPTER RESOLVER
# ------------------------------------------
function Get-UltixDnsCatalog {
    return [ordered]@{
        "Quad9 (9.9.9.9)" = @{
            IPv4     = @("9.9.9.9", "149.112.112.112")
            IPv6     = @("2620:fe::fe", "2620:fe::9")
            Template = "https://dns.quad9.net/dns-query"
            Badge    = "[SECURITY | CH]"
            Category = "Security"
            Summary  = "Blocks malware, phishing & C2 domains (Swiss non-profit, DNSSEC, zero-log)."
        }
        "Cloudflare (1.1.1.1)" = @{
            IPv4     = @("1.1.1.1", "1.0.0.1")
            IPv6     = @("2606:4700:4700::1111", "2606:4700:4700::1001")
            Template = "https://cloudflare-dns.com/dns-query"
            Badge    = "[FAST | UNFILTERED]"
            Category = "Standard"
            Summary  = "Unfiltered ultra-low latency global Anycast resolver (no content blocking)."
        }
        "Cloudflare Security (1.1.1.2)" = @{
            IPv4     = @("1.1.1.2", "1.0.0.2")
            IPv6     = @("2606:4700:4700::1112", "2606:4700:4700::1002")
            Template = "https://security.cloudflare-dns.com/dns-query"
            Badge    = "[SECURITY]"
            Category = "Security"
            Summary  = "Fast Anycast resolver with automatic malware & phishing domain blocking."
        }
        "Cloudflare Family (1.1.1.3)" = @{
            IPv4     = @("1.1.1.3", "1.0.0.3")
            IPv6     = @("2606:4700:4700::1113", "2606:4700:4700::1003")
            Template = "https://family.cloudflare-dns.com/dns-query"
            Badge    = "[PARENTAL | 18+]"
            Category = "Parental"
            Summary  = "Parental Control: blocks malware, phishing and adult (18+) websites."
        }
        "AdGuard (94.140.14.14)" = @{
            IPv4     = @("94.140.14.14", "94.140.15.15")
            IPv6     = @("2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff")
            Template = "https://dns.adguard-dns.com/dns-query"
            Badge    = "[ADBLOCK]"
            Category = "AdBlock"
            Summary  = "System-wide DNS blocking of ads, trackers, telemetry and phishing domains."
        }
        "AdGuard Family (94.140.14.15)" = @{
            IPv4     = @("94.140.14.15", "94.140.15.16")
            IPv6     = @("2a10:50c0::bad1:ff", "2a10:50c0::bad2:ff")
            Template = "https://family.adguard-dns.com/dns-query"
            Badge    = "[PARENTAL | ADS+18+]"
            Category = "Parental"
            Summary  = "Parental Control: blocks ads, trackers, adult (18+) & enforces SafeSearch."
        }
        "DNS4EU Protective (86.54.11.1)" = @{
            IPv4     = @("86.54.11.1", "86.54.11.201")
            IPv6     = @("2a13:1001::86:54:11:1", "2a13:1001::86:54:11:201")
            Template = "https://protective.joindns4.eu/dns-query"
            Badge    = "[SECURITY | EU]"
            Category = "Security"
            Summary  = "EU sovereign GDPR resolver: blocks malware, phishing & C2 domains."
        }
        "DNS4EU AdBlock (86.54.11.13)" = @{
            IPv4     = @("86.54.11.13", "86.54.11.213")
            IPv6     = @("2a13:1001::86:54:11:13", "2a13:1001::86:54:11:213")
            Template = "https://noads.joindns4.eu/dns-query"
            Badge    = "[ADBLOCK | EU]"
            Category = "AdBlock"
            Summary  = "EU GDPR resolver: blocks malware, phishing, web/app ads & trackers."
        }
        "DNS4EU Child (86.54.11.12)" = @{
            IPv4     = @("86.54.11.12", "86.54.11.212")
            IPv6     = @("2a13:1001::86:54:11:12", "2a13:1001::86:54:11:212")
            Template = "https://child.joindns4.eu/dns-query"
            Badge    = "[PARENTAL | EU 18+]"
            Category = "Parental"
            Summary  = "EU Parental Control: blocks malware, explicit (18+), violence & drug sites."
        }
        "DNS4EU Child+Ads (86.54.11.11)" = @{
            IPv4     = @("86.54.11.11", "86.54.11.211")
            IPv6     = @("2a13:1001::86:54:11:11", "2a13:1001::86:54:11:211")
            Template = "https://child-noads.joindns4.eu/dns-query"
            Badge    = "[PARENTAL | EU ALL]"
            Category = "Parental"
            Summary  = "EU Full Filter: blocks malware, ads/trackers, 18+, violence & drug sites."
        }
        "Control D Ads+Malware (76.76.2.2)" = @{
            IPv4     = @("76.76.2.2", "76.76.10.2")
            IPv6     = @("2606:1a40::2", "2606:1a40:1::2")
            Template = "https://freedns.controld.com/p2"
            Badge    = "[ADBLOCK]"
            Category = "AdBlock"
            Summary  = "Global Anycast DNS blocking malware, ads & tracking domains (DNSSEC, no ECS)."
        }
        "Control D Family (76.76.2.4)" = @{
            IPv4     = @("76.76.2.4", "76.76.10.4")
            IPv6     = @("2606:1a40::4", "2606:1a40:1::4")
            Template = "https://freedns.controld.com/family"
            Badge    = "[PARENTAL | ADS+18+]"
            Category = "Parental"
            Summary  = "Parental Control: blocks malware, ads, trackers, adult (18+) & drug sites."
        }
        "CleanBrowsing Family (185.228.168.168)" = @{
            IPv4     = @("185.228.168.168", "185.228.169.168")
            IPv6     = @("2a0d:2a00:1::", "2a0d:2a00:2::")
            Template = "https://doh.cleanbrowsing.org/doh/family-filter/"
            Badge    = "[PARENTAL | STRICT]"
            Category = "Parental"
            Summary  = "Strict Parental Filter: blocks 18+, proxies/VPNs, mixed-content & SafeSearch."
        }
        "OpenDNS (208.67.222.222)" = @{
            IPv4     = @("208.67.222.222", "208.67.220.220")
            IPv6     = @("2620:119:35::35", "2620:119:53::53")
            Template = "https://doh.opendns.com/dns-query"
            Badge    = "[SECURITY | CISCO]"
            Category = "Security"
            Summary  = "Cisco Umbrella Home resolver blocking phishing & known malicious domains."
        }
        "OpenDNS Family (208.67.222.123)" = @{
            IPv4     = @("208.67.222.123", "208.67.220.123")
            IPv6     = @()
            Template = "https://doh.familyshield.opendns.com/dns-query"
            Badge    = "[PARENTAL | IPv4]"
            Category = "Parental"
            Summary  = "Cisco FamilyShield: blocks adult (18+), proxies & phishing (IPv4-only)."
        }
        "Google (8.8.8.8)" = @{
            IPv4     = @("8.8.8.8", "8.8.4.4")
            IPv6     = @("2001:4860:4860::8888", "2001:4860:4860::8844")
            Template = "https://dns.google/dns-query"
            Badge    = "[FAST | UNFILTERED]"
            Category = "Standard"
            Summary  = "Unfiltered Google Public DNS (high availability, DNSSEC, no parental filter)."
        }
        "Default (DHCP)" = @{
            IPv4     = @()
            IPv6     = @()
            Template = ""
            Badge    = "[ISP / ROUTER]"
            Category = "Dhcp"
            Summary  = "Reverts all active adapters to router/ISP DHCP DNS and clears DoH locks."
        }
    }
}

function Format-UltixDnsDescription {
    param([AllowEmptyString()][string]$Provider)
    $catalog = Get-UltixDnsCatalog
    if ([string]::IsNullOrWhiteSpace($Provider) -or -not $catalog.Contains($Provider)) {
        return "Select a hardened or parental-control DNS profile, then click Apply DNS."
    }

    $cfg = $catalog[$Provider]
    if ($cfg.Category -eq "Dhcp") {
        return "[DNS] $Provider $($cfg.Badge)`r`n$($cfg.Summary)`r`nClears static IPv4/IPv6 NameServer entries & Dnscache DoH policies on all active NICs."
    }

    $v4Text = ($cfg.IPv4 -join ", ")
    $v6Text = if (@($cfg.IPv6).Count -gt 0) { ($cfg.IPv6 -join ", ") } else { "Not offered (IPv4-only; disable DHCPv6 if needed)" }
    return "[DNS] $Provider $($cfg.Badge) - $($cfg.Summary)`r`nIPv4: $v4Text | IPv6: $v6Text`r`nDoH : $($cfg.Template)"
}

function Get-UltixActiveNetworkAdapters {
    $dnsCatalog = Get-UltixDnsCatalog
    $ipToProvider = @{}
    foreach ($kvp in $dnsCatalog.GetEnumerator()) {
        foreach ($ip in @($kvp.Value.IPv4)) {
            if (-not [string]::IsNullOrWhiteSpace($ip)) { $ipToProvider[$ip] = $kvp.Key }
        }
    }

    $adapters = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne [System.Net.NetworkInformation.OperationalStatus]::Up) { continue }
        if ($nic.NetworkInterfaceType -eq [System.Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }

        try {
            $ipProps = $nic.GetIPProperties()
            if ($null -eq $ipProps) { continue }
            $validGw = @($ipProps.GatewayAddresses | Where-Object { $_.Address.ToString() -notin @("0.0.0.0", "::") })
            if ($validGw.Count -eq 0) { continue }

            $v4Props = $ipProps.GetIPv4Properties()
            if ($null -eq $v4Props -or $v4Props.Index -le 0) { continue }

            $v4Addrs = [System.Collections.Generic.List[string]]::new()
            $v6Addrs = [System.Collections.Generic.List[string]]::new()
            foreach ($dnsIp in $ipProps.DnsAddresses) {
                if ($dnsIp.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) {
                    $v4Addrs.Add($dnsIp.ToString())
                } elseif ($dnsIp.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6 -and -not $dnsIp.IsIPv6SiteLocal) {
                    $v6Addrs.Add($dnsIp.ToString())
                }
            }

            $ifGuid     = [string]$nic.Id
            $v4RegKey   = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$ifGuid"
            $v6RegKey   = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$ifGuid"
            $staticNs   = [string](Get-ItemProperty -LiteralPath $v4RegKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
            $staticNsV6 = [string](Get-ItemProperty -LiteralPath $v6RegKey -Name "NameServer" -ErrorAction SilentlyContinue).NameServer
            $primaryV4  = if ($v4Addrs.Count -gt 0) { $v4Addrs[0] } else { "" }

            $providerName = if ([string]::IsNullOrWhiteSpace($staticNs)) {
                "Default (DHCP)"
            } elseif ($ipToProvider.ContainsKey($primaryV4)) {
                $ipToProvider[$primaryV4]
            } else {
                "Custom"
            }

            $isDohActive = $false
            if (-not [string]::IsNullOrWhiteSpace($ifGuid) -and -not [string]::IsNullOrWhiteSpace($primaryV4)) {
                $dohKey = "HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\$ifGuid\DohInterfaceSettings\Doh\$primaryV4"
                $flags  = (Get-ItemProperty -LiteralPath $dohKey -Name "DohFlags" -ErrorAction SilentlyContinue).DohFlags
                if ($null -ne $flags -and ($flags -band 1) -eq 1) { $isDohActive = $true }
            }

            $adapters.Add([PSCustomObject]@{
                InterfaceIndex   = [int]$v4Props.Index
                InterfaceGuid    = $ifGuid
                InterfaceName    = [string]$nic.Description
                InterfaceAlias   = [string]$nic.Name
                DnsV4            = @($v4Addrs)
                DnsV6            = @($v6Addrs)
                PrimaryV4        = $primaryV4
                StaticNameServer = $staticNs
                StaticNameServerV6 = $staticNsV6
                ProviderName     = $providerName
                IsDohActive      = $isDohActive
            })
        } catch { }
    }
    return @($adapters)
}

# ------------------------------------------
# 4. ASYNCHRONOUS RUNSPACE ENGINE & AUDIT DISPATCHER
# ------------------------------------------
function Invoke-AsyncTask {
    param(
        [Parameter(Mandatory=$true)][scriptblock]$ScriptBlock,
        [array]$Arguments = @(),
        [Parameter(Mandatory=$true)][scriptblock]$OnComplete,
        [scriptblock]$OnError = $null,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [int]$PollIntervalMs = 150
    )

    # Re-entrancy guard: if already executing inside a background Runspace, run synchronously without resetting outer progress
    if ($null -ne $UltixSync) {
        $prevLock = $UltixSync.LockProgress
        $prevProg = $UltixSync.Progress
        $UltixSync.LockProgress = $true
        try {
            $nestedOut = & $ScriptBlock @Arguments
            if ($null -ne $OnComplete) { & $OnComplete $nestedOut }
        } catch {
            $errDetail = $_.Exception.Message
            if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
                $errDetail = $_.Exception.InnerException.Message
            }
            if ($null -ne $UltixSync.NestedErrors) {
                $UltixSync.NestedErrors.Enqueue($errDetail)
            }
            Write-GUI "  [ERROR] Nested task failed: $errDetail"
            Write-UltixExpertResult -OutputText "Nested task failed: $errDetail" -ExitCode 1 -Module "CORE"
            if ($null -ne $OnError) {
                & $OnError $errDetail
            }
        } finally {
            $UltixSync.LockProgress = $prevLock
            $UltixSync.Progress     = $prevProg
        }
        return
    }

    foreach ($ctrl in $ControlsToDisable) {
        if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $false }
    }

    $syncContext = [hashtable]::Synchronized(@{
        Logs             = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        RebootReasons    = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        NestedErrors     = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        Progress         = -1
        LockProgress     = $false
        TrackFailureLogs = $false
        TrackedFailures  = 0
    })

    # Pre-hydrate toolkit functions into isolated Runspace InitialSessionState
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $fnRoster = if ($null -ne $Global:UltixToolkitFunctions -and $Global:UltixToolkitFunctions.Count -gt 0) {
        $Global:UltixToolkitFunctions
    } else {
        @("Get-UltixUserProfiles", "Get-UltixFastSize", "Set-ProtectedServiceStart", "Get-UltixPowerAcIndex")
    }

    foreach ($fnName in $fnRoster) {
        if ($fnName -in @("Write-GUI", "Update-Progress", "Show-Description", "Restore-Log", "Set-UltixRebootRequired")) { continue }
        $cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction SilentlyContinue
        if ($null -ne $cmd) {
            $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList $fnName, $cmd.Definition))
        }
    }

    # Inject thread-safe UI shims so any helper calling Write-GUI / Update-Progress / Set-UltixRebootRequired inside a Runspace routes through $UltixSync
    $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Write-GUI", 'param([AllowEmptyString()][string]$Message, [switch]$DeferUpdate) if ($null -ne $UltixSync -and -not [string]::IsNullOrWhiteSpace($Message)) { $UltixSync.Logs.Enqueue($Message) }'))
    $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Update-Progress", 'param([int]$Percent) if ($null -ne $UltixSync -and -not $UltixSync.LockProgress) { $UltixSync.Progress = $Percent }'))
    $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Set-UltixRebootRequired", 'param([string]$Reason = "Pending Changes") if ($null -ne $UltixSync -and $null -ne $UltixSync.RebootReasons) { $UltixSync.RebootReasons.Enqueue($Reason) }'))

    if ($null -eq $global:UltixActiveTasks) {
        $global:UltixActiveTasks = [System.Collections.Generic.List[hashtable]]::new()
    }

    $runspace  = $null
    $ps        = $null
    $timer     = $null
    $taskEntry = $null

    try {
        $runspace = [runspacefactory]::CreateRunspace($iss)
        $runspace.ApartmentState = "STA"
        $runspace.ThreadOptions  = "ReuseThread"
        $runspace.Open()
        $runspace.SessionStateProxy.SetVariable("UltixSync", $syncContext)
        $runspace.SessionStateProxy.SetVariable("AppVersion", $Global:AppVersion)
        $runspace.SessionStateProxy.SetVariable("ScriptDir", $ScriptDir)

        $ps = [powershell]::Create()
        $ps.Runspace = $runspace
        [void]$ps.AddScript($ScriptBlock)
        foreach ($arg in $Arguments) {
            [void]$ps.AddArgument($arg)
        }

        $asyncResult = $ps.BeginInvoke()

        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = $PollIntervalMs
        $taskEntry = @{
            PS           = $ps
            Runspace     = $runspace
            AsyncResult  = $asyncResult
            Controls     = $ControlsToDisable
            OnComplete   = $OnComplete
            OnError      = $OnError
            SyncContext  = $syncContext
            Timer        = $timer
            LastProgress = -1
        }
        $timer.Tag = $taskEntry
        [void]$global:UltixActiveTasks.Add($taskEntry)
    } catch {
        if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
        if ($null -ne $runspace) { try { $runspace.Close(); $runspace.Dispose() } catch { } }
        foreach ($ctrl in $ControlsToDisable) {
            if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
        }
        Write-GUI "  [ERROR] Failed to initialize background Runspace: $($_.Exception.Message)"
        return
    }

    $timer.Add_Tick({
        $state = $this.Tag
        $sync  = $state.SyncContext

        $dequeuedAny = $false
        $logLine = $null
        while ($sync.Logs.TryDequeue([ref]$logLine)) {
            if ($sync.TrackFailureLogs -and
                $logLine -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
                $logLine -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
                $sync.TrackedFailures++
            }
            Write-GUI -Message $logLine -DeferUpdate
            $dequeuedAny = $true
        }
        if ($dequeuedAny -and $null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
            $global:infoBox.ScrollToCaret()
            $global:infoBox.Update()
        }

        $rbReason = $null
        while ($sync.RebootReasons.TryDequeue([ref]$rbReason)) {
            Set-UltixRebootRequired -Reason $rbReason
        }

        if (-not $sync.LockProgress -and $sync.Progress -ge 0 -and $sync.Progress -ne $state.LastProgress) {
            $state.LastProgress = $sync.Progress
            Update-Progress $sync.Progress
        }

        if (-not $state.AsyncResult.IsCompleted) { return }

        $this.Stop()
        $taskOutput    = $null
        $taskError     = $null
        $nonTermErrors = [System.Collections.Generic.List[string]]::new()

        try {
            $taskOutput = $state.PS.EndInvoke($state.AsyncResult)
        } catch {
            $taskError = $_
        } finally {
            if ($state.PS.HadErrors -and $state.PS.Streams.Error.Count -gt 0) {
                foreach ($errRec in $state.PS.Streams.Error) {
                    $errMsg = if ($null -ne $errRec.Exception -and -not [string]::IsNullOrWhiteSpace($errRec.Exception.Message)) {
                        $errRec.Exception.Message
                    } else {
                        [string]$errRec
                    }
                    if (-not [string]::IsNullOrWhiteSpace($errMsg)) {
                        $nonTermErrors.Add($errMsg)
                    }
                }
            }
            $dequeuedFinal = $false
            while ($sync.Logs.TryDequeue([ref]$logLine)) {
                if ($sync.TrackFailureLogs -and
                    $logLine -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
                    $logLine -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
                    $sync.TrackedFailures++
                }
                Write-GUI -Message $logLine -DeferUpdate
                $dequeuedFinal = $true
            }
            $rbReasonFinal = $null
            while ($sync.RebootReasons.TryDequeue([ref]$rbReasonFinal)) {
                Set-UltixRebootRequired -Reason $rbReasonFinal
            }
            if ($dequeuedFinal -and $null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
                $global:infoBox.ScrollToCaret()
                $global:infoBox.Update()
            }
            if ($null -ne $global:UltixActiveTasks) {
                [void]$global:UltixActiveTasks.Remove($state)
            }
            $state.PS.Dispose()
            $state.Runspace.Close()
            $state.Runspace.Dispose()
            $this.Dispose()
            foreach ($ctrl in $state.Controls) {
                if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
            }
        }

        if ($nonTermErrors.Count -gt 0) {
            if ($sync.TrackFailureLogs) {
                $sync.TrackedFailures += $nonTermErrors.Count
            }
            $maxShow = [math]::Min(10, $nonTermErrors.Count)
            for ($eIdx = 0; $eIdx -lt $maxShow; $eIdx++) {
                $eLine = ($nonTermErrors[$eIdx] -replace '\s+', ' ').Trim()
                Write-GUI "  [ERROR] Non-terminating error: $eLine"
                Write-UltixExpertResult -OutputText "Non-terminating error: $eLine" -ExitCode 1 -Module "CORE"
            }
            if ($nonTermErrors.Count -gt $maxShow) {
                $extraCnt = $nonTermErrors.Count - $maxShow
                Write-GUI "  [ERROR] ... and $extraCnt additional non-terminating error(s) suppressed."
                Write-UltixExpertResult -OutputText "$extraCnt additional non-terminating error(s) suppressed" -ExitCode 1 -Module "CORE"
            }
        }

        if ($null -ne $taskError) {
            Update-Progress 0
            $errDetail = $taskError.Exception.Message
            if ($null -ne $taskError.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($taskError.Exception.InnerException.Message)) {
                $errDetail = $taskError.Exception.InnerException.Message
            }
            Write-GUI "  [ERROR] Background task failed: $errDetail"
            Write-UltixExpertResult -OutputText "Background task failed: $errDetail" -ExitCode 1 -Module "CORE"
            if ($null -ne $state.OnError) {
                & $state.OnError $errDetail
            }
            return
        }

        if ($null -ne $state.OnComplete) {
            & $state.OnComplete $taskOutput
        }
    })

    $timer.Start()
}

function Invoke-UltixAuditFlow {
    param(
        [Parameter(Mandatory=$true)][string]$ScannerFunction,
        [array]$ScannerArguments = @(),
        [Parameter(Mandatory=$true)][string]$AuditLabel,
        [string]$ModalTitle = "",
        [string]$ModalDescription = "",
        [string]$ExecutorFunction = "",
        [hashtable]$ExecutorExtraParams = @{},
        [scriptblock]$PostExecuteScript = $null,
        [System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [switch]$AuditOnly,
        [switch]$EnableRevert,
        [switch]$SkipModalIfClean,
        [string]$AuditPrefix = "Detected"
    )

    if ($AuditOnly) {
        Write-GUI "--- AUDIT: $AuditLabel (Background Thread) ---"
    } else {
        Write-GUI " -> Scanning $AuditLabel (Background Thread)..."
    }
    Update-Progress 5

    $sb          = (Get-Command -Name $ScannerFunction).ScriptBlock
    $isAuditOnly = $AuditOnly.IsPresent
    $skipClean   = $SkipModalIfClean.IsPresent
    $useRevert   = $EnableRevert.IsPresent

    Invoke-AsyncTask -ScriptBlock $sb -Arguments $ScannerArguments -ControlsToDisable $ControlsToDisable -OnComplete ({
        param($output)
        Update-Progress 0
        [array]$auditData = @($output | Where-Object { $null -ne $_ })
        $detected = @($auditData | Where-Object { $_.IsDetected })

        if ($isAuditOnly) {
            if ($detected.Count -gt 0) {
                foreach ($d in $detected) {
                    $isOpt = (
                        ($d.PSObject.Properties.Match("OptIn").Count -gt 0 -and [bool]$d.OptIn) -or
                        ($null -ne $d.ActionData -and $d.ActionData -is [hashtable] -and $d.ActionData.OptIn -eq $true)
                    )
                    if ($isOpt) {
                        Write-GUI "  [*] Optional (${AuditPrefix}): $($d.UIDisplayName)"
                    } else {
                        Write-GUI "  [!] ${AuditPrefix}: $($d.UIDisplayName)"
                    }
                }
                Write-GUI "-> STATUS: $($detected.Count) item(s) flagged.`n"
            } else {
                Write-GUI "  [OK] Optimized / Clean.`n"
            }
            return
        }

        if ($skipClean -and $detected.Count -eq 0) {
            Write-GUI "  [OK] System is completely clean. Nothing to process.`n"
            return
        }

        $modalRes = Show-ActionModal -Title $ModalTitle -Description $ModalDescription -AuditResults $auditData -EnableRevert:$useRevert
        if ($null -ne $modalRes -and $null -ne $modalRes.Items -and $modalRes.Items.Count -gt 0) {
            $execCmd = Get-Command -Name $ExecutorFunction -ErrorAction SilentlyContinue
            if ($null -ne $execCmd) {
                $invokeParams = @{ SelectedItems = $modalRes.Items }
                if ($execCmd.Parameters.ContainsKey("Operation")) {
                    $invokeParams["Operation"] = $modalRes.Action
                }
                if ($execCmd.Parameters.ContainsKey("ControlsToDisable")) {
                    $invokeParams["ControlsToDisable"] = $ControlsToDisable
                }
                foreach ($kvp in $ExecutorExtraParams.GetEnumerator()) {
                    $invokeParams[$kvp.Key] = $kvp.Value
                }
                & $ExecutorFunction @invokeParams
            }
            if ($null -ne $PostExecuteScript) {
                & $PostExecuteScript $modalRes.Items $modalRes.Action
            }
        } else {
            Write-GUI " -> Operation cancelled.`n"
        }
    }.GetNewClosure())
}
