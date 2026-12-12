# ==========================================
# WINULTIX - ULTIMATE SYSTEM TOOLKIT
# https://github.com/Firever-ultix/WinUltix
# CORE_ENGINE.PS1 - OS WRAPPERS, CPU TOPOLOGY, NETWORK DATA & RUNSPACE ENGINE
# Zero-WMI OS/registry/service/process wrappers, CPU topology & physical core mask resolvers, Expert Console audit streamers, DNS/DoH catalog & active NIC resolver, and async Runspace dispatcher ($UltixSync).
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

function Remove-UltixDirectoryTree {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [switch]$KeepRoot,
        [string]$Module = ""
    )
    $deleted    = 0
    $skipped    = 0
    [int64]$bytesFreed = 0
    $firstError = ""

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [PSCustomObject]@{ Deleted = 0; Skipped = 0; BytesFreed = [int64]0; FirstError = "" }
    }

    $isFile = [System.IO.File]::Exists($Path)
    $isDir  = [System.IO.Directory]::Exists($Path)
    if (-not $isFile -and -not $isDir) {
        return [PSCustomObject]@{ Deleted = 0; Skipped = 0; BytesFreed = [int64]0; FirstError = "" }
    }

    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        $keepFlag = if ($KeepRoot.IsPresent) { " -KeepRoot" } else { "" }
        Write-UltixExpertCommand -CommandText "Remove-UltixDirectoryTree -Path '$Path'$keepFlag" -Module $Module
    }

    $stripMask = [int]([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)

    if ($isFile) {
        try {
            [int64]$fLen = 0
            try { $fLen = ([System.IO.FileInfo]::new($Path)).Length } catch { $fLen = 0 }
            $fAttr = [int][System.IO.File]::GetAttributes($Path)
            if (($fAttr -band $stripMask) -ne 0) {
                $newAttr = $fAttr -band (-bnot $stripMask)
                if ($newAttr -eq 0) { $newAttr = [int][System.IO.FileAttributes]::Normal }
                [System.IO.File]::SetAttributes($Path, [System.IO.FileAttributes]$newAttr)
            }
            [System.IO.File]::Delete($Path)
            $deleted++
            $bytesFreed += $fLen
        } catch {
            $skipped++
            $firstError = $_.Exception.Message
        }
    } else {
        $rootNorm    = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
        $walkStack   = [System.Collections.Generic.Stack[string]]::new()
        $dirOrder    = [System.Collections.Generic.Stack[string]]::new()
        $reparseDirs = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        $rootIsReparse = $false
        try {
            $rootAttr = [System.IO.File]::GetAttributes($Path)
            $rootIsReparse = (($rootAttr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
        } catch {
            $skipped++
            $firstError = $_.Exception.Message
        }

        if ($rootIsReparse) {
            if (-not $KeepRoot.IsPresent) {
                [void]$reparseDirs.Add($Path)
                $dirOrder.Push($Path)
            }
        } elseif ($skipped -eq 0) {
            $walkStack.Push($Path)
            while ($walkStack.Count -gt 0) {
                $curDir = $walkStack.Pop()
                $dirOrder.Push($curDir)
                try {
                    foreach ($subDir in [System.IO.Directory]::EnumerateDirectories($curDir)) {
                        try {
                            $subAttr = [System.IO.File]::GetAttributes($subDir)
                            if (($subAttr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                                [void]$reparseDirs.Add($subDir)
                                $dirOrder.Push($subDir)
                            } else {
                                $walkStack.Push($subDir)
                            }
                        } catch {
                            $skipped++
                            if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
                        }
                    }
                } catch {
                    $skipped++
                    if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
                }
            }
        }

        while ($dirOrder.Count -gt 0) {
            $dir       = $dirOrder.Pop()
            $isReparse = $reparseDirs.Contains($dir)

            if (-not $isReparse) {
                try {
                    foreach ($filePath in [System.IO.Directory]::EnumerateFiles($dir)) {
                        try {
                            [int64]$fLen = 0
                            try { $fLen = ([System.IO.FileInfo]::new($filePath)).Length } catch { $fLen = 0 }
                            $fAttr = [int][System.IO.File]::GetAttributes($filePath)
                            if (($fAttr -band $stripMask) -ne 0) {
                                $newAttr = $fAttr -band (-bnot $stripMask)
                                if ($newAttr -eq 0) { $newAttr = [int][System.IO.FileAttributes]::Normal }
                                [System.IO.File]::SetAttributes($filePath, [System.IO.FileAttributes]$newAttr)
                            }
                            [System.IO.File]::Delete($filePath)
                            $deleted++
                            $bytesFreed += $fLen
                        } catch {
                            $skipped++
                            if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
                        }
                    }
                } catch {
                    $skipped++
                    if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
                }
            }

            $curNorm = [System.IO.Path]::GetFullPath($dir).TrimEnd('\')
            if ($KeepRoot.IsPresent -and [string]::Equals($curNorm, $rootNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }

            $hasRemaining = $false
            if (-not $isReparse) {
                try {
                    foreach ($remEntry in [System.IO.Directory]::EnumerateFileSystemEntries($dir)) {
                        $hasRemaining = $true
                        break
                    }
                } catch {
                    $hasRemaining = $false
                }
            }
            if ($hasRemaining) { continue }

            try {
                $dAttr = [int][System.IO.File]::GetAttributes($dir)
                if (($dAttr -band $stripMask) -ne 0) {
                    [System.IO.File]::SetAttributes($dir, [System.IO.FileAttributes]($dAttr -band (-bnot $stripMask)))
                }
                [System.IO.Directory]::Delete($dir, $false)
                $deleted++
            } catch {
                $skipped++
                if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        $freedMb = [math]::Round($bytesFreed / 1MB, 2)
        $errNote = if ($skipped -gt 0 -and -not [string]::IsNullOrEmpty($firstError)) { " | FirstError: $firstError" } else { "" }
        $ec      = if ($skipped -eq 0) { 0 } else { 1 }
        Write-UltixExpertResult -OutputText "Deleted: $deleted | Skipped: $skipped | Freed: ${freedMb} MB$errNote" -ExitCode $ec -Module $Module
    }

    return [PSCustomObject]@{
        Deleted    = $deleted
        Skipped    = $skipped
        BytesFreed = $bytesFreed
        FirstError = $firstError
    }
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

function Resolve-UltixRegHivePath {
    param([Parameter(Mandatory=$true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw [System.ArgumentException]::new("Registry path cannot be empty.")
    }

    $trimmed = $Path.Trim()
    $baseHive   = $null
    $prefix     = ""
    $subKeyPath = ""
    if ($trimmed -match '^(?i)(HKLM:\\|Registry::HKEY_LOCAL_MACHINE\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::LocalMachine
        $prefix     = "HKLM:\"
        $subKeyPath = $matches[2].TrimEnd('\')
    } elseif ($trimmed -match '^(?i)(HKCU:\\|Registry::HKEY_CURRENT_USER\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::CurrentUser
        $prefix     = "HKCU:\"
        $subKeyPath = $matches[2].TrimEnd('\')
    } elseif ($trimmed -match '^(?i)(HKCR:\\|Registry::HKEY_CLASSES_ROOT\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::ClassesRoot
        $prefix     = "Registry::HKEY_CLASSES_ROOT\"
        $subKeyPath = $matches[2].TrimEnd('\')
    } elseif ($trimmed -match '^(?i)(HKU:\\|Registry::HKEY_USERS\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::Users
        $prefix     = "Registry::HKEY_USERS\"
        $subKeyPath = $matches[2].TrimEnd('\')
    } elseif ($trimmed -match '^(?i)(HKCC:\\|Registry::HKEY_CURRENT_CONFIG\\)(.+)$') {
        $baseHive   = [Microsoft.Win32.Registry]::CurrentConfig
        $prefix     = "Registry::HKEY_CURRENT_CONFIG\"
        $subKeyPath = $matches[2].TrimEnd('\')
    }

    if ($null -eq $baseHive -or [string]::IsNullOrWhiteSpace($subKeyPath)) {
        throw [System.ArgumentException]::new("Unsupported registry path format: $Path")
    }

    return [PSCustomObject]@{
        BaseHive   = $baseHive
        Prefix     = $prefix
        SubKeyPath = $subKeyPath
    }
}

function Resolve-UltixRegAncestorPath {
    param([Parameter(Mandatory=$true)][string]$Path)
    $hiveInfo = Resolve-UltixRegHivePath -Path $Path
    $probeRel = $hiveInfo.SubKeyPath

    while (-not [string]::IsNullOrWhiteSpace($probeRel)) {
        $exists   = $false
        $probeKey = $null
        try {
            $probeKey = $hiveInfo.BaseHive.OpenSubKey($probeRel, $false)
            if ($null -ne $probeKey) { $exists = $true }
        } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
            $exists = $true
        } finally {
            if ($null -ne $probeKey) { $probeKey.Dispose() }
        }
        if ($exists) { return "$($hiveInfo.Prefix)$probeRel" }
        $lastSlash = $probeRel.LastIndexOf('\')
        if ($lastSlash -le 0) { break }
        $probeRel = $probeRel.Substring(0, $lastSlash)
    }

    return $Path
}

function Open-UltixWritableRegKey {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [switch]$EscalateAcl,
        [string]$Module = ""
    )
    $hiveInfo = Resolve-UltixRegHivePath -Path $Path
    try {
        return $hiveInfo.BaseHive.OpenSubKey($hiveInfo.SubKeyPath, $true)
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        if (-not $EscalateAcl.IsPresent) {
            if (-not [string]::IsNullOrWhiteSpace($Module)) {
                Write-UltixExpertResult -OutputText "Failed to open writable key '$Path': $($_.Exception.Message)" -ExitCode 1 -Module $Module
            }
            throw
        }
        if (-not [string]::IsNullOrWhiteSpace($Module)) {
            Write-UltixExpertCommand -CommandText "Grant-UltixRegistryKeyAccess -RegistryPath '$Path'" -Module $Module
        }
        try {
            Grant-UltixRegistryKeyAccess -RegistryPath $Path
            $opened = $hiveInfo.BaseHive.OpenSubKey($hiveInfo.SubKeyPath, $true)
            if (-not [string]::IsNullOrWhiteSpace($Module)) {
                Write-UltixExpertResult -OutputText "Opened writable key: $Path | ACL: Escalated" -ExitCode 0 -Module $Module
            }
            return $opened
        } catch {
            if (-not [string]::IsNullOrWhiteSpace($Module)) {
                Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            }
            throw
        }
    }
}

function Get-UltixRegValueMap {
    param([Parameter(Mandatory=$true)][string]$Path)
    $map      = [ordered]@{}
    $hiveInfo = Resolve-UltixRegHivePath -Path $Path
    $regKey   = $null
    try {
        $regKey = $hiveInfo.BaseHive.OpenSubKey($hiveInfo.SubKeyPath, $false)
        if ($null -eq $regKey) { return $map }
        foreach ($valName in @($regKey.GetValueNames() | Sort-Object)) {
            $map[$valName] = $regKey.GetValue($valName)
        }
    } finally {
        if ($null -ne $regKey) { $regKey.Dispose() }
    }
    return $map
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
    [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeTakeOwnershipPrivilege")
    [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeRestorePrivilege")
    [WinUltix.PrivilegeEnabler]::EnablePrivilege("SeBackupPrivilege")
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
        Restart-UltixExplorerSafe -Module $Module
    } else {
        Write-GUI " -> Shell & Taskbar refreshed live via Win32 WM_SETTINGCHANGE / SHChangeNotify."
    }
}

function Restart-UltixExplorerSafe {
    param([string]$Module = "CORE")
    $expProcs  = @(Get-Process -Name "explorer" -ErrorAction SilentlyContinue)
    $isRunning = ($expProcs.Count -gt 0)
    try {
        if ($isRunning) { return }
    } finally {
        foreach ($ep in $expProcs) {
            if ($null -ne $ep) { $ep.Dispose() }
        }
    }

    try {
        [void](Invoke-UltixStep -Command "Start-Process 'explorer.exe'" -Action {
            Start-Process -FilePath "explorer.exe" -ErrorAction Stop
        } -SuccessOutput "Explorer shell restarted" -Module $Module)
    } catch {
        Write-GUI "    [!] Failed to restart explorer.exe: $($_.Exception.Message)"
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

# Cached physical core masks and CPU topology profile from kernel32!GetLogicalProcessorInformationEx
$script:UltixCoreMasks   = $null
$script:UltixCpuTopology = $null

function Get-UltixPhysicalCoreMasks {
    if ($null -eq $script:UltixCoreMasks) {
        $cores = @([WinUltix.CpuTopology]::GetProcessorCores())
        if ($cores.Count -gt 0) {
            $script:UltixCoreMasks = @($cores | ForEach-Object { [int64]$_.Mask })
        } else {
            $lpCount  = [math]::Min(64, [Environment]::ProcessorCount)
            $fallback = [System.Collections.Generic.List[int64]]::new()
            for ($i = 0; $i -lt $lpCount; $i += 2) {
                $m = ([int64]1 -shl $i)
                if (($i + 1) -lt $lpCount) { $m = $m -bor ([int64]1 -shl ($i + 1)) }
                $fallback.Add($m)
            }
            $script:UltixCoreMasks = @($fallback)
        }
    }
    return $script:UltixCoreMasks
}

function Get-CPUTopologyProfile {
    if ($null -ne $script:UltixCpuTopology) {
        return $script:UltixCpuTopology
    }

    $nativeCores  = @([WinUltix.CpuTopology]::GetProcessorCores())
    $nativeCaches = @([WinUltix.CpuTopology]::GetL3Caches())

    $logical = [int][Environment]::ProcessorCount
    $cores   = if ($nativeCores.Count -gt 0) { $nativeCores.Count } else { [math]::Max(1, [int]($logical / 2)) }
    $smt     = ($logical -gt $cores)

    # Read CPU name directly from kernel hardware registry (<0.1ms) instead of slow Win32_Processor WMI query (~1500ms)
    $name = (Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\Description\System\CentralProcessor\0" -Name "ProcessorNameString" -ErrorAction SilentlyContinue).ProcessorNameString
    if ([string]::IsNullOrWhiteSpace($name)) { $name = "Unknown CPU" }

    $profileResult = $null

    # Case 1: Intel Hybrid Architecture (P+E / LP-E Cores detected via EfficiencyClass)
    if ($nativeCores.Count -ge 6) {
        $effClasses = @($nativeCores | Select-Object -ExpandProperty EfficiencyClass -Unique | Sort-Object)
        if ($effClasses.Count -gt 1) {
            $maxEff = $effClasses[$effClasses.Count - 1]
            [int64]$eCoreMask = 0
            $eCoreCount = 0
            foreach ($c in $nativeCores) {
                if ($c.EfficiencyClass -lt $maxEff) {
                    $eCoreMask = $eCoreMask -bor $c.Mask
                    $eCoreCount++
                }
            }
            if ($eCoreMask -gt 0) {
                $profileResult = [PSCustomObject]@{
                    IsSupported = $true
                    Mask        = [System.IntPtr]$eCoreMask
                    Label       = "Intel Hybrid ($eCoreCount E-Cores)"
                    CoreDesc    = "E-Core Cluster (Mask: 0x$($eCoreMask.ToString('X')))"
                    SmtEnabled  = $smt
                }
            }
        }
    }

    # Case 2: AMD 8-Core Single-CCD (e.g., 9800X3D, 7800X3D, 5800X3D, 9700X) -> Lock background apps to Cores 0-1
    if ($null -eq $profileResult -and $name -match "AMD" -and $cores -eq 8) {
        [int64]$c01Mask = if ($nativeCores.Count -ge 2) {
            $nativeCores[0].Mask -bor $nativeCores[1].Mask
        } elseif ($smt) { 15 } else { 3 }
        $desc = if ($smt) { "Cores 0-1 (Threads 0-3)" } else { "Cores 0-1 (No SMT)" }
        $profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$c01Mask; Label = "AMD 8C Single-CCD"; CoreDesc = $desc; SmtEnabled = $smt }
    }

    # Case 3: AMD Dual-CCD (12C/16C, e.g., 7900X3D, 7950X3D, 9950X3D) -> Inspect L3 Cache domains to protect 3D V-Cache CCD
    if ($null -eq $profileResult -and $name -match "AMD" -and $cores -gt 8 -and $logical -ge 12) {
        if ($nativeCaches.Count -ge 2) {
            $sortedL3 = @($nativeCaches | Sort-Object SizeBytes)
            $smallestL3 = $sortedL3[0]
            $largestL3  = $sortedL3[$sortedL3.Count - 1]
            $isAsymmetricX3D = ($largestL3.SizeBytes -gt $smallestL3.SizeBytes)

            $targetDomain = if ($isAsymmetricX3D) { $smallestL3 } else { $nativeCaches[$nativeCaches.Count - 1] }
            $tailMask = [WinUltix.CpuTopology]::GetTailThreadsMask($targetDomain.Mask, 4)
            if ($tailMask -eq 0) { $tailMask = $targetDomain.Mask }
            $l3MB = [math]::Round($targetDomain.SizeBytes / 1MB, 0)
            $labelStr = if ($isAsymmetricX3D) { "AMD Dual-CCD X3D" } else { "AMD Dual-CCD" }
            $profileResult = [PSCustomObject]@{
                IsSupported = $true
                Mask        = [System.IntPtr]$tailMask
                Label       = $labelStr
                CoreDesc    = "Secondary CCD (${l3MB}MB L3 Tail, Mask: 0x$($tailMask.ToString('X')))"
                SmtEnabled  = $smt
            }
        } else {
            $shift = [math]::Max(0, ($logical - 4))
            $maskVal = [int64]15 -shl $shift
            $profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$maskVal; Label = "AMD Dual-CCD"; CoreDesc = "CCD1 Tail (Threads $shift-$($logical - 1))"; SmtEnabled = $smt }
        }
    }

    # Case 4: Standard Multi-Core (6+ Core CPUs) -> Isolate background apps to the last 4 threads
    if ($null -eq $profileResult -and $cores -ge 6 -and $logical -ge 8) {
        $shift = [math]::Max(0, ($logical - 4))
        $maskVal = [int64]15 -shl $shift
        $profileResult = [PSCustomObject]@{ IsSupported = $true; Mask = [System.IntPtr]$maskVal; Label = "Multi-Core CPU"; CoreDesc = "Tail Threads ($shift-$($logical - 1))"; SmtEnabled = $smt }
    }

    if ($null -eq $profileResult) {
        $profileResult = [PSCustomObject]@{ IsSupported = $false; Mask = [System.IntPtr]15; Label = "Standard (<6C - Lasso Off)"; CoreDesc = "N/A"; SmtEnabled = $smt }
    }

    $script:UltixCpuTopology = $profileResult
    return $script:UltixCpuTopology
}

function ConvertTo-UltixCoreMaskUInt64 {
    param([AllowNull()]$Mask)
    if ($null -eq $Mask) { return [uint64]0 }
    if ($Mask -is [uint64]) { return [uint64]$Mask }
    if ($Mask -is [uint32] -or $Mask -is [uint16] -or $Mask -is [byte]) { return [uint64]$Mask }
    if ($Mask -is [System.IntPtr]) {
        return [System.BitConverter]::ToUInt64([System.BitConverter]::GetBytes([int64]$Mask.ToInt64()), 0)
    }
    if ($Mask -is [int32]) {
        return [uint64][System.BitConverter]::ToUInt32([System.BitConverter]::GetBytes([int32]$Mask), 0)
    }
    return [System.BitConverter]::ToUInt64([System.BitConverter]::GetBytes([int64]$Mask), 0)
}

function Get-UltixAffinityOverrideMask {
    param([AllowNull()]$RawValue)
    if ($null -eq $RawValue) { return [uint64]0 }

    if ($RawValue -is [byte[]]) {
        if ($RawValue.Length -eq 0) { return [uint64]0 }
        $buf = New-Object byte[] 8
        $copyLen = [math]::Min(8, $RawValue.Length)
        [System.Array]::Copy($RawValue, 0, $buf, 0, $copyLen)
        return [System.BitConverter]::ToUInt64($buf, 0)
    }

    if ($RawValue -is [System.Array]) {
        if ($RawValue.Length -eq 0) { return [uint64]0 }
        $buf = New-Object byte[] 8
        $copyLen = [math]::Min(8, $RawValue.Length)
        for ($i = 0; $i -lt $copyLen; $i++) {
            $buf[$i] = [byte]$RawValue[$i]
        }
        return [System.BitConverter]::ToUInt64($buf, 0)
    }

    if ($RawValue -is [string]) {
        $s = $RawValue.Trim()
        if ([string]::IsNullOrWhiteSpace($s)) { return [uint64]0 }
        if ($s -match '^(?i)0x([0-9a-f]+)$') {
            return [System.Convert]::ToUInt64($matches[1], 16)
        }
        [uint64]$uOut = 0
        if ([uint64]::TryParse($s, [ref]$uOut)) { return $uOut }
        [int64]$iOut = 0
        if ([int64]::TryParse($s, [ref]$iOut)) { return (ConvertTo-UltixCoreMaskUInt64 -Mask $iOut) }
        return [uint64]0
    }

    return (ConvertTo-UltixCoreMaskUInt64 -Mask $RawValue)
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

function New-UltixRegKey {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [string]$Module = "CORE",
        [switch]$EscalateAcl
    )
    $hiveInfo = Resolve-UltixRegHivePath -Path $Path

    $probeKey = $null
    $alreadyPresent = $false
    try {
        $probeKey = $hiveInfo.BaseHive.OpenSubKey($hiveInfo.SubKeyPath, $false)
        if ($null -ne $probeKey) { $alreadyPresent = $true }
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        $alreadyPresent = $false
    } finally {
        if ($null -ne $probeKey) { $probeKey.Dispose() }
    }
    if ($alreadyPresent) { return }

    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        Write-UltixExpertCommand -CommandText "New-Item -Path '$Path' -Force" -Module $Module
    }

    $escalated = $false
    $created   = $null
    try {
        try {
            $created = $hiveInfo.BaseHive.CreateSubKey($hiveInfo.SubKeyPath)
        } finally {
            if ($null -ne $created) { $created.Dispose(); $created = $null }
        }
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        if (-not $EscalateAcl.IsPresent) {
            if (-not [string]::IsNullOrWhiteSpace($Module)) {
                Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            }
            throw
        }
        $escalated = $true
        try {
            $grantTarget = Resolve-UltixRegAncestorPath -Path $Path
            Grant-UltixRegistryKeyAccess -RegistryPath $grantTarget
            try {
                $created = $hiveInfo.BaseHive.CreateSubKey($hiveInfo.SubKeyPath)
            } finally {
                if ($null -ne $created) { $created.Dispose(); $created = $null }
            }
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

    if (-not [string]::IsNullOrWhiteSpace($Module)) {
        $aclSuffix = if ($escalated) { " | ACL: Escalated" } else { "" }
        Write-UltixExpertResult -OutputText "Created key: $Path$aclSuffix" -ExitCode 0 -Module $Module
    }
}

function Set-UltixRegValue {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Name = "",
        [Parameter(Mandatory=$true)][AllowEmptyString()][AllowEmptyCollection()]$Value,
        [string]$Type = "DWord",
        [string]$Module = "CORE",
        [switch]$EscalateAcl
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

    $writeCore = {
        if (-not (Test-Path -LiteralPath $Path)) {
            $createdKey = $null
            try {
                $hiveInfo   = Resolve-UltixRegHivePath -Path $Path
                $createdKey = $hiveInfo.BaseHive.CreateSubKey($hiveInfo.SubKeyPath)
            } finally {
                if ($null -ne $createdKey -and $createdKey -is [System.IDisposable]) { $createdKey.Dispose() }
            }
        }

        if ($isDefaultVal) {
            Set-Item -LiteralPath $Path -Value ([string]$Value) -Force -ErrorAction Stop | Out-Null
        } else {
            $writeVal = $Value
            if ($Type -eq "DWord" -and ($writeVal -is [long] -or $writeVal -is [uint32] -or $writeVal -is [uint64]) -and $writeVal -gt [int]::MaxValue -and $writeVal -le [uint32]::MaxValue) {
                $writeVal = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$writeVal), 0)
            }
            Set-ItemProperty -LiteralPath $Path -Name $Name -Value $writeVal -Type $Type -Force -ErrorAction Stop | Out-Null
        }
    }

    $escalated = $false
    try {
        & $writeCore
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        if (-not $EscalateAcl.IsPresent) {
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            throw
        }
        $escalated = $true
        try {
            $grantTarget = Resolve-UltixRegAncestorPath -Path $Path
            Grant-UltixRegistryKeyAccess -RegistryPath $grantTarget
            & $writeCore
        } catch {
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            throw
        }
    } catch {
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    }

    $aclSuffix = if ($escalated) { " | ACL: Escalated" } else { "" }
    if ($isDefaultVal) {
        Write-UltixExpertResult -OutputText "(Default) = '$Value'$aclSuffix" -ExitCode 0 -Module $Module
    } else {
        Write-UltixExpertResult -OutputText "$Name = $fmtVal ($Type)$aclSuffix" -ExitCode 0 -Module $Module
    }
}

function Remove-UltixRegItem {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [AllowEmptyString()][string]$Name = "",
        [switch]$IgnoreMissing,
        [string]$Module = "CORE",
        [switch]$EscalateAcl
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

    $removeCore = {
        if ($isKeyDelete) {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop | Out-Null
        } else {
            Remove-ItemProperty -LiteralPath $Path -Name $Name -Force -ErrorAction Stop | Out-Null
        }
    }

    $escalated = $false
    try {
        & $removeCore
    } catch [System.Management.Automation.PSArgumentException], [System.Management.Automation.ItemNotFoundException] {
        if ($IgnoreMissing.IsPresent) {
            Write-UltixExpertResult -OutputText "Already absent (No-op)" -ExitCode 0 -Module $Module
            return
        }
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        if (-not $EscalateAcl.IsPresent) {
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            throw
        }
        $escalated = $true
        try {
            if ($isKeyDelete) {
                Grant-UltixRegistryKeyAccess -RegistryPath $Path -Recursive
            } else {
                Grant-UltixRegistryKeyAccess -RegistryPath $Path
            }
            & $removeCore
        } catch [System.Management.Automation.PSArgumentException], [System.Management.Automation.ItemNotFoundException] {
            if ($IgnoreMissing.IsPresent) {
                Write-UltixExpertResult -OutputText "Already absent (No-op) | ACL: Escalated" -ExitCode 0 -Module $Module
                return
            }
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            throw
        } catch {
            Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
            throw
        }
    } catch {
        Write-UltixExpertResult -OutputText $_.Exception.Message -ExitCode 1 -Module $Module
        throw
    }

    $aclSuffix = if ($escalated) { " | ACL: Escalated" } else { "" }
    if ($isKeyDelete) {
        Write-UltixExpertResult -OutputText "Deleted key: $Path$aclSuffix" -ExitCode 0 -Module $Module
    } else {
        Write-UltixExpertResult -OutputText "Deleted value: $Name$aclSuffix" -ExitCode 0 -Module $Module
    }
}

function Invoke-UltixExe {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$Module = "CORE",
        [switch]$CaptureOutput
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
        if ($CaptureOutput.IsPresent) {
            return [PSCustomObject]@{
                ExitCode = [int]$ec
                StdOut   = if ($null -ne $stdout) { $stdout } else { "" }
                StdErr   = if ($null -ne $stderr) { $stderr } else { "" }
            }
        }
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
# 4. ASYNCHRONOUS RUNSPACE ENGINE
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
        $prevLock  = $UltixSync.LockProgress
        $prevProg  = $UltixSync.Progress
        $nestedOut = [System.Management.Automation.PSDataCollection[PSObject]]::new()
        $UltixSync.LockProgress = $true
        try {
            & $ScriptBlock @Arguments | ForEach-Object { $nestedOut.Add($_) }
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
            if ($null -ne $nestedOut) { try { $nestedOut.Dispose() } catch { } }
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
        @(
            "Get-UltixUserProfiles",
            "Get-UltixFastSize",
            "Remove-UltixDirectoryTree",
            "Grant-UltixRegistryKeyAccess",
            "Resolve-UltixRegHivePath",
            "Resolve-UltixRegAncestorPath",
            "Open-UltixWritableRegKey",
            "Get-UltixRegValueMap",
            "Set-ProtectedServiceStart",
            "Stop-UltixService",
            "Stop-UltixProcess",
            "Unlock-UltixTrustedInstaller",
            "Grant-UltixDirectoryAdminAccess",
            "Get-UltixPowerAcIndex",
            "Update-ShellEnvironment",
            "Restart-UltixExplorerSafe",
            "Format-UltixDeviceName",
            "Get-UltixPhysicalCoreMasks",
            "Get-CPUTopologyProfile",
            "ConvertTo-UltixCoreMaskUInt64",
            "Get-UltixAffinityOverrideMask",
            "Write-UltixExpertCommand",
            "Write-UltixExpertResult",
            "New-UltixRegKey",
            "Set-UltixRegValue",
            "Remove-UltixRegItem",
            "Invoke-UltixExe",
            "Invoke-UltixStep",
            "Get-UltixDnsCatalog",
            "Get-UltixActiveNetworkAdapters",
            "Invoke-AsyncTask",
            "Get-UltixTaskResult",
            "Invoke-RegistryAudit",
            "Invoke-ApplyRegistry"
        )
    }

    # Skip shimmed UI bridges and pure WinForms helpers so background Runspaces never parse redundant GUI ASTs
    $uiExcludeRegex = '^(?i)(' + (@(
        'Write-GUI',
        'Update-Progress',
        'Show-Description',
        'Restore-Log',
        'Set-UltixRebootRequired',
        'Update-DNSLabel',
        'Initialize-Z.*UI',
        'Show-.*',
        'New-Ultix(Button|ActionRow)',
        'Set-UltixFontScale',
        'Get-Ultix.*Font',
        'Write-UltixSystemBanner',
        'Enable-WinUltixDarkTitleBar',
        'Enable-UltixDoubleBuffer',
        'Initialize-WinUltixIcon',
        'Read-HighResBitmapFromIco',
        'Invoke-UltixAuditFlow',
        'Export-WinUltixProfile',
        'Import-WinUltixProfile',
        'Confirm-Z6Operation',
        'New-PreFlightShortcut',
        'Update-UltixDpcMonitorUI',
        'Update-NetworkModalList',
        'Format-UltixDnsDescription',
        'Clear-NetworkStack',
        'Clear-ShellIconCache',
        'Invoke-(GarbageCollector|InteractiveCleanup|Remove(Bloatware|Capabilities|CapabilityStubs|OneDrive)|StartMenuAudit|SystemHealthAudit|WMIAudit)',
        'Optimize-WinSXS',
        'Remove-GhostServices',
        'Repair-.*',
        'Start-(Classic.*|ExternalConsoleAsync|NetworkOptimizationAsync)',
        'Write-UltixDpcReport',
        '.*_Worker'
    ) -join '|') + ')$'

    foreach ($fnName in $fnRoster) {
        if ($fnName -match $uiExcludeRegex) { continue }
        $cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction SilentlyContinue
        if ($null -ne $cmd) {
            $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList $fnName, $cmd.Definition))
        }
    }

    # Inject thread-safe UI shims so helpers calling Write-GUI / Update-Progress / Set-UltixRebootRequired inside a Runspace stay safe
    $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList "Write-GUI", 'param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) if ($null -ne $UltixSync) { $UltixSync.Logs.Enqueue($Message) }'))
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
        $initErr = $_.Exception.Message
        if ($null -ne $_.Exception.InnerException -and -not [string]::IsNullOrWhiteSpace($_.Exception.InnerException.Message)) {
            $initErr = $_.Exception.InnerException.Message
        }
        if ($null -ne $taskEntry -and $null -ne $global:UltixActiveTasks) {
            [void]$global:UltixActiveTasks.Remove($taskEntry)
        }
        if ($null -ne $timer) { try { $timer.Stop(); $timer.Dispose() } catch { } }
        if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
        if ($null -ne $runspace) {
            try { $runspace.Close() } catch { }
            try { $runspace.Dispose() } catch { }
        }
        foreach ($ctrl in $ControlsToDisable) {
            if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
        }
        Write-GUI "  [ERROR] Failed to initialize background Runspace: $initErr"
        Write-UltixExpertResult -OutputText "Failed to initialize background Runspace: $initErr" -ExitCode 1 -Module "CORE"
        if ($null -ne $OnError) {
            & $OnError $initErr
        }
        return
    }

    $timer.Add_Tick({
        $state = $this.Tag
        $sync  = $state.SyncContext

        $drainSyncQueues = {
            param($SyncCtx)
            $dequeuedAny = $false
            $logLine = $null
            while ($SyncCtx.Logs.TryDequeue([ref]$logLine)) {
                if ($SyncCtx.TrackFailureLogs -and
                    $logLine -notmatch '^\s*\[ERROR\]\s*(Nested task failed|Category '')' -and
                    $logLine -match '(?i)\[ERROR\]|\[\!\]\s*(Failed|Error|Missing|Unknown|No active|Access denied|Partial)|\[\!\].*\b(failed|access denied|not synced)\b|^\s*\[-\]\s') {
                    $SyncCtx.TrackedFailures++
                }
                Write-GUI -Message $logLine -DeferUpdate
                $dequeuedAny = $true
            }
            if ($dequeuedAny -and $null -ne $global:infoBox -and -not $global:infoBox.IsDisposed) {
                $global:infoBox.ScrollToCaret()
                $global:infoBox.Update()
            }

            $rbReason = $null
            while ($SyncCtx.RebootReasons.TryDequeue([ref]$rbReason)) {
                Set-UltixRebootRequired -Reason $rbReason
            }
        }

        & $drainSyncQueues $sync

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
            if ($null -ne $state.PS -and $state.PS.HadErrors -and $state.PS.Streams.Error.Count -gt 0) {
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
            & $drainSyncQueues $sync
            if ($null -ne $global:UltixActiveTasks) {
                [void]$global:UltixActiveTasks.Remove($state)
            }
            try { if ($null -ne $state.PS) { $state.PS.Dispose() } } catch { }
            try { if ($null -ne $state.Runspace) { $state.Runspace.Close() } } catch { }
            try { if ($null -ne $state.Runspace) { $state.Runspace.Dispose() } } catch { }
            try { $this.Dispose() } catch { }
            foreach ($ctrl in $state.Controls) {
                if ($null -ne $ctrl -and -not $ctrl.IsDisposed) { $ctrl.Enabled = $true }
            }
        }

        try {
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
        } finally {
            if ($null -ne $taskOutput -and $taskOutput -is [System.IDisposable]) {
                try { $taskOutput.Dispose() } catch { }
            }
        }
    })

    $timer.Start()
}

function Get-UltixTaskResult {
    param(
        [AllowNull()]$Output,
        [Parameter(Mandatory=$true)][string]$MarkerProperty
    )
    if ($null -eq $Output -or [string]::IsNullOrWhiteSpace($MarkerProperty)) { return $null }

    $items = @($Output)
    for ($i = $items.Count - 1; $i -ge 0; $i--) {
        $item = $items[$i]
        if ($null -eq $item) { continue }
        $isCustom = ($item -is [PSCustomObject]) -or ($null -ne $item.PSObject -and $item.PSObject.BaseObject -is [PSCustomObject])
        if ($isCustom -and $null -ne $item.PSObject -and $null -ne $item.PSObject.Properties[$MarkerProperty]) {
            return $item
        }
    }
    return $null
}

# ------------------------------------------
# 5. REGISTRY AUDIT & APPLY ENGINE
# ------------------------------------------
function Invoke-RegistryAudit {
    param([array]$Rules)
    
    $results  = [System.Collections.Generic.List[PSCustomObject]]::new()
    $keyCache = @{}

    $testRegEntry = {
        param(
            [hashtable]$Entry,
            [hashtable]$Cache
        )

        $readRegValue = {
            param([string]$TargetPath, [string]$ValName, [string]$ValType, [hashtable]$KeyMap)
            if (-not $KeyMap.ContainsKey($TargetPath)) {
                $KeyMap[$TargetPath] = if (Test-Path -LiteralPath $TargetPath) {
                    Get-Item -LiteralPath $TargetPath -ErrorAction SilentlyContinue
                } else {
                    $null
                }
            }
            $rk = $KeyMap[$TargetPath]
            if ($null -eq $rk) {
                return @{ Key = $null; Exists = $false; Value = $null }
            }
            $lookup = if ($ValName -eq "" -or $ValName -eq "(Default)") { "" } else { $ValName }
            $raw    = $rk.GetValue($lookup, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            # Distinguishes (value not set) [$null] from an initialized empty string [""]
            if ($null -eq $raw) {
                return @{ Key = $rk; Exists = $false; Value = $null }
            }
            # Convert negative signed Int32 REG_DWORD reads (e.g. -1 for 0xFFFFFFFF) to unsigned UInt32
            $norm = if ($ValType -eq "DWord" -and $raw -is [int] -and $raw -lt 0) {
                [BitConverter]::ToUInt32([BitConverter]::GetBytes($raw), 0)
            } else {
                $raw
            }
            return @{ Key = $rk; Exists = $true; Value = $norm }
        }

        $entryDetected = $true
        $readRes       = & $readRegValue $Entry.Path $Entry.Name $Entry.Type $Cache
        $regKey        = $readRes.Key
        $valueExists   = $readRes.Exists
        $currentValue  = $readRes.Value

        # HKCR-style merged-view fallback (e.g. HKCU\Software\Classes\... -> HKLM\SOFTWARE\Classes\...)
        if (-not $valueExists -and $Entry.ContainsKey("FallbackReadPath") -and -not [string]::IsNullOrWhiteSpace($Entry.FallbackReadPath)) {
            $fbRes = & $readRegValue $Entry.FallbackReadPath $Entry.Name $Entry.Type $Cache
            if ($fbRes.Exists) {
                $valueExists  = $true
                $currentValue = $fbRes.Value
            }
        }

        if ($Entry.Expected -eq "DELETE_KEY") {
            if ($null -eq $regKey) { $entryDetected = $false }
        } elseif ($Entry.Expected -eq "DELETE_VALUE") {
            if (-not $valueExists) { $entryDetected = $false }
        } elseif ($Entry.ContainsKey("IgnoreIfAbsent") -and $Entry.IgnoreIfAbsent -eq $true -and -not $valueExists) {
            $entryDetected = $false
        } elseif ($Entry.ContainsKey("ValidValues")) {
            if ($valueExists -and ($Entry.ValidValues -contains $currentValue)) {
                $entryDetected = $false
            }
        } elseif ($Entry.ContainsKey("MatchRegex")) {
            if ($valueExists -and ([string]$currentValue -match $Entry.MatchRegex)) {
                $entryDetected = $false
            }
        } else {
            if ($valueExists -and ([string]$currentValue -eq [string]$Entry.Expected)) {
                $entryDetected = $false
            }
        }

        # Fallback check for UCPD-protected keys (e.g., DisableWidgetsBoard on Win11 25H2/26H2)
        if ($entryDetected -and $Entry.ContainsKey("AltName") -and $null -ne $regKey) {
            $altRaw = $regKey.GetValue($Entry.AltName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $altRaw -and ([string]$altRaw -eq [string]$Entry.AltExpected)) {
                $entryDetected = $false
            }
        }

        return $entryDetected
    }

    try {
        foreach ($rule in $Rules) {
            $isDetected = (& $testRegEntry $rule $keyCache)

            if (-not $isDetected -and $rule.ContainsKey("CompanionRules") -and $null -ne $rule.CompanionRules) {
                foreach ($comp in @($rule.CompanionRules)) {
                    if (& $testRegEntry $comp $keyCache) {
                        $isDetected = $true
                        break
                    }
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
        foreach ($k in $keyCache.Values) {
            if ($null -ne $k -and $k -is [System.IDisposable]) { $k.Dispose() }
        }
    }

    return @($results)
}

function Invoke-ApplyRegistry {
    param(
        [Parameter(Mandatory=$true)][array]$SelectedItems,
        [Parameter(Mandatory=$true)][string]$CategoryName,
        [ValidateSet('Apply', 'Revert')][string]$Operation = 'Apply',
        [System.Windows.Forms.Control[]]$ControlsToDisable = @(),
        [switch]$RefreshShell,
        [string]$Module = "Z3_Registry"
    )

    if ($SelectedItems.Count -eq 0) {
        Write-GUI " -> No tweaks selected."
        return
    }

    $doShellRefresh = $RefreshShell.IsPresent

    Invoke-AsyncTask -ControlsToDisable $ControlsToDisable -Arguments @($SelectedItems, $CategoryName, $Operation, $Module) -ScriptBlock {
        param([array]$Items, [string]$CatName, [string]$Op, [string]$ModName)

        $total        = $Items.Count
        $current      = 0
        $errorCount   = 0
        $warningCount = 0
        $touchedMouse = $false
        $actionVerb   = if ($Op -eq 'Apply') { "Enforcing" } else { "Reverting" }

        $invokeWithAclEscalation = {
            param([string]$RegPath, [scriptblock]$OpBlock)
            try {
                & $OpBlock
            } catch {
                $aclTarget = $RegPath -replace '^Registry::HKEY_CLASSES_ROOT\\', 'HKLM:\SOFTWARE\Classes\'
                if ($aclTarget -match '^HKLM:\\' -and (Get-Command -Name Grant-UltixRegistryKeyAccess -ErrorAction SilentlyContinue)) {
                    Grant-UltixRegistryKeyAccess -RegistryPath $aclTarget
                    & $OpBlock
                } else {
                    throw
                }
            }
        }

        $markRebootIfNeeded = {
            param($RuleObj)
            if ($RuleObj.Name -in @("PlatformAoAcOverride", "DisableWpbtExecution", "SvcHostSplitThresholdInKB", "HwSchMode", "OverlayTestMode", "OverlayMinFPS", "DisablePagingExecutive", "EnableVirtualizationBasedSecurity") -or
                $RuleObj.Path -match 'HypervisorEnforcedCodeIntegrity') {
                Set-UltixRebootRequired -Reason "Kernel/Boot Reg"
            }
        }

        $disarmUcpdDriver = {
            $ucpdRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\UCPD"
            if (Test-Path -LiteralPath $ucpdRegPath) {
                $ucpdStart = (Get-ItemProperty -LiteralPath $ucpdRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
                if ($null -ne $ucpdStart -and [int]$ucpdStart -ne 4) {
                    Set-ProtectedServiceStart -ServiceName "UCPD" -StartValue 4 -Module $ModName
                    [void](Invoke-UltixStep -Command "Disable-ScheduledTask -TaskPath '\Microsoft\Windows\AppxDeploymentClient\' -TaskName 'UCPD velocity'" -Action {
                        $ucpdTask = Get-ScheduledTask -TaskPath "\Microsoft\Windows\AppxDeploymentClient\" -TaskName "UCPD velocity" -ErrorAction SilentlyContinue
                        if ($null -eq $ucpdTask) {
                            "Task not present (No-op)"
                        } else {
                            Disable-ScheduledTask -InputObject $ucpdTask -ErrorAction Stop | Out-Null
                            "Disarmed UCPD velocity task"
                        }
                    } -Module $ModName)
                    Set-UltixRebootRequired -Reason "UCPD Filter"
                    return $true
                }
            }
            return $false
        }

        $testUcpdKernelActive = {
            $sc = $null
            try {
                $sc = New-Object System.ServiceProcess.ServiceController("UCPD")
                return ($sc.Status -eq [System.ServiceProcess.ServiceControllerStatus]::Running)
            } catch {
                return $false
            } finally {
                if ($null -ne $sc) { $sc.Dispose() }
            }
        }

        foreach ($item in $Items) {
            $current++
            if ($null -ne $UltixSync) {
                $UltixSync.Progress = [int](($current / $total) * 100)
                $UltixSync.Logs.Enqueue(" -> $($actionVerb): $($item.UIDisplayName)")
            } else {
                Update-Progress ([int](($current / $total) * 100))
                Write-GUI " -> $($actionVerb): $($item.UIDisplayName)"
            }

            $reg = $item.ActionData
            $entriesToProcess = [System.Collections.Generic.List[hashtable]]::new()
            $entriesToProcess.Add($reg)
            if ($reg.ContainsKey("CompanionRules") -and $null -ne $reg.CompanionRules) {
                foreach ($comp in @($reg.CompanionRules)) {
                    $entriesToProcess.Add($comp)
                }
            }

            foreach ($entry in $entriesToProcess) {
                if ($entry.Path -eq "HKCU:\Control Panel\Mouse") {
                    $touchedMouse = $true
                }

                $entryLabel  = if ([string]::IsNullOrEmpty($entry.Name)) { $entry.Path } else { $entry.Name }
                $targetValue = if ($Op -eq 'Apply') { $entry.Expected } else { $entry.Default }
                if ($null -eq $targetValue -and $Op -eq 'Revert') {
                    $errorCount++
                    Write-GUI "    [ERROR] Missing 'Default' property in array definition ($entryLabel). Skipping."
                    continue
                }

                $altSynced          = $false
                $ucpdActiveInKernel = $false

                try {
                    if ($targetValue -eq 'DELETE_KEY') {
                        if (Test-Path -LiteralPath $entry.Path) {
                            & $invokeWithAclEscalation $entry.Path {
                                Remove-UltixRegItem -Path $entry.Path -Module $ModName
                            }
                        }
                        if ($entry.DeleteParentOnRevert -eq $true) {
                            $parentKey = Split-Path -Path $entry.Path -Parent
                            if ($parentKey -match '\\CLSID\\\{[0-9A-Fa-f-]{36}\}$' -and (Test-Path -LiteralPath $parentKey)) {
                                Remove-UltixRegItem -Path $parentKey -IgnoreMissing -Module $ModName
                            }
                        }
                        continue
                    }

                    if ($targetValue -eq 'DELETE_VALUE') {
                        if (Test-Path -LiteralPath $entry.Path) {
                            if ($entry.Name -eq "DirectXUserGlobalSettings") {
                                $existingDx = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
                                $cleanedDx  = ($existingDx -replace "SwapEffectUpgradeEnable=\d+;?", "").Trim()
                                if ([string]::IsNullOrWhiteSpace($cleanedDx)) {
                                    Remove-UltixRegItem -Path $entry.Path -Name $entry.Name -IgnoreMissing -Module $ModName
                                } else {
                                    Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $cleanedDx -Type String -Module $ModName
                                }
                            } else {
                                & $invokeWithAclEscalation $entry.Path {
                                    Remove-UltixRegItem -Path $entry.Path -Name $entry.Name -IgnoreMissing -Module $ModName
                                }
                                & $markRebootIfNeeded $entry
                            }
                        }
                        continue
                    }

                    # Preserve custom optimized values (e.g., Z7 Quantum Scheduler presets in Win32PrioritySeparation)
                    if ($Op -eq 'Apply' -and $entry.ContainsKey("ValidValues") -and (Test-Path -LiteralPath $entry.Path)) {
                        $curRaw = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
                        if ($null -ne $curRaw) {
                            $curNorm = if ($entry.Type -eq "DWord" -and $curRaw -is [int] -and $curRaw -lt 0) {
                                [BitConverter]::ToUInt32([BitConverter]::GetBytes($curRaw), 0)
                            } else {
                                $curRaw
                            }
                            if ($entry.ValidValues -contains $curNorm -or $entry.ValidValues -contains $curRaw) {
                                if ($entry.Name -eq "Win32PrioritySeparation" -and $curNorm -ne $entry.Expected) {
                                    Write-GUI ("    [OK] Preserved active Quantum Scheduler preset (0x{0:X2} / {0} dec)." -f [int]$curNorm)
                                }
                                continue
                            }
                        }
                    }

                    # Sync 25H2/26H2 DisableWidgetsBoard policy & proactively disarm UCPD.sys if active
                    if ($entry.ContainsKey("AltName")) {
                        try {
                            [void](& $disarmUcpdDriver)
                        } catch {
                            $errorCount++
                            Write-GUI "    [ERROR] Failed to disarm UCPD service/task: $($_.Exception.Message)"
                        }
                        $ucpdActiveInKernel = (& $testUcpdKernelActive)

                        if ($Op -eq 'Apply') {
                            try {
                                Set-UltixRegValue -Path $entry.Path -Name $entry.AltName -Value $entry.AltExpected -Type DWord -Module $ModName
                                Set-UltixRegValue -Path $entry.Path -Name "DisableWidgetsOnLockScreen" -Value 1 -Type DWord -Module $ModName
                                $altSynced = $true
                            } catch {
                                $errorCount++
                                Write-GUI "    [ERROR] Failed to enforce $($entry.AltName) policy: $($_.Exception.Message)"
                            }
                        } else {
                            try {
                                Remove-UltixRegItem -Path $entry.Path -Name $entry.AltName -IgnoreMissing -Module $ModName
                                Remove-UltixRegItem -Path $entry.Path -Name "DisableWidgetsOnLockScreen" -IgnoreMissing -Module $ModName
                                $altSynced = $true
                            } catch {
                                $errorCount++
                                Write-GUI "    [ERROR] Failed to revert $($entry.AltName) policy: $($_.Exception.Message)"
                            }
                        }
                    }

                    if ($entry.Name -eq "DirectXUserGlobalSettings" -and $Op -eq 'Apply') {
                        $existingDx = (Get-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction SilentlyContinue).$($entry.Name)
                        if ([string]::IsNullOrWhiteSpace($existingDx)) {
                            $newDx = "SwapEffectUpgradeEnable=1;"
                        } elseif ($existingDx -match "SwapEffectUpgradeEnable=\d+") {
                            $newDx = $existingDx -replace "SwapEffectUpgradeEnable=\d+", "SwapEffectUpgradeEnable=1"
                        } else {
                            $sep   = if ($existingDx.EndsWith(";")) { "" } else { ";" }
                            $newDx = "$existingDx${sep}SwapEffectUpgradeEnable=1;"
                        }
                        Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $newDx -Type String -Module $ModName
                    } elseif ($entry.ContainsKey("AltName") -and $ucpdActiveInKernel) {
                        # Single-shot attempt without ACL retry while UCPD.sys minifilter is still loaded in kernel memory
                        $ucpdState = @{ Intercepted = $false }
                        [void](Invoke-UltixStep -Command "Set-ItemProperty -LiteralPath '$($entry.Path)' -Name '$($entry.Name)' -Value $targetValue -Type $($entry.Type) -Force" -Action {
                            try {
                                if (-not (Test-Path -LiteralPath $entry.Path)) {
                                    New-Item -Path $entry.Path -Force -ErrorAction Stop | Out-Null
                                }
                                Set-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -Value $targetValue -Type $entry.Type -Force -ErrorAction Stop | Out-Null
                                "$($entry.Name) = $targetValue ($($entry.Type))"
                            } catch [System.UnauthorizedAccessException], [System.Security.SecurityException] {
                                if (-not $altSynced) { throw }
                                $ucpdState.Intercepted = $true
                                "Intercepted by active UCPD.sys filter (bypassed via $($entry.AltName); reboot required)"
                            }
                        } -Module $ModName)

                        if ($ucpdState.Intercepted) {
                            Set-UltixRebootRequired -Reason "UCPD Filter"
                            if ($Op -eq 'Apply') {
                                Write-GUI "    [+] Bypassed active UCPD.sys filter via $($entry.AltName)=$($entry.AltExpected) (Reboot required to unload UCPD.sys)."
                            } else {
                                Write-GUI "    [+] Reverted $($entry.AltName) policy; reboot required to unload active UCPD.sys filter and restore $($entry.Name)."
                            }
                        } else {
                            & $markRebootIfNeeded $entry
                        }
                    } else {
                        & $invokeWithAclEscalation $entry.Path {
                            Set-UltixRegValue -Path $entry.Path -Name $entry.Name -Value $targetValue -Type $entry.Type -Module $ModName
                        }
                        & $markRebootIfNeeded $entry
                    }
                } catch {
                    # Fallback UCPD.sys kernel filter guard when ServiceController probe did not detect active driver
                    if ($entry.ContainsKey("AltName") -and $altSynced) {
                        try {
                            [void](& $disarmUcpdDriver)
                        } catch {
                            $errorCount++
                            Write-GUI "    [ERROR] Failed to disarm UCPD service/task: $($_.Exception.Message)"
                        }
                        Set-UltixRebootRequired -Reason "UCPD Filter"
                        if ($Op -eq 'Apply') {
                            Write-GUI "    [+] Bypassed UCPD.sys filter via $($entry.AltName)=$($entry.AltExpected) & disarmed UCPD driver (Reboot required)."
                        } else {
                            Write-GUI "    [+] Reverted $($entry.AltName) policy & disarmed UCPD filter (Reboot unlocks $($entry.Name))."
                        }
                    } else {
                        $errorCount++
                        Write-GUI "    [ERROR] Failed to modify key ($entryLabel): $($_.Exception.Message)"
                    }
                }
            }
        }

        # Live win32kfull.sys mouse acceleration reload via user32!SystemParametersInfoW (SPI_SETMOUSE)
        if ($touchedMouse) {
            try {
                $mProps = Get-ItemProperty -LiteralPath "HKCU:\Control Panel\Mouse" -Name "MouseThreshold1", "MouseThreshold2", "MouseSpeed" -ErrorAction SilentlyContinue
                $t1 = if ($null -ne $mProps -and $mProps.MouseThreshold1 -match '^\d+$') { [int]$mProps.MouseThreshold1 } else { 0 }
                $t2 = if ($null -ne $mProps -and $mProps.MouseThreshold2 -match '^\d+$') { [int]$mProps.MouseThreshold2 } else { 0 }
                $sp = if ($null -ne $mProps -and $mProps.MouseSpeed -match '^\d+$')      { [int]$mProps.MouseSpeed }      else { 0 }
                [void](Invoke-UltixStep -Command "[WinUltix.NativeMethods]::ApplyLiveMouseParams($t1, $t2, $sp)" -Action {
                    if (-not [WinUltix.NativeMethods]::ApplyLiveMouseParams($t1, $t2, $sp)) {
                        throw "user32!SystemParametersInfoW(SPI_SETMOUSE) returned false"
                    }
                    "Live-reloaded win32kfull.sys pointer curve ($t1/$t2/$sp)"
                } -Module $ModName)
                Write-GUI "    [OK] Live-reloaded win32kfull.sys pointer acceleration table (SPI_SETMOUSE: $t1/$t2/$sp)."
            } catch {
                $warningCount++
                Write-GUI "    [!] Live SPI_SETMOUSE reload failed (registry updated; changes will apply on next logon): $($_.Exception.Message)"
            }
        }

        return [PSCustomObject]@{
            UltixRegResult = $true
            ErrorCount     = $errorCount
            WarningCount   = $warningCount
            ProcessedCount = $current
            Operation      = $Op
        }
        } -OnComplete ({
        param($taskOut)
        Update-Progress 0
        $resObj    = Get-UltixTaskResult -Output $taskOut -MarkerProperty "UltixRegResult"
        $errCount  = if ($null -ne $resObj) { [int]$resObj.ErrorCount } else { 0 }
        $warnCount = if ($null -ne $resObj -and $resObj.PSObject.Properties.Match("WarningCount").Count -gt 0) { [int]$resObj.WarningCount } else { 0 }
        if ($errCount -gt 0) {
            $warnSuffix = if ($warnCount -gt 0) { ", $warnCount warning(s)" } else { "" }
            Write-GUI " -> [!] $CategoryName registry modifications finished with $errCount error(s)$warnSuffix ($Operation)."
        } elseif ($warnCount -gt 0) {
            Write-GUI " -> [!] $CategoryName registry modifications completed with $warnCount warning(s) ($Operation)."
        } else {
            Write-GUI " -> $CategoryName registry modifications completed ($Operation)."
        }
        if ($doShellRefresh) {
            Update-ShellEnvironment -ModifiedItems $SelectedItems -Module $Module
        }
        if ($null -eq $UltixSync) {
            Write-GUI ""
        }
    }.GetNewClosure())
}
