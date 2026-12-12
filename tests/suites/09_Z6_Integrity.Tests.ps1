# ULTIX_SUITE_TIER: Mock
# ==========================================
# SUITE 09: Z6_INTEGRITY MODULE CONTRACTS & ISOLATED DRY-RUNS (TIER 2)
# Scope : src\Modules\Z6_Integrity.ps1
# Mode  : 100% Read-Only | PowerShell 5.1 | Zero Registry/File/SCM/Process/HTTP/Appx Mutations
# ==========================================

[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [switch]$EmitJsonResult,
    [switch]$FailFast
)

Set-StrictMode -Version Latest

$harnessPath = Join-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -ChildPath "TestHarness.ps1"
. $harnessPath

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

Initialize-UltixTestSuite -Name "09_Z6_Integrity" -Tier "Mock" -FailFast:$FailFast

function Get-Z6AstFunction {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$RootAst,
        [Parameter(Mandatory=$true)][string]$Name
    )
    return ($RootAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ieq $Name
    }, $true))
}

function Get-Z6CmdParamValueAst {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.CommandAst]$CmdAst,
        [Parameter(Mandatory=$true)][string]$ParamName
    )
    $elems = $CmdAst.CommandElements
    for ($i = 1; $i -lt $elems.Count; $i++) {
        $el = $elems[$i]
        if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -ieq $ParamName) {
            if ($null -ne $el.Argument) { return $el.Argument }
            if (($i + 1) -lt $elems.Count) { return $elems[$i + 1] }
        }
    }
    return $null
}

function Test-Z6CmdHasSwitch {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.CommandAst]$CmdAst,
        [Parameter(Mandatory=$true)][string]$SwitchName
    )
    foreach ($el in $CmdAst.CommandElements) {
        if ($el -is [System.Management.Automation.Language.CommandParameterAst] -and $el.ParameterName -ieq $SwitchName) {
            return $true
        }
    }
    return $false
}

function Test-Z6DisposeInFinally {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$ScopeAst,
        [Parameter(Mandatory=$true)][string]$VarPattern
    )
    $tries = @($ScopeAst.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.TryStatementAst] -and
        $null -ne $n.Finally -and
        ($n.Finally.Extent.Text -match ($VarPattern + '\.Dispose\(\)'))
    }, $true))
    return ($tries.Count -ge 1)
}

try {
    $root   = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $z6Path = Join-Path -Path (Join-Path -Path $root -ChildPath "src\Modules") -ChildPath "Z6_Integrity.ps1"
    $z6Raw  = [System.IO.File]::ReadAllText($z6Path, [System.Text.UTF8Encoding]::new($false))
    $z6Ast  = (Test-UltixAstString -Content $z6Raw).Ast

    $fnDoSvc     = Get-Z6AstFunction -RootAst $z6Ast -Name "Unlock-UltixProtectedDoSvc"
    $fnExtCons   = Get-Z6AstFunction -RootAst $z6Ast -Name "Start-ExternalConsoleAsync"
    $fnWinSxS    = Get-Z6AstFunction -RootAst $z6Ast -Name "Get-WinSxSState"
    $fnOptWxs    = Get-Z6AstFunction -RootAst $z6Ast -Name "Optimize-WinSXS"
    $fnRepSys    = Get-Z6AstFunction -RootAst $z6Ast -Name "Repair-SystemIntegrity"
    $fnPrint     = Get-Z6AstFunction -RootAst $z6Ast -Name "Repair-PrintSubsystem"
    $fnWu        = Get-Z6AstFunction -RootAst $z6Ast -Name "Repair-WindowsUpdateSubsystem"
    $fnIconCache = Get-Z6AstFunction -RootAst $z6Ast -Name "Clear-ShellIconCache"
    $fnUwp       = Get-Z6AstFunction -RootAst $z6Ast -Name "Repair-UwpGamingRuntime"

    # ------------------------------------------
    # 1. STATIC DOMAIN CONTRACTS (Z6_INTEGRITY.PS1)
    # ------------------------------------------

    # 1a. Universal -Module "Z6_Integrity" tagging across all mutators & Expert Console streamers
    $trackedCommands = @(
        "Write-UltixExpertCommand",
        "Write-UltixExpertResult",
        "Set-UltixRegValue",
        "Remove-UltixRegItem",
        "Invoke-UltixExe",
        "Invoke-UltixStep",
        "Set-ProtectedServiceStart",
        "Stop-UltixService",
        "Stop-UltixProcess",
        "Unlock-UltixTrustedInstaller",
        "Remove-UltixDirectoryTree",
        "Restart-UltixExplorerSafe",
        "Unlock-UltixProtectedDoSvc"
    )
    $allTrackedCalls = @($z6Ast.FindAll({
        param($n)
        $n -is [System.Management.Automation.Language.CommandAst] -and ($trackedCommands -contains $n.GetCommandName())
    }, $true))

    $doSvcDefaultOk = $false
    if ($null -ne $fnDoSvc -and $null -ne $fnDoSvc.Body.ParamBlock) {
        $modParam = @($fnDoSvc.Body.ParamBlock.Parameters | Where-Object -FilterScript { $_.Name.VariablePath.UserPath -eq "Module" }) | Select-Object -First 1
        if ($null -ne $modParam -and $null -ne $modParam.DefaultValue -and $modParam.DefaultValue.Extent.Text.Trim("'", '"') -eq "Z6_Integrity") {
            $doSvcDefaultOk = $true
        }
    }

    $badModTags = [System.Collections.Generic.List[string]]::new()
    foreach ($mc in $allTrackedCalls) {
        $inDoSvc = ($null -ne $fnDoSvc) -and
                   ($mc.Extent.StartOffset -ge $fnDoSvc.Extent.StartOffset) -and
                   ($mc.Extent.EndOffset -le $fnDoSvc.Extent.EndOffset)
        $mValAst = Get-Z6CmdParamValueAst -CmdAst $mc -ParamName "Module"
        $mValTxt = if ($null -ne $mValAst) { $mValAst.Extent.Text.Trim("'", '"') } else { "<missing>" }
        if ($inDoSvc -and $mValTxt -eq '$Module') {
            continue
        }
        if ($mValTxt -ne "Z6_Integrity") {
            [void]$badModTags.Add("L$($mc.Extent.StartLineNumber):$($mc.GetCommandName())(-Module $mValTxt)")
        }
    }
    Assert-UltixTest -Name "[Static 1a] All mutators and Expert Console streamers tag -Module 'Z6_Integrity'" `
        -Condition (($allTrackedCalls.Count -ge 45) -and $doSvcDefaultOk -and ($badModTags.Count -eq 0)) `
        -Detail $(if ($badModTags.Count -eq 0) { "Verified $($allTrackedCalls.Count) calls (DoSvc default=$doSvcDefaultOk)" } else { $badModTags -join "; " })

    # 1b. cmd.exe templates: /v:on, balanced parens, WUX_REBOOT (3010) vs WUX_ERR via STEP_EC=!ERRORLEVEL! & $safeTitle sanitization
    $cmdIssues = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $fnExtCons) {
        [void]$cmdIssues.Add("Start-ExternalConsoleAsync missing")
    } else {
        $fullArgsAssign = $fnExtCons.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$fullArgs'
        }, $true)
        $safeTitleAssign = $fnExtCons.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$safeTitle'
        }, $true)
        if ($null -eq $fullArgsAssign) {
            [void]$cmdIssues.Add("Start-ExternalConsoleAsync: missing `$fullArgs")
        } else {
            $rawWrap = $fullArgsAssign.Right.Extent.Text
            $openW   = ([regex]::Matches($rawWrap, '\(')).Count
            $closeW  = ([regex]::Matches($rawWrap, '\)')).Count
            $hasVon  = ($rawWrap -match '/v:on\s+/c')
            $hasLtch = ($rawWrap -match 'set WUX_ERR=0') -and ($rawWrap -match 'set WUX_REBOOT=0') -and
                       ($rawWrap -match '!WUX_ERR!') -and ($rawWrap -match '!WUX_REBOOT!') -and
                       ($rawWrap -match '!ERRORLEVEL!') -and ($rawWrap -match 'exit /b !WUX_ERR!')
            if ($openW -ne $closeW -or -not $hasVon -or -not $hasLtch) {
                [void]$cmdIssues.Add("Start-ExternalConsoleAsync: parens=($openW/$closeW), vOn=$hasVon, latch=$hasLtch")
            }
        }
        if ($null -eq $safeTitleAssign -or $safeTitleAssign.Right.Extent.Text -notmatch '-replace\s+''\["&\|<>\^\]''') {
            [void]$cmdIssues.Add("Start-ExternalConsoleAsync: missing `$safeTitle sanitization")
        }
    }

    foreach ($tplSpec in @(
        @{ Name = "Optimize-WinSXS";        Ast = $fnOptWxs }
        @{ Name = "Repair-SystemIntegrity"; Ast = $fnRepSys }
    )) {
        if ($null -eq $tplSpec.Ast) {
            [void]$cmdIssues.Add("$($tplSpec.Name): missing")
            continue
        }
        $cmdAssign = $tplSpec.Ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$cmd'
        }, $true)
        if ($null -eq $cmdAssign) {
            [void]$cmdIssues.Add("$($tplSpec.Name): missing `$cmd")
            continue
        }
        $rawCmd = $cmdAssign.Right.Extent.Text
        $openP  = ([regex]::Matches($rawCmd, '\(')).Count
        $closeP = ([regex]::Matches($rawCmd, '\)')).Count
        $hasSep = ($rawCmd -match 'set STEP_EC=!ERRORLEVEL!') -and
                  ($rawCmd -match 'if !STEP_EC! EQU 3010 \(set WUX_REBOOT=1\)') -and
                  ($rawCmd -match 'set WUX_ERR=!STEP_EC!')
        if ($openP -ne $closeP -or -not $hasSep) {
            [void]$cmdIssues.Add("$($tplSpec.Name): parens=($openP/$closeP), stepSep=$hasSep")
        }
    }
    Assert-UltixTest -Name "[Static 1b] cmd.exe templates enforce /v:on, balanced parens, STEP_EC/WUX_REBOOT/WUX_ERR latch & `$safeTitle sanitization" `
        -Condition ($cmdIssues.Count -eq 0) `
        -Detail $(if ($cmdIssues.Count -eq 0) { "Start-ExternalConsoleAsync + Optimize-WinSXS + Repair-SystemIntegrity verified" } else { $cmdIssues -join " | " })

    # 1c. Deterministic .Dispose() of handles in finally blocks across Z6
    $dispExtProc = ($null -ne $fnExtCons) -and (Test-Z6DisposeInFinally -ScopeAst $fnExtCons -VarPattern '\$proc')
    $dispWxsProc = ($null -ne $fnWinSxS)  -and (Test-Z6DisposeInFinally -ScopeAst $fnWinSxS  -VarPattern '\$proc')
    $dispWfSvc   = ($null -ne $fnPrint)   -and (Test-Z6DisposeInFinally -ScopeAst $fnPrint   -VarPattern '\$wfSvc')
    $dispWuSc    = ($null -ne $fnWu)      -and (Test-Z6DisposeInFinally -ScopeAst $fnWu      -VarPattern '\$scObj')
    $dispDeprov  = ($null -ne $fnUwp)     -and (Test-Z6DisposeInFinally -ScopeAst $fnUwp     -VarPattern '\$deprovKey')
    $dispWsProc  = ($null -ne $fnUwp)     -and (Test-Z6DisposeInFinally -ScopeAst $fnUwp     -VarPattern '\$wsProc')
    $dispHttp    = ($null -ne $fnUwp)     -and
                   (Test-Z6DisposeInFinally -ScopeAst $fnUwp -VarPattern '\$outStream') -and
                   (Test-Z6DisposeInFinally -ScopeAst $fnUwp -VarPattern '\$inStream') -and
                   (Test-Z6DisposeInFinally -ScopeAst $fnUwp -VarPattern '\$resp')

    Assert-UltixTest -Name "[Static 1c] Deterministic .Dispose() in finally for `$proc, `$wfSvc, `$scObj, `$deprovKey, `$wsProc & HTTP streams" `
        -Condition ($dispExtProc -and $dispWxsProc -and $dispWfSvc -and $dispWuSc -and $dispDeprov -and $dispWsProc -and $dispHttp) `
        -Detail "ExtProc=$dispExtProc, WxsProc=$dispWxsProc, WfSvc=$dispWfSvc, WuSc=$dispWuSc, Deprov=$dispDeprov, WsProc=$dispWsProc, Http=$dispHttp"

    # 1d. Repair-UwpGamingRuntime: Remove-UltixRegItem -EscalateAcl (no Grant-UltixRegistryKeyAccess), ProxyEnable try/catch & -Arguments @($Global:AppVersion)
    $uwpTxt          = if ($null -ne $fnUwp) { $fnUwp.Extent.Text } else { "" }
    $uwpDeprovRemCmd = @(if ($null -ne $fnUwp) {
        $fnUwp.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Remove-UltixRegItem"
        }, $true)
    })
    $uwpEscAclOk   = ($uwpDeprovRemCmd.Count -eq 1) -and (Test-Z6CmdHasSwitch -CmdAst $uwpDeprovRemCmd[0] -SwitchName "EscalateAcl")
    $uwpNoGrantAcl = ($uwpTxt -notmatch '\bGrant-UltixRegistryKeyAccess\b')

    $proxySetCmd = if ($null -ne $fnUwp) {
        $fnUwp.Find({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -ieq "Set-UltixRegValue" -and
            $n.Extent.Text -match 'ProxyEnable'
        }, $true)
    } else { $null }
    $proxyInTryCatch = $false
    if ($null -ne $proxySetCmd) {
        $cur = $proxySetCmd.Parent
        while ($null -ne $cur -and $cur -ne $fnUwp) {
            if ($cur -is [System.Management.Automation.Language.TryStatementAst] -and
                $cur.CatchClauses.Count -ge 1 -and
                $cur.CatchClauses[0].Body.Statements.Count -gt 0 -and
                $cur.CatchClauses[0].Body.Extent.Text -match 'ProxyEnable') {
                $proxyInTryCatch = $true
                break
            }
            $cur = $cur.Parent
        }
    }

    $uwpAsyncCmd = if ($null -ne $fnUwp) {
        $fnUwp.Find({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Invoke-AsyncTask"
        }, $true)
    } else { $null }
    $uwpArgsAst   = if ($null -ne $uwpAsyncCmd) { Get-Z6CmdParamValueAst -CmdAst $uwpAsyncCmd -ParamName "Arguments" } else { $null }
    $uwpArgsPass  = ($null -ne $uwpArgsAst) -and ($uwpArgsAst.Extent.Text -match '\$Global:AppVersion')
    $uwpParamDecl = ($uwpTxt -match '(?m)^\s*param\(\$AppVersion\)\r?$')
    Assert-UltixTest -Name "[Static 1d] Repair-UwpGamingRuntime: Remove-UltixRegItem -EscalateAcl (zero Grant-UltixRegistryKeyAccess), ProxyEnable try/catch & AppVersion -Arguments" `
        -Condition ($uwpEscAclOk -and $uwpNoGrantAcl -and $proxyInTryCatch -and $uwpArgsPass -and $uwpParamDecl) `
        -Detail "EscAcl=$uwpEscAclOk, NoGrant=$uwpNoGrantAcl, ProxyTryCatch=$proxyInTryCatch, AppVerArgs=$uwpArgsPass, ParamDecl=$uwpParamDecl"

    # 1e. Clear-ShellIconCache: Restart-UltixExplorerSafe BEFORE ie4uinit.exe -show + guaranteed Restart-UltixExplorerSafe in finally
    $iconOrderOk   = $false
    $iconFinallyOk = $false
    if ($null -ne $fnIconCache) {
        $restartCmds = @($fnIconCache.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ieq "Restart-UltixExplorerSafe"
        }, $true) | Sort-Object -Property { $_.Extent.StartOffset })
        $ie4Cmd = $fnIconCache.Find({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.GetCommandName() -ieq "Invoke-UltixExe" -and
            $n.Extent.Text -match 'ie4uinit\.exe' -and
            $n.Extent.Text -match '-show'
        }, $true)
        if ($restartCmds.Count -eq 2 -and $null -ne $ie4Cmd) {
            $iconOrderOk = ($restartCmds[0].Extent.StartOffset -lt $ie4Cmd.Extent.StartOffset) -and
                           ($restartCmds[1].Extent.StartOffset -gt $ie4Cmd.Extent.StartOffset)
            $finTry = $fnIconCache.Find({
                param($n)
                $n -is [System.Management.Automation.Language.TryStatementAst] -and
                $null -ne $n.Finally -and
                ($restartCmds[1].Extent.StartOffset -ge $n.Finally.Extent.StartOffset) -and
                ($restartCmds[1].Extent.EndOffset -le $n.Finally.Extent.EndOffset)
            }, $true)
            $iconFinallyOk = ($null -ne $finTry)
        }
    }
    Assert-UltixTest -Name "[Static 1e] Clear-ShellIconCache calls Restart-UltixExplorerSafe before ie4uinit.exe -show and guarantees it in finally" `
        -Condition ($iconOrderOk -and $iconFinallyOk) `
        -Detail "OrderBeforeIe4=$iconOrderOk, SafetyNetFinally=$iconFinallyOk"

    # ------------------------------------------
    # LOAD Z6_INTEGRITY.PS1 IN ISOLATED TEST PROCESS
    # ------------------------------------------
    Set-StrictMode -Off

    $loadOk  = $false
    $loadErr = ""
    try {
        . $z6Path
        $loadOk = $true
    } catch {
        $loadErr = $_.Exception.Message
    }
    Assert-UltixTest -Name "Loaded Z6_Integrity.ps1 cleanly in isolated test process" `
        -Condition $loadOk `
        -Detail $loadErr

    if (-not $loadOk) {
        throw [System.OperationCanceledException]::new("Cannot continue Z6_Integrity behavioral tests after load failure.")
    }

    # Disposable IDisposable mock class for Deprovisioned key enumeration (satisfies '-is [System.IDisposable]')
    if ($null -eq ([System.Management.Automation.PSTypeName]'WinUltix.TestMockDeprovKey').Type) {
        Add-Type -TypeDefinition 'namespace WinUltix { public sealed class TestMockDeprovKey : System.IDisposable { public string PSChildName { get; private set; } public bool IsDisposed { get; private set; } public TestMockDeprovKey(string childName) { PSChildName = childName; } public void Dispose() { IsDisposed = true; } } }'
    }

    # ------------------------------------------
    # 2. UNLOCK-ULTIXPROTECTEDDOSVC: SCENARIOS D1-D4 + NULL START
    # ------------------------------------------
    $isoDoSvc = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Unlock-UltixProtectedDoSvc") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                KeyExists    = $false
                CurrentStart = $null
                HasStartProp = $true
                Calls        = [System.Collections.Generic.List[string]]::new()
            }

            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return [bool]$st.KeyExists
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                if (-not $st.KeyExists) { return $null }
                if (-not $st.HasStartProp) { return [PSCustomObject]@{} }
                return [PSCustomObject]@{ Start = $st.CurrentStart }
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [switch]$StartService, [string]$Module = "")
                [void]$st.Calls.Add("SCM:${ServiceName}:${StartValue}:Start=$($StartService.IsPresent):Mod=${Module}")
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$st.Calls.Add("REBOOT:$Reason")
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.Calls.Add("GUI:$Message")
            } -Force

            # D1: Absent dosvc key -> $false, zero mutations, zero reboot
            $st.Calls.Clear(); $st.KeyExists = $false; $st.HasStartProp = $true; $st.CurrentStart = $null
            $r1 = Unlock-UltixProtectedDoSvc -TargetStart 2 -StartService -Module "Z6_Integrity"
            $d1Calls = @($st.Calls)
            $d1Ok = ($r1 -eq $false) -and ($d1Calls.Count -eq 0)

            # D2: Start=4 -> unlocks to 2, flags Services (TI), returns $true
            $st.Calls.Clear(); $st.KeyExists = $true; $st.HasStartProp = $true; $st.CurrentStart = 4
            $r2 = Unlock-UltixProtectedDoSvc -TargetStart 2 -StartService -Module "Z6_Integrity"
            $d2Calls = @($st.Calls)
            $d2Ok = ($r2 -eq $true) -and
                    ($d2Calls -contains "SCM:dosvc:2:Start=True:Mod=Z6_Integrity") -and
                    ($d2Calls -contains "REBOOT:Services (TI)") -and
                    (@($d2Calls | Where-Object -FilterScript { $_ -like "GUI:*Start=4 -> 2*" }).Count -eq 1)

            # D3: Start=3 without -ForceTargetStart -> preserves 3, zero reboot, returns $false
            $st.Calls.Clear(); $st.KeyExists = $true; $st.HasStartProp = $true; $st.CurrentStart = 3
            $r3 = Unlock-UltixProtectedDoSvc -TargetStart 2 -StartService -Module "Z6_Integrity"
            $d3Calls = @($st.Calls)
            $d3Ok = ($r3 -eq $false) -and
                    ($d3Calls -contains "SCM:dosvc:3:Start=True:Mod=Z6_Integrity") -and
                    (@($d3Calls | Where-Object -FilterScript { $_ -like "REBOOT:*" }).Count -eq 0)

            # D4: Start=3 with -ForceTargetStart -StartService -> enforces 2, zero reboot, returns $false
            $st.Calls.Clear(); $st.KeyExists = $true; $st.HasStartProp = $true; $st.CurrentStart = 3
            $r4 = Unlock-UltixProtectedDoSvc -TargetStart 2 -ForceTargetStart -StartService -Module "Z6_Integrity"
            $d4Calls = @($st.Calls)
            $d4Ok = ($r4 -eq $false) -and
                    ($d4Calls -contains "SCM:dosvc:2:Start=True:Mod=Z6_Integrity") -and
                    (@($d4Calls | Where-Object -FilterScript { $_ -like "REBOOT:*" }).Count -eq 0)

            # D5: Missing/$null Start property -> falls back to TargetStart (2), zero reboot, returns $false
            $st.Calls.Clear(); $st.KeyExists = $true; $st.HasStartProp = $false; $st.CurrentStart = $null
            $r5 = Unlock-UltixProtectedDoSvc -TargetStart 2 -StartService -Module "Z6_Integrity"
            $d5Calls = @($st.Calls)
            $d5Ok = ($r5 -eq $false) -and
                    ($d5Calls -contains "SCM:dosvc:2:Start=True:Mod=Z6_Integrity") -and
                    (@($d5Calls | Where-Object -FilterScript { $_ -like "REBOOT:*" }).Count -eq 0)

            return [PSCustomObject]@{
                D1Ok = $d1Ok; D1Det = ($d1Calls -join " | ")
                D2Ok = $d2Ok; D2Det = ($d2Calls -join " | ")
                D3Ok = $d3Ok; D3Det = ($d3Calls -join " | ")
                D4Ok = $d4Ok; D4Det = ($d4Calls -join " | ")
                D5Ok = $d5Ok; D5Det = ($d5Calls -join " | ")
            }
        }

    $doObj = if ($isoDoSvc.Output.Count -gt 0) { $isoDoSvc.Output[-1] } else { $null }
    Assert-UltixTest -Name "[DoSvc D1] Absent dosvc key returns `$false with zero SCM/reboot calls" `
        -Condition ((-not $isoDoSvc.HadErrors) -and ($null -ne $doObj) -and $doObj.D1Ok) `
        -Detail $(if ($isoDoSvc.HadErrors) { $isoDoSvc.Errors -join "; " } elseif ($null -ne $doObj) { $doObj.D1Det } else { "No result" })
    Assert-UltixTest -Name "[DoSvc D2] Start=4 unlocks to TargetStart(2), sets RebootRequired('Services (TI)') & returns `$true" `
        -Condition ((-not $isoDoSvc.HadErrors) -and ($null -ne $doObj) -and $doObj.D2Ok) `
        -Detail $(if ($null -ne $doObj) { $doObj.D2Det } else { "" })
    Assert-UltixTest -Name "[DoSvc D3] Start=3 without -ForceTargetStart preserves Start=3, zero reboot & returns `$false" `
        -Condition ((-not $isoDoSvc.HadErrors) -and ($null -ne $doObj) -and $doObj.D3Ok) `
        -Detail $(if ($null -ne $doObj) { $doObj.D3Det } else { "" })
    Assert-UltixTest -Name "[DoSvc D4+Null] Start=3 with -ForceTargetStart (and `$null Start fallback) enforces TargetStart(2), zero reboot & returns `$false" `
        -Condition ((-not $isoDoSvc.HadErrors) -and ($null -ne $doObj) -and $doObj.D4Ok -and $doObj.D5Ok) `
        -Detail $(if ($null -ne $doObj) { "D4=[$($doObj.D4Det)] | Null=[$($doObj.D5Det)]" } else { "" })

    # ------------------------------------------
    # 3. START-EXTERNALCONSOLEASYNC: DEFERRED TI UNLOCK, TITLE SANITIZATION & EXIT/REBOOT LATCHING
    # ------------------------------------------
    $isoExt = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Start-ExternalConsoleAsync", "Optimize-WinSXS", "Repair-SystemIntegrity") `
        -ScriptBlock {
            Set-StrictMode -Off

            $rec = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                RebootReasons = [System.Collections.Generic.List[string]]::new()
                TiCalls       = [System.Collections.Generic.List[string]]::new()
                CapturedTask  = $null
                LastProcArgs  = ""
                LastProcFile  = ""
                ProcWaited    = $false
                ProcDisposed  = $false
                MockExitCode  = 0
                CbsNow        = $false
                CbsAfterWait  = $false
            }

            Set-Item -Path "Function:\global:Confirm-Z6Operation" -Value {
                param($Title, $Message, $Icon)
                $null = $Title, $Message, $Icon
                return $true
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$rec.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value {
                param([string]$Reason = "")
                [void]$rec.RebootReasons.Add($Reason)
            } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value {
                param([string]$Module = "")
                [void]$rec.TiCalls.Add($Module)
            } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertCommand" -Value { param($CommandText, $Module) $null = $CommandText, $Module } -Force
            Set-Item -Path "Function:\global:Write-UltixExpertResult" -Value { param($OutputText, $ExitCode, $Module) $null = $OutputText, $ExitCode, $Module } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($p -like '*\RebootPending') { return [bool]$rec.CbsNow }
                return $false
            } -Force
            Set-Item -Path "Function:\global:Start-Process" -Value {
                [CmdletBinding()]
                param([string]$FilePath, [string]$ArgumentList = "", [switch]$PassThru)
                $null = $PassThru
                $rec.LastProcFile = $FilePath
                $rec.LastProcArgs = $ArgumentList
                $rec.ProcWaited   = $false
                $rec.ProcDisposed = $false
                $fake = [PSCustomObject]@{ ExitCode = [int]$rec.MockExitCode; Tracker = $rec }
                $fake | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {
                    $this.Tracker.ProcWaited = $true
                    $this.Tracker.CbsNow     = [bool]$this.Tracker.CbsAfterWait
                }
                $fake | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
                    $this.Tracker.ProcDisposed = $true
                }
                return $fake
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $rec.CapturedTask = @{
                    ScriptBlock = $ScriptBlock
                    Arguments   = $Arguments
                    OnComplete  = $OnComplete
                }
            } -Force

            # 3a. Defer Unlock-UltixTrustedInstaller off UI thread in Optimize-WinSXS & Repair-SystemIntegrity
            $rec.TiCalls.Clear(); $rec.CapturedTask = $null
            Optimize-WinSXS -ControlsToDisable @()
            $optUiZero = ($rec.TiCalls.Count -eq 0)
            $optFlagOn = ($null -ne $rec.CapturedTask) -and ($rec.CapturedTask.Arguments.Count -ge 3) -and ($rec.CapturedTask.Arguments[2] -eq $true)
            $extSb     = $rec.CapturedTask.ScriptBlock
            $extComp   = $rec.CapturedTask.OnComplete

            $rec.TiCalls.Clear(); $rec.CapturedTask = $null
            Repair-SystemIntegrity -ControlsToDisable @()
            $repUiZero = ($rec.TiCalls.Count -eq 0)
            $repFlagOn = ($null -ne $rec.CapturedTask) -and ($rec.CapturedTask.Arguments.Count -ge 3) -and ($rec.CapturedTask.Arguments[2] -eq $true)

            # Worker honors $NeedUnlockTI=$true vs $false
            $rec.TiCalls.Clear(); $rec.MockExitCode = 0; $rec.CbsNow = $false; $rec.CbsAfterWait = $false
            $wTrue = & $extSb "JobTrue" "echo ok" $true
            $tiOnTrueCount = $rec.TiCalls.Count
            $tiOnTrueMod   = if ($rec.TiCalls.Count -gt 0) { $rec.TiCalls[0] } else { "" }

            $rec.TiCalls.Clear()
            $wFalse = & $extSb "JobFalse" "echo ok" $false
            $tiOnFalseCount = $rec.TiCalls.Count
            $tiDeferOk = $optUiZero -and $optFlagOn -and $repUiZero -and $repFlagOn -and
                         ($tiOnTrueCount -eq 1) -and ($tiOnTrueMod -eq "Z6_Integrity") -and
                         ($tiOnFalseCount -eq 0) -and ($wTrue.ExitCode -eq 0) -and ($wFalse.ExitCode -eq 0)

            # 3b. Title sanitization of cmd.exe metacharacters (" & | < > ^) & WaitForExit/Dispose lifecycle
            $rec.MockExitCode = 0; $rec.CbsNow = $false; $rec.CbsAfterWait = $false
            $null = & $extSb 'Dirty "T" & | < > ^ Title' "echo test" $false
            $titleMatch = [regex]::Match($rec.LastProcArgs, 'title\s+([^&]+)&')
            $renderedTitle = if ($titleMatch.Success) { $titleMatch.Groups[1].Value.Trim() } else { "" }
            $sanitizedOk = ($rec.LastProcFile -eq "cmd.exe") -and
                           ($rec.LastProcArgs -match '^/v:on /c ') -and
                           (-not [string]::IsNullOrEmpty($renderedTitle)) -and
                           ($renderedTitle -notmatch '["&|<>^]') -and
                           ($renderedTitle -eq "Dirty T      Title") -and
                           $rec.ProcWaited -and $rec.ProcDisposed

            # 3c. End-to-end worker + -OnComplete exit/reboot matrix & poisoned pipeline resistance
            $runLatchCase = {
                param([int]$Code, [bool]$BeforeCbs, [bool]$AfterCbs, [bool]$PoisonPipe)
                $rec.GuiLogs.Clear(); $rec.RebootReasons.Clear()
                $rec.MockExitCode = $Code
                $rec.CbsNow       = $BeforeCbs
                $rec.CbsAfterWait = $AfterCbs
                $workerOut = & $extSb "LatchJob" "echo step" $false
                $pipeOut = if ($PoisonPipe) {
                    @(
                        "stray noise string",
                        999,
                        [PSCustomObject]@{ Unrelated = $true },
                        [PSCustomObject]@{ UltixExtConsoleResult = $true; Title = "StaleJob"; ExitCode = 777; RebootRequired = $true },
                        $workerOut,
                        "trailing noise"
                    )
                } else {
                    @($workerOut)
                }
                & $extComp $pipeOut
                return [PSCustomObject]@{
                    Worker  = $workerOut
                    Logs    = ($rec.GuiLogs -join "`n")
                    Reboots = @($rec.RebootReasons)
                }
            }

            # Case 1: Exit 0 without RebootPending (with poisoned pipeline)
            $c0Clean = & $runLatchCase 0 $false $false $true
            $case1Ok = (-not $c0Clean.Worker.RebootRequired) -and ($c0Clean.Reboots.Count -eq 0) -and
                       ($c0Clean.Logs -match '\[LatchJob\] completed successfully \(Exit Code: 0\)') -and
                       ($c0Clean.Logs -notmatch 'StaleJob') -and ($c0Clean.Logs -notmatch '\[\!\]')

            # Case 2: Exit 0 with newly created CBS\RebootPending (and pre-existing CBS\RebootPending does NOT false-latch)
            $c0NewRb = & $runLatchCase 0 $false $true $false
            $c0OldRb = & $runLatchCase 0 $true  $true $false
            $case2Ok = $c0NewRb.Worker.RebootRequired -and ($c0NewRb.Reboots -contains "Servicing/DISM") -and
                       ($c0NewRb.Logs -match '\[LatchJob\] completed successfully \(Exit Code: 0\)') -and
                       (-not $c0OldRb.Worker.RebootRequired) -and ($c0OldRb.Reboots.Count -eq 0)

            # Case 3: Exit 3010 -> Servicing/DISM reboot + 3010 message
            $c3010 = & $runLatchCase 3010 $false $false $true
            $case3Ok = $c3010.Worker.RebootRequired -and ($c3010.Reboots -contains "Servicing/DISM") -and
                       ($c3010.Logs -match 'Exit Code: 3010 - Reboot Required')

            # Case 4: Exit 1603 without RebootPending -> hex 0x00000643, no reboot flag
            $c1603 = & $runLatchCase 1603 $false $false $false
            $case4Ok = (-not $c1603.Worker.RebootRequired) -and ($c1603.Reboots.Count -eq 0) -and
                       ($c1603.Logs -match '\[\!\].*Exit Code: 1603 \(0x00000643\)') -and
                       ($c1603.Logs -notmatch 'Reboot Required flag was also latched')

            # Case 5: Exit 1603 WITH new CBS\RebootPending -> non-zero error NOT masked & reboot still latched
            $c1603Rb = & $runLatchCase 1603 $false $true $true
            $case5Ok = $c1603Rb.Worker.RebootRequired -and ($c1603Rb.Reboots -contains "Servicing/DISM") -and
                       ($c1603Rb.Logs -match '\[\!\].*Exit Code: 1603 \(0x00000643\).*Reboot Required flag was also latched by CBS/DISM')

            return [PSCustomObject]@{
                TiDeferOk     = $tiDeferOk
                TiDetail      = "OptUI=$optUiZero/$optFlagOn, RepUI=$repUiZero/$repFlagOn, WorkerT=$tiOnTrueCount($tiOnTrueMod), WorkerF=$tiOnFalseCount"
                SanitizedOk   = $sanitizedOk
                RenderedTitle = $renderedTitle
                Case1Ok       = $case1Ok
                Case2Ok       = $case2Ok
                Case3Ok       = $case3Ok
                Case4Ok       = $case4Ok
                Case5Ok       = $case5Ok
            }
        }

    $extObj = if ($isoExt.Output.Count -gt 0) { $isoExt.Output[-1] } else { $null }
    Assert-UltixTest -Name "[ExtConsole 3a] Optimize-WinSXS & Repair-SystemIntegrity defer Unlock-UltixTrustedInstaller off UI thread and honor `$NeedUnlockTI" `
        -Condition ((-not $isoExt.HadErrors) -and ($null -ne $extObj) -and $extObj.TiDeferOk) `
        -Detail $(if ($isoExt.HadErrors) { $isoExt.Errors -join "; " } elseif ($null -ne $extObj) { $extObj.TiDetail } else { "No result" })
    Assert-UltixTest -Name "[ExtConsole 3b] Start-ExternalConsoleAsync sanitizes metacharacters in `$Title and calls WaitForExit()/Dispose()" `
        -Condition ((-not $isoExt.HadErrors) -and ($null -ne $extObj) -and $extObj.SanitizedOk) `
        -Detail $(if ($null -ne $extObj) { "Title='$($extObj.RenderedTitle)'" } else { "" })
    Assert-UltixTest -Name "[ExtConsole 3c] Start-ExternalConsoleAsync latches Exit 0, 0+CBS RebootPending, 3010, 1603 (0x00000643), 1603+CBS & filters poisoned pipeline" `
        -Condition ((-not $isoExt.HadErrors) -and ($null -ne $extObj) -and $extObj.Case1Ok -and $extObj.Case2Ok -and $extObj.Case3Ok -and $extObj.Case4Ok -and $extObj.Case5Ok) `
        -Detail $(if ($null -ne $extObj) { "0=$($extObj.Case1Ok), 0+CBS=$($extObj.Case2Ok), 3010=$($extObj.Case3Ok), 1603=$($extObj.Case4Ok), 1603+CBS=$($extObj.Case5Ok)" } else { "" })

    # ------------------------------------------
    # 4. AUDITS, $ROWWINSXS -ONCOMPLETE & CONFIRM-Z6OPERATION GUARDS
    # ------------------------------------------

    # 4a. Invoke-SystemHealthAudit (3 IsVolumeDirty variants + CBS registry corruption + non-zero DISM exit)
    $isoHealth = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-SystemHealthAudit") `
        -ScriptBlock {
            Set-StrictMode -Off

            $origDef    = (Get-Command -Name "Invoke-SystemHealthAudit" -CommandType Function).Definition
            $nativeCall = '$dc = [WinUltix.NativeMethods]::IsVolumeDirty($sysDrive)'
            $virtDef    = $origDef.Replace($nativeCall, '$dc = Invoke-UltixMockIsVolumeDirty -Drive $sysDrive')
            if ($virtDef -eq $origDef) {
                throw "Failed to virtualize [WinUltix.NativeMethods]::IsVolumeDirty call in Invoke-SystemHealthAudit."
            }
            Set-Item -Path "Function:\local:Invoke-SystemHealthAudit_Virtual" -Value ([scriptblock]::Create($virtDef)) -Force

            $st = @{
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
                DismExit   = 0
                DirtyCode  = 0
                CbsProps   = $null
                CbsReboot  = $false
                SfcPending = $false
            }

            Set-Item -Path "Function:\global:Invoke-UltixMockIsVolumeDirty" -Value {
                param([string]$Drive)
                $null = $Drive
                return [int]$st.DirtyCode
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "") $null = $Module } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $FilePath, $Arguments, $Module
                return [int]$st.DismExit
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                return $st.CbsProps
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($p -like '*\RebootPending')   { return [bool]$st.CbsReboot }
                if ($p -like '*\PackagesPending') { return [bool]$st.SfcPending }
                return $false
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # V1: Clean (DISM=0, CBS clean, Dirty=0, queue clean)
            $st.GuiLogs.Clear(); $st.DismExit = 0; $st.DirtyCode = 0; $st.CbsProps = [PSCustomObject]@{ CorruptionFlags = 0; StoreCorrupt = 0; UnavailableRepairCount = 0 }; $st.CbsReboot = $false; $st.SfcPending = $false
            Invoke-SystemHealthAudit_Virtual -ControlsToDisable @()
            $log1 = $st.GuiLogs -join "`n"
            $v1Ok = ($log1 -match '\[OK\] DISM CheckHealth: No component store corruption') -and
                    ($log1 -match '\[OK\] NTFS Volume .*Clean \(VolumeDirty = False\)') -and
                    ($log1 -match '\[OK\] CBS Servicing Queue: Clean')

            # V2: Dirty bit = 1 + CBS CorruptionFlags = 1 (DISM still 0) + RebootPending
            $st.GuiLogs.Clear(); $st.DismExit = 0; $st.DirtyCode = 1; $st.CbsProps = [PSCustomObject]@{ CorruptionFlags = 1; StoreCorrupt = 0; UnavailableRepairCount = 0 }; $st.CbsReboot = $true; $st.SfcPending = $false
            Invoke-SystemHealthAudit_Virtual -ControlsToDisable @()
            $log2 = $st.GuiLogs -join "`n"
            $v2Ok = ($log2 -match '\[\!\] WARNING: DISM/CBS flagged store corruption') -and
                    ($log2 -match '\[\!\] WARNING: NTFS Volume .* has Dirty Bit set') -and
                    ($log2 -match '\[\!\] CBS Servicing Status: Pending reboot / package repair detected')

            # V2b: StoreCorrupt = 1 and UnavailableRepairCount = 2 also trigger CBS corruption detection
            $st.GuiLogs.Clear(); $st.DismExit = 0; $st.DirtyCode = 0; $st.CbsProps = [PSCustomObject]@{ CorruptionFlags = 0; StoreCorrupt = 1; UnavailableRepairCount = 0 }; $st.CbsReboot = $false; $st.SfcPending = $false
            Invoke-SystemHealthAudit_Virtual -ControlsToDisable @()
            $v2bStoreOk = (($st.GuiLogs -join "`n") -match '\[\!\] WARNING: DISM/CBS flagged store corruption')

            $st.GuiLogs.Clear(); $st.DismExit = 0; $st.DirtyCode = 0; $st.CbsProps = [PSCustomObject]@{ CorruptionFlags = 0; StoreCorrupt = 0; UnavailableRepairCount = 2 }; $st.CbsReboot = $false; $st.SfcPending = $false
            Invoke-SystemHealthAudit_Virtual -ControlsToDisable @()
            $v2bUnavOk = (($st.GuiLogs -join "`n") -match '\[\!\] WARNING: DISM/CBS flagged store corruption')

            # V3: IsVolumeDirty = -1 (query failure) + non-zero DISM exit code (1726 -> 0x000006BE) + PackagesPending
            $st.GuiLogs.Clear(); $st.DismExit = 1726; $st.DirtyCode = -1; $st.CbsProps = $null; $st.CbsReboot = $false; $st.SfcPending = $true
            Invoke-SystemHealthAudit_Virtual -ControlsToDisable @()
            $log3 = $st.GuiLogs -join "`n"
            $v3Ok = ($log3 -match '\[\!\] WARNING: DISM/CBS flagged store corruption.*DISM Exit: 1726 / 0x000006BE') -and
                    ($log3 -match '\[\!\] Could not query NTFS dirty bit .*FSCTL_IS_VOLUME_DIRTY returned -1') -and
                    ($log3 -match '\[\!\] CBS Servicing Status: Pending reboot / package repair detected')

            return [PSCustomObject]@{
                Ok     = ($v1Ok -and $v2Ok -and $v2bStoreOk -and $v2bUnavOk -and $v3Ok)
                Detail = "Clean=$v1Ok, Dirty+CorrFlags=$v2Ok, StoreCorrupt=$v2bStoreOk, UnavailRepair=$v2bUnavOk, QueryFail+DismErr=$v3Ok"
            }
        }
    $hObj = if ($isoHealth.Output.Count -gt 0) { $isoHealth.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Audit 4a] Invoke-SystemHealthAudit handles IsVolumeDirty (0/1/-1), CBS registry corruption markers & non-zero DISM exit" `
        -Condition ((-not $isoHealth.HadErrors) -and ($null -ne $hObj) -and $hObj.Ok) `
        -Detail $(if ($isoHealth.HadErrors) { $isoHealth.Errors -join "; " } elseif ($null -ne $hObj) { $hObj.Detail } else { "No result" })

    # 4b. Invoke-WMIAudit (healthy vs corrupted)
    $isoWmiAudit = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Invoke-WMIAudit") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                GuiLogs   = [System.Collections.Generic.List[string]]::new()
                WinMgmtEc = 0
                StdOut    = "WMI repository is consistent"
                StdErr    = ""
                CimThrow  = $false
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "", [switch]$CaptureOutput)
                $null = $FilePath, $Arguments, $Module, $CaptureOutput
                return [PSCustomObject]@{ ExitCode = [int]$st.WinMgmtEc; StdOut = $st.StdOut; StdErr = $st.StdErr }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $SuccessOutput, $Module
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Get-CimInstance" -Value {
                [CmdletBinding()]
                param([string]$Namespace = "", [string]$ClassName = "", [string[]]$Property = @())
                $null = $Namespace, $ClassName, $Property
                if ($st.CimThrow) { throw [System.InvalidOperationException]::new("Simulated CIM namespace failure") }
                return [PSCustomObject]@{ Caption = "MockOS" }
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Healthy
            $st.GuiLogs.Clear(); $st.WinMgmtEc = 0; $st.StdOut = "WMI repository is consistent"; $st.StdErr = ""; $st.CimThrow = $false
            Invoke-WMIAudit -ControlsToDisable @()
            $logOk = $st.GuiLogs -join "`n"
            $okHealthy = ($logOk -match '\[OK\] winmgmt /verifyrepository: WMI repository is consistent') -and
                         ($logOk -match '\[OK\] Core CIM namespaces')

            # Corrupted (non-zero verifyrepository + Get-CimInstance throw)
            $st.GuiLogs.Clear(); $st.WinMgmtEc = 1058; $st.StdOut = ""; $st.StdErr = "WMI repository is inconsistent"; $st.CimThrow = $true
            Invoke-WMIAudit -ControlsToDisable @()
            $logBad = $st.GuiLogs -join "`n"
            $okCorrupt = ($logBad -match '\[\!\] WARNING: winmgmt /verifyrepository failed: Exit Code 1058: WMI repository is inconsistent') -and
                         ($logBad -match '\[\!\] WARNING: CIM namespace query failed')

            return [PSCustomObject]@{
                Ok     = ($okHealthy -and $okCorrupt)
                Detail = "Healthy=$okHealthy, Corrupted=$okCorrupt"
            }
        }
    $waObj = if ($isoWmiAudit.Output.Count -gt 0) { $isoWmiAudit.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Audit 4b] Invoke-WMIAudit distinguishes healthy vs corrupted repository & CIM failure" `
        -Condition ((-not $isoWmiAudit.HadErrors) -and ($null -ne $waObj) -and $waObj.Ok) `
        -Detail $(if ($isoWmiAudit.HadErrors) { $isoWmiAudit.Errors -join "; " } elseif ($null -ne $waObj) { $waObj.Detail } else { "No result" })

    # 4c. $rowWinSxS -OnComplete (from Initialize-Z6UI): poisoned pipeline + 0x800F0806 error + IsDetected=$true/$false
    $isoWinSxSUi = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Initialize-Z6UI", "Get-WinSxSState") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                GuiLogs       = [System.Collections.Generic.List[string]]::new()
                WinSxSOnAudit = $null
                CapturedComp  = $null
                Disposables   = [System.Collections.Generic.List[System.IDisposable]]::new()
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:New-UltixActionRow" -Value {
                param($Parent, $Y, $MainRGB, $Text, $Description, $AuditDescription, $OnClick, $OnAudit)
                $null = $Parent, $Y, $MainRGB, $Description, $AuditDescription, $OnClick
                if ($Text -like '*WinSxS*') { $st.WinSxSOnAudit = $OnAudit }
                return [PSCustomObject]@{ Controls = [System.Windows.Forms.Control[]]@() }
            } -Force
            Set-Item -Path "Function:\global:New-UltixButton" -Value {
                param($Parent, $X, $Y, $RGB, $Text, $Description, $OnClick)
                $null = $Parent, $X, $Y, $RGB, $Text, $Description, $OnClick
                $btn = New-Object System.Windows.Forms.Button
                [void]$st.Disposables.Add($btn)
                return $btn
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ScriptBlock, $Arguments, $ControlsToDisable
                $st.CapturedComp = $OnComplete
            } -Force

            $tabCtrl = New-Object System.Windows.Forms.TabControl
            try {
                Initialize-Z6UI -TabControl $tabCtrl
                if ($null -eq $st.WinSxSOnAudit) { throw "Failed to capture WinSxS -OnAudit callback." }
                & $st.WinSxSOnAudit
                $onComp = $st.CapturedComp
                if ($null -eq $onComp) { throw "Failed to capture WinSxS -OnComplete callback." }

                # Case A: Error 0x800F0806 (-2146498554) with ErrorMessage & RebootPending amidst pipeline noise
                $st.GuiLogs.Clear()
                & $onComp @(
                    "noise text",
                    [PSCustomObject]@{ Foo = "Bar" },
                    [PSCustomObject]@{ ExitCode = -2146498554; ActionData = "Unavailable (DISM Error)"; IsDetected = $false; RebootPending = $true; ErrorMessage = "CBS pending operation" },
                    42
                )
                $errLog = $st.GuiLogs -join "`n"
                $errOk  = ($errLog -match '\[ERROR\].*0x800F0806') -and
                          ($errLog -match 'DISM Details: CBS pending operation') -and
                          ($errLog -match 'Pending CBS reboot detected') -and
                          ($errLog -notmatch 'Actual Store Size:')

                # Case B: Success IsDetected=$true (selects last valid object over stale object & noise)
                $st.GuiLogs.Clear()
                & $onComp @(
                    "stray text",
                    [PSCustomObject]@{ ExitCode = 0; ActionData = "9.99 GB"; IsDetected = $false; RebootPending = $false; ErrorMessage = "" },
                    [PSCustomObject]@{ ExitCode = 0; ActionData = "7.45 GB"; IsDetected = $true;  RebootPending = $true;  ErrorMessage = "" },
                    123
                )
                $detLog = $st.GuiLogs -join "`n"
                $detOk  = ($detLog -match 'Actual Store Size: 7\.45 GB') -and
                          ($detLog -notmatch '9\.99 GB') -and
                          ($detLog -match 'Pending CBS reboot detected') -and
                          ($detLog -match '\[\!\] Cleanup Recommended by OS')

                # Case C: Success IsDetected=$false, RebootPending=$false
                $st.GuiLogs.Clear()
                & $onComp @(
                    "noise",
                    [PSCustomObject]@{ ExitCode = 0; ActionData = "5.80 GB"; IsDetected = $false; RebootPending = $false; ErrorMessage = "" }
                )
                $clnLog = $st.GuiLogs -join "`n"
                $clnOk  = ($clnLog -match 'Actual Store Size: 5\.80 GB') -and
                          ($clnLog -notmatch 'Pending CBS reboot') -and
                          ($clnLog -match '\[OK\] CBS reports no mandatory cleanup')

                return [PSCustomObject]@{
                    Ok     = ($errOk -and $detOk -and $clnOk)
                    Detail = "Err0x800F0806=$errOk, Detected=$detOk, Clean=$clnOk"
                }
            } finally {
                foreach ($d in $st.Disposables) {
                    if ($null -ne $d) { $d.Dispose() }
                }
                if ($null -ne $tabCtrl) { $tabCtrl.Dispose() }
            }
        }
    $wsObj = if ($isoWinSxSUi.Output.Count -gt 0) { $isoWinSxSUi.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Audit 4c] `$rowWinSxS -OnComplete resists poisoned pipeline, handles 0x800F0806 error & IsDetected=`$true/`$false" `
        -Condition ((-not $isoWinSxSUi.HadErrors) -and ($null -ne $wsObj) -and $wsObj.Ok) `
        -Detail $(if ($isoWinSxSUi.HadErrors) { $isoWinSxSUi.Errors -join "; " } elseif ($null -ne $wsObj) { $wsObj.Detail } else { "No result" })

    # 4d. Confirm-Z6Operation ($false) cancellation guards across all 5 guarded operations
    $isoConfirm = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Optimize-WinSXS", "Repair-SystemIntegrity", "Clear-NetworkStack", "Repair-WindowsUpdateSubsystem", "Repair-UwpGamingRuntime") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                GuiLogs    = [System.Collections.Generic.List[string]]::new()
                AsyncCalls = 0
                ExtCalls   = 0
            }

            Set-Item -Path "Function:\global:Confirm-Z6Operation" -Value {
                param($Title, $Message, $Icon)
                $null = $Title, $Message, $Icon
                return $false
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $null = $LiteralPath, $Path
                return $false
            } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value {
                param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate)
                $null = $DeferUpdate
                [void]$st.GuiLogs.Add($Message)
            } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param($ScriptBlock, $Arguments, $OnComplete, $ControlsToDisable)
                $null = $ScriptBlock, $Arguments, $OnComplete, $ControlsToDisable
                $st.AsyncCalls++
            } -Force
            Set-Item -Path "Function:\global:Start-ExternalConsoleAsync" -Value {
                param($Title, $CommandChain, $ControlsToDisable, [switch]$UnlockTrustedInstaller)
                $null = $Title, $CommandChain, $ControlsToDisable, $UnlockTrustedInstaller
                $st.ExtCalls++
            } -Force

            $guardedFns = @(
                "Optimize-WinSXS",
                "Repair-SystemIntegrity",
                "Clear-NetworkStack",
                "Repair-WindowsUpdateSubsystem",
                "Repair-UwpGamingRuntime"
            )
            $failedFns = [System.Collections.Generic.List[string]]::new()
            foreach ($fn in $guardedFns) {
                $st.GuiLogs.Clear()
                $st.AsyncCalls = 0
                $st.ExtCalls   = 0
                & $fn -ControlsToDisable @()
                $joined = $st.GuiLogs -join "`n"
                if ($st.AsyncCalls -ne 0 -or $st.ExtCalls -ne 0 -or ($joined -notmatch 'cancelled by user')) {
                    [void]$failedFns.Add("${fn}(Async=$($st.AsyncCalls),Ext=$($st.ExtCalls))")
                }
            }
            return [PSCustomObject]@{
                Ok     = ($failedFns.Count -eq 0)
                Detail = $(if ($failedFns.Count -eq 0) { "5/5 cancelled cleanly" } else { $failedFns -join "; " })
            }
        }
    $cfObj = if ($isoConfirm.Output.Count -gt 0) { $isoConfirm.Output[-1] } else { $null }
    Assert-UltixTest -Name "[Guard 4d] Confirm-Z6Operation (`$false) aborts all 5 guarded Z6 operations with zero async launches" `
        -Condition ((-not $isoConfirm.HadErrors) -and ($null -ne $cfObj) -and $cfObj.Ok) `
        -Detail $(if ($isoConfirm.HadErrors) { $isoConfirm.Errors -join "; " } elseif ($null -ne $cfObj) { $cfObj.Detail } else { "No result" })

    # ------------------------------------------
    # 5. ISOLATED DRY-RUNS: ALL 7 FIRST-AID PROCEDURES
    # ------------------------------------------

    # 5a. Clear-NetworkStack (6/6 OK, winsock fail + ip reset OK fallback, 6/6 fail)
    $isoNet = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Clear-NetworkStack") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Logs    = [System.Collections.Generic.List[string]]::new()
                Reboots = [System.Collections.Generic.List[string]]::new()
                ExitMap = @{}
            }

            Set-Item -Path "Function:\global:Confirm-Z6Operation" -Value { param($Title, $Message, $Icon) $null = $Title, $Message, $Icon; return $true } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Set-UltixRebootRequired" -Value { param([string]$Reason = "") [void]$st.Reboots.Add($Reason) } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $Module
                $key = "$FilePath $($Arguments -join ' ')"
                if ($st.ExitMap.ContainsKey($key)) { return [int]$st.ExitMap[$key] }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: 6/6 OK -> Winsock reboot
            $st.Logs.Clear(); $st.Reboots.Clear(); $st.ExitMap = @{}
            Clear-NetworkStack -ControlsToDisable @()
            $n1Ok = ($st.Reboots.Count -eq 1) -and ($st.Reboots[0] -eq "Winsock") -and
                    (($st.Logs -join "`n") -match '\[OK\] Network stack refreshed \(6/6 commands succeeded')

            # Case 2: winsock fail + arp fail, ip reset OK -> TCP/IP Stack fallback reboot + 2/6 error report
            $st.Logs.Clear(); $st.Reboots.Clear()
            $st.ExitMap = @{
                "arp.exe -d *"            = 1
                "netsh.exe winsock reset" = 5
            }
            Clear-NetworkStack -ControlsToDisable @()
            $n2Log = $st.Logs -join "`n"
            $n2Ok  = ($st.Reboots.Count -eq 1) -and ($st.Reboots[0] -eq "TCP/IP Stack") -and
                     ($n2Log -match '\[\!\] Network stack refresh completed with 2/6 error\(s\)') -and
                     ($n2Log -match 'netsh winsock reset \(Exit 5\)')

            # Case 3: 6/6 fail -> [ERROR], zero reboot
            $st.Logs.Clear(); $st.Reboots.Clear()
            $st.ExitMap = @{
                "ipconfig.exe /flushdns"           = 1
                "arp.exe -d *"                     = 1
                "netsh.exe winhttp reset proxy"    = 1
                "netsh.exe winsock reset"          = 1
                "netsh.exe int ip reset"           = 1
                "netsh.exe int ipv6 reset"         = 1
            }
            Clear-NetworkStack -ControlsToDisable @()
            $n3Ok = ($st.Reboots.Count -eq 0) -and
                    (($st.Logs -join "`n") -match '\[ERROR\] Network stack refresh failed \(all 6 commands returned non-zero')

            return [PSCustomObject]@{
                Ok     = ($n1Ok -and $n2Ok -and $n3Ok)
                Detail = "AllOk=$n1Ok, FallbackTcpIp=$n2Ok, AllFail=$n3Ok"
            }
        }
    $netObj = if ($isoNet.Output.Count -gt 0) { $isoNet.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5a] Clear-NetworkStack: 6/6 OK (Winsock), Winsock fail + IP OK (TCP/IP Stack fallback) & 6/6 fail ([ERROR], no reboot)" `
        -Condition ((-not $isoNet.HadErrors) -and ($null -ne $netObj) -and $netObj.Ok) `
        -Detail $(if ($isoNet.HadErrors) { $isoNet.Errors -join "; " } elseif ($null -ne $netObj) { $netObj.Detail } else { "No result" })

    # 5b. Repair-TimeSynchronization (external NTP peer, local CMOS fallback localized/English, w32tm /resync failure)
    $isoTime = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Repair-TimeSynchronization") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Logs      = [System.Collections.Generic.List[string]]::new()
                ResyncEc  = 0
                SourceOut = "time.cloudflare.com,0x8"
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value { param([int]$Milliseconds = 0, [int]$Seconds = 0) $null = $Milliseconds, $Seconds } -Force
            Set-Item -Path "Function:\global:Stop-UltixService" -Value { param($ServiceName, $Module, [switch]$PassThru) $null = $ServiceName, $Module; if ($PassThru.IsPresent) { return $true } } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value { param($ServiceName, $StartValue, $Module) $null = $ServiceName, $StartValue, $Module } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value { param($Command, $Action, $SuccessOutput, $Module) $null = $Command, $Action, $SuccessOutput, $Module; return "Started" } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "", [switch]$CaptureOutput)
                $null = $FilePath, $Module
                $argLine = $Arguments -join " "
                if ($CaptureOutput.IsPresent) {
                    return [PSCustomObject]@{ ExitCode = 0; StdOut = $st.SourceOut; StdErr = "" }
                }
                if ($argLine -match '/resync') { return [int]$st.ResyncEc }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: External NTP peer -> [OK]
            $st.Logs.Clear(); $st.ResyncEc = 0; $st.SourceOut = "time.cloudflare.com,0x8"
            Repair-TimeSynchronization -ControlsToDisable @()
            $t1Ok = (($st.Logs -join "`n") -match '\[4/4\] \[OK\] System clock synchronized \(Active NTP Source: time\.cloudflare\.com,0x8\)')

            # Case 2a: Localized CMOS fallback ("Lokalny zegar CMOS") -> [!] fallback warning
            $st.Logs.Clear(); $st.ResyncEc = 0; $st.SourceOut = "Lokalny zegar CMOS"
            Repair-TimeSynchronization -ControlsToDisable @()
            $t2aLog = $st.Logs -join "`n"
            $t2aOk  = ($t2aLog -match '\[4/4\] \[\!\] Clock fell back to local hardware oscillator \(Lokalny zegar CMOS\)') -and ($t2aLog -notmatch '\[4/4\] \[OK\]')

            # Case 2b: English CMOS fallback ("Local CMOS Clock") -> [!] fallback warning
            $st.Logs.Clear(); $st.ResyncEc = 0; $st.SourceOut = "Local CMOS Clock"
            Repair-TimeSynchronization -ControlsToDisable @()
            $t2bLog = $st.Logs -join "`n"
            $t2bOk  = ($t2bLog -match '\[4/4\] \[\!\] Clock fell back to local hardware oscillator \(Local CMOS Clock\)') -and ($t2bLog -notmatch '\[4/4\] \[OK\]')

            # Case 3: w32tm /resync error -> [!] Active NTP sync failed + reported errors
            $st.Logs.Clear(); $st.ResyncEc = 5; $st.SourceOut = "pool.ntp.org,0x8"
            Repair-TimeSynchronization -ControlsToDisable @()
            $t3Log = $st.Logs -join "`n"
            $t3Ok  = ($t3Log -match '\[4/4\] \[\!\] Active NTP sync failed') -and ($t3Log -match 'w32tm /resync \(Exit 5\)')

            return [PSCustomObject]@{
                Ok     = ($t1Ok -and $t2aOk -and $t2bOk -and $t3Ok)
                Detail = "PeerOk=$t1Ok, CmosPl=$t2aOk, CmosEn=$t2bOk, ResyncFail=$t3Ok"
            }
        }
    $tmObj = if ($isoTime.Output.Count -gt 0) { $isoTime.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5b] Repair-TimeSynchronization: external NTP OK, localized/English CMOS fallback warning & /resync error" `
        -Condition ((-not $isoTime.HadErrors) -and ($null -ne $tmObj) -and $tmObj.Ok) `
        -Detail $(if ($isoTime.HadErrors) { $isoTime.Errors -join "; " } elseif ($null -ne $tmObj) { $tmObj.Detail } else { "No result" })

    # 5c. Repair-WMIRepository (auto-unlock Start=4, continue to /salvagerepository on verify fail, salvage & wmiadap error reporting)
    $isoWmiRep = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Repair-WMIRepository") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Logs      = [System.Collections.Generic.List[string]]::new()
                Calls     = [System.Collections.Generic.List[string]]::new()
                WmiStart  = 4
                VerifyEc  = 1
                SalvageEc = 0
                WmiAdapEc = 0
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                return [PSCustomObject]@{ Start = [int]$st.WmiStart }
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [switch]$StartService, [string]$Module = "")
                $null = $Module
                [void]$st.Calls.Add("UNLOCK:${ServiceName}:${StartValue}:Start=$($StartService.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param($Command, $Action, $SuccessOutput, $Module)
                $null = $Action, $SuccessOutput, $Module
                [void]$st.Calls.Add("STEP:$Command")
                return "OK"
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "", [switch]$CaptureOutput)
                $null = $Module
                $argLine = $Arguments -join " "
                [void]$st.Calls.Add("EXE:$FilePath $argLine")
                if ($argLine -match '/verifyrepository') {
                    return [PSCustomObject]@{ ExitCode = [int]$st.VerifyEc; StdOut = ""; StdErr = "Verify mismatch" }
                }
                if ($argLine -match '/salvagerepository') {
                    if ($CaptureOutput.IsPresent) {
                        return [PSCustomObject]@{ ExitCode = [int]$st.SalvageEc; StdOut = "WMI repository salvaged"; StdErr = "Salvage failure" }
                    }
                }
                return [int]$st.WmiAdapEc
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: Winmgmt Start=4 auto-unlocked, /verifyrepository fails but continues to /salvagerepository -> [OK]
            $st.Logs.Clear(); $st.Calls.Clear(); $st.WmiStart = 4; $st.VerifyEc = 1; $st.SalvageEc = 0; $st.WmiAdapEc = 0
            Repair-WMIRepository -ControlsToDisable @()
            $w1Log = $st.Logs -join "`n"
            $w1Ok  = ($st.Calls -contains "UNLOCK:Winmgmt:2:Start=True") -and
                     ($st.Calls -contains "EXE:winmgmt.exe /verifyrepository") -and
                     ($st.Calls -contains "EXE:winmgmt.exe /salvagerepository") -and
                     ($st.Calls -contains "EXE:wmiadap.exe /f") -and
                     ($w1Log -match 'proceeding to salvage') -and
                     ($w1Log -match '\[OK\] WMI Repository verification and salvage routine finished cleanly')

            # Case 2: Winmgmt Start=2, /salvagerepository fails + wmiadap /f fails -> error summary
            $st.Logs.Clear(); $st.Calls.Clear(); $st.WmiStart = 2; $st.VerifyEc = 0; $st.SalvageEc = 2; $st.WmiAdapEc = 5
            Repair-WMIRepository -ControlsToDisable @()
            $w2Log = $st.Logs -join "`n"
            $w2Ok  = ($st.Calls -contains "STEP:Start-Service -Name 'Winmgmt'") -and
                     ($w2Log -match 'winmgmt /salvagerepository failed: Exit Code 2') -and
                     ($w2Log -match 'wmiadap\.exe /f returned non-zero Exit Code: 5') -and
                     ($w2Log -match 'SalvageFailed=True, wmiadap Exit=5')

            return [PSCustomObject]@{
                Ok     = ($w1Ok -and $w2Ok)
                Detail = "AutoUnlock+Continue=$w1Ok, SalvageAndAdapErr=$w2Ok"
            }
        }
    $wrObj = if ($isoWmiRep.Output.Count -gt 0) { $isoWmiRep.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5c] Repair-WMIRepository: auto-unlocks Start=4, continues past verify error & reports salvage/wmiadap errors" `
        -Condition ((-not $isoWmiRep.HadErrors) -and ($null -ne $wrObj) -and $wrObj.Ok) `
        -Detail $(if ($isoWmiRep.HadErrors) { $isoWmiRep.Errors -join "; " } elseif ($null -ne $wrObj) { $wrObj.Detail } else { "No result" })

    # 5d. Clear-ShellIconCache (Stop-UltixProcess -> purge DB -> Restart-UltixExplorerSafe BEFORE ie4uinit -show -> safety-net finally on throw)
    $isoIcon = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Clear-ShellIconCache") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockDir = "$env:SystemDrive\__WinUltix_Mock__\Explorer"
            $st = @{
                Logs        = [System.Collections.Generic.List[string]]::new()
                Timeline    = [System.Collections.Generic.List[string]]::new()
                ThrowOnStop = $false
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value { param([int]$Milliseconds = 0, [int]$Seconds = 0) $null = $Milliseconds, $Seconds } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                $n = [string](@($Name)[0])
                [void]$st.Timeline.Add("STOP:$n")
                if ($st.ThrowOnStop) { throw [System.InvalidOperationException]::new("Simulated explorer stop exception") }
                if ($PassThru.IsPresent) {
                    return [PSCustomObject]@{ Found = 1; Killed = 1; Exited = 0; Failed = 0; AllTerminated = $true }
                }
                return 1
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return (($p -like '*\Microsoft\Windows\Explorer') -or ($p -like '*\IconCache.db'))
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [switch]$File, [switch]$Force)
                $null = $File, $Force
                if ($Path -like '*iconcache*.db') {
                    return @([PSCustomObject]@{ Name = "iconcache_32.db"; FullName = "$mockDir\iconcache_32.db"; Attributes = "Hidden" })
                }
                if ($Path -like '*thumbcache*.db') {
                    return @([PSCustomObject]@{ Name = "thumbcache_96.db"; FullName = "$mockDir\thumbcache_96.db"; Attributes = "Hidden" })
                }
                return @()
            } -Force
            Set-Item -Path "Function:\global:Get-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [switch]$Force)
                $null = $Force
                return [PSCustomObject]@{ Name = "IconCache.db"; FullName = $LiteralPath; Attributes = "Hidden" }
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [switch]$Force)
                $null = $Force
                $leaf = Split-Path -Path $LiteralPath -Leaf
                [void]$st.Timeline.Add("DEL:$leaf")
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param($Command, $Action, $SuccessOutput, $Module)
                $null = $Command, $SuccessOutput, $Module
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Restart-UltixExplorerSafe" -Value {
                param([string]$Module = "")
                $null = $Module
                [void]$st.Timeline.Add("RESTART_EXPLORER")
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $Module
                [void]$st.Timeline.Add("EXE:$FilePath $($Arguments -join ' ')")
                return 0
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: Happy path sequence
            $st.Logs.Clear(); $st.Timeline.Clear(); $st.ThrowOnStop = $false
            Clear-ShellIconCache -ControlsToDisable @()
            $tl1         = @($st.Timeline)
            $idxStop     = [Array]::IndexOf($tl1, "STOP:explorer")
            $idxDelIcon  = [Array]::IndexOf($tl1, "DEL:iconcache_32.db")
            $idxDelThumb = [Array]::IndexOf($tl1, "DEL:thumbcache_96.db")
            $idxFirstRst = [Array]::IndexOf($tl1, "RESTART_EXPLORER")
            $idxIe4      = [Array]::IndexOf($tl1, "EXE:ie4uinit.exe -show")
            $idxLastRst  = [Array]::LastIndexOf($tl1, "RESTART_EXPLORER")
            $ic1Ok = ($idxStop -ge 0) -and ($idxDelIcon -gt $idxStop) -and ($idxDelThumb -gt $idxStop) -and
                     ($idxFirstRst -gt $idxDelThumb) -and ($idxIe4 -gt $idxFirstRst) -and ($idxLastRst -gt $idxIe4) -and
                     (($st.Logs -join "`n") -match '\[4/4\] \[OK\] Shell Icon & Thumbnail caches rebuilt cleanly')

            # Case 2: Exception mid-run still triggers safety-net Restart-UltixExplorerSafe in finally
            $st.Logs.Clear(); $st.Timeline.Clear(); $st.ThrowOnStop = $true
            Clear-ShellIconCache -ControlsToDisable @()
            $tl2   = @($st.Timeline)
            $ic2Ok = ($tl2 -contains "RESTART_EXPLORER") -and (-not ($tl2 -contains "EXE:ie4uinit.exe -show")) -and
                     (($st.Logs -join "`n") -match 'Failed to rebuild Icon/Thumbnail cache')

            return [PSCustomObject]@{
                Ok     = ($ic1Ok -and $ic2Ok)
                Detail = "OrderOk=$ic1Ok (tl=$($tl1 -join ' -> ')), FinallySafetyNet=$ic2Ok"
            }
        }
    $icObj = if ($isoIcon.Output.Count -gt 0) { $isoIcon.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5d] Clear-ShellIconCache: Stop explorer -> purge DB -> Restart-UltixExplorerSafe before ie4uinit -show + finally safety-net" `
        -Condition ((-not $isoIcon.HadErrors) -and ($null -ne $icObj) -and $icObj.Ok) `
        -Detail $(if ($isoIcon.HadErrors) { $isoIcon.Errors -join "; " } elseif ($null -ne $icObj) { $icObj.Detail } else { "No result" })

    # 5e. Repair-PrintSubsystem (auto-heal Spooler Start=4->2, PrintWorkflowUserSvc_* .Dispose(), recovery Start-Service on throw)
    $isoPrint = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Repair-PrintSubsystem") `
        -ScriptBlock {
            Set-StrictMode -Off

            $mockPrintersDir = "$env:SystemDrive\__WinUltix_Mock__\PRINTERS"
            $st = @{
                Logs         = [System.Collections.Generic.List[string]]::new()
                Calls        = [System.Collections.Generic.List[string]]::new()
                SpoolerStart = 4
                WfDisposed   = 0
                ThrowOnStop  = $false
            }

            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value { param([int]$Milliseconds = 0, [int]$Seconds = 0) $null = $Milliseconds, $Seconds } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $LiteralPath, $Path, $Name
                return [PSCustomObject]@{ Start = [int]$st.SpoolerStart }
            } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value {
                param([string]$Module = "")
                [void]$st.Calls.Add("UNLOCK_TI:$Module")
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [string]$Module = "")
                $null = $Module
                [void]$st.Calls.Add("SCM:${ServiceName}=${StartValue}")
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixService" -Value {
                param([string]$ServiceName, [switch]$IncludePerUserInstances, [string]$Module = "", [switch]$PassThru)
                $null = $Module
                [void]$st.Calls.Add("STOPSVC:${ServiceName}:PerUser=$($IncludePerUserInstances.IsPresent)")
                if ($st.ThrowOnStop -and $ServiceName -eq "Spooler") {
                    throw [System.InvalidOperationException]::new("Simulated Spooler stop crash")
                }
                if ($PassThru.IsPresent) { return $true }
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Name, $Module
                if ($PassThru.IsPresent) { return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true } }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -like '*\spool\PRINTERS')
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$Path = "", [string[]]$Include = @(), [switch]$File, [switch]$Force)
                $null = $Path, $Include, $File, $Force
                return @([PSCustomObject]@{ Name = "00001.SPL"; FullName = "$mockPrintersDir\00001.SPL"; Attributes = "Archive" })
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [switch]$Force)
                $null = $Force
                [void]$st.Calls.Add("DEL:" + (Split-Path -Path $LiteralPath -Leaf))
            } -Force
            Set-Item -Path "Function:\global:Get-Service" -Value {
                [CmdletBinding()]
                param([string[]]$Name = @())
                $null = $Name
                $s1 = [PSCustomObject]@{ Name = "PrintWorkflowUserSvc_1a2b"; Status = "Running"; Tracker = $st }
                $s1 | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Tracker.WfDisposed++ }
                $s2 = [PSCustomObject]@{ Name = "PrintWorkflowUserSvc_9z9z"; Status = "Stopped"; Tracker = $st }
                $s2 | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Tracker.WfDisposed++ }
                return @($s1, $s2)
            } -Force
            Set-Item -Path "Function:\global:Start-Service" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                [void]$st.Calls.Add("STARTSVC:$Name")
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $SuccessOutput, $Module
                [void]$st.Calls.Add("STEP:$Command")
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: Auto-heal Start=4->2, purge .SPL, cycle active PrintWorkflowUserSvc_* & Dispose 2/2
            $st.Logs.Clear(); $st.Calls.Clear(); $st.SpoolerStart = 4; $st.WfDisposed = 0; $st.ThrowOnStop = $false
            Repair-PrintSubsystem -ControlsToDisable @()
            $p1Ok = ($st.Calls -contains "UNLOCK_TI:Z6_Integrity") -and
                    ($st.Calls -contains "SCM:Spooler=2") -and
                    ($st.Calls -contains "DEL:00001.SPL") -and
                    ($st.Calls -contains "STOPSVC:PrintWorkflowUserSvc:PerUser=True") -and
                    ($st.Calls -contains "STARTSVC:PrintWorkflowUserSvc_1a2b") -and
                    (-not ($st.Calls -contains "STARTSVC:PrintWorkflowUserSvc_9z9z")) -and
                    ($st.Calls -contains "STARTSVC:Spooler") -and
                    ($st.WfDisposed -eq 2) -and
                    (($st.Logs -join "`n") -match '\[OK\] Print Spooler service is back online')

            # Case 2: Exception triggers recovery Start-Service -Name 'Spooler' (Recovery)
            $st.Logs.Clear(); $st.Calls.Clear(); $st.SpoolerStart = 2; $st.WfDisposed = 0; $st.ThrowOnStop = $true
            Repair-PrintSubsystem -ControlsToDisable @()
            $p2Ok = ($st.Calls -contains "STEP:Start-Service -Name 'Spooler' (Recovery)") -and
                    ($st.Calls -contains "STARTSVC:Spooler") -and
                    (($st.Logs -join "`n") -match 'Failed to reset print subsystem')

            return [PSCustomObject]@{
                Ok     = ($p1Ok -and $p2Ok)
                Detail = "AutoHeal+WfDispose=$p1Ok (Disp=$($st.WfDisposed)), RecoveryStart=$p2Ok"
            }
        }
    $prObj = if ($isoPrint.Output.Count -gt 0) { $isoPrint.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5e] Repair-PrintSubsystem: auto-heals Spooler 4->2, disposes PrintWorkflowUserSvc_* & recovers Spooler on throw" `
        -Condition ((-not $isoPrint.HadErrors) -and ($null -ne $prObj) -and $prObj.Ok) `
        -Detail $(if ($isoPrint.HadErrors) { $isoPrint.Errors -join "; " } elseif ($null -ne $prObj) { $prObj.Detail } else { "No result" })

    # 5f. Repair-WindowsUpdateSubsystem (regsvr32 0/4/error, Remove-UltixDirectoryTree partial skip, finally 5 services + DoSvc delegation + live Status .Dispose())
    $isoWu = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Repair-WindowsUpdateSubsystem") `
        -ScriptBlock {
            Set-StrictMode -Off

            $st = @{
                Logs         = [System.Collections.Generic.List[string]]::new()
                RmDirs       = [System.Collections.Generic.List[string]]::new()
                SvcRestores  = [System.Collections.Generic.List[string]]::new()
                DoSvcCalls   = [System.Collections.Generic.List[string]]::new()
                RegSvrCalls  = 0
                ScDisposed   = 0
                InjectDllErr = $false
                InjectSkip   = $false
                WuauservDead = $false
            }

            Set-Item -Path "Function:\global:Confirm-Z6Operation" -Value { param($Title, $Message, $Icon) $null = $Title, $Message, $Icon; return $true } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Start-Sleep" -Value { param([int]$Milliseconds = 0, [int]$Seconds = 0) $null = $Milliseconds, $Seconds } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "") $null = $Module } -Force
            Set-Item -Path "Function:\global:Stop-UltixService" -Value { param($ServiceName, $Module, [switch]$PassThru) $null = $ServiceName, $Module; if ($PassThru.IsPresent) { return $true } } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                return ($p -match '\\Services\\(cryptSvc|bits|wuauserv|dosvc|msiserver)$')
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([Parameter(ValueFromRemainingArguments=$true)]$Rest)
                $null = $Rest
                return @()
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([Parameter(ValueFromRemainingArguments=$true)]$Rest)
                $null = $Rest
                throw "Safety guard: Remove-Item must not run in WU mock."
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Path, $Name
                if ($LiteralPath -like '*\cryptSvc') { return [PSCustomObject]@{ Start = 4 } }
                if ($LiteralPath -like '*\wuauserv') { return [PSCustomObject]@{} }
                return [PSCustomObject]@{ Start = 3 }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param($Command, $Action, $SuccessOutput, $Module)
                $null = $Command, $SuccessOutput, $Module
                return (& $Action)
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixDirectoryTree" -Value {
                param([string]$Path, [switch]$KeepRoot, [string]$Module = "")
                $null = $Module
                [void]$st.RmDirs.Add("${Path}:KeepRoot=$($KeepRoot.IsPresent)")
                if ($st.InjectSkip -and $st.RmDirs.Count -eq 1) {
                    return [PSCustomObject]@{ Deleted = 3; Skipped = 2; BytesFreed = [int64]1024; FirstError = "Simulated lock" }
                }
                return [PSCustomObject]@{ Deleted = 5; Skipped = 0; BytesFreed = [int64]2048; FirstError = "" }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $FilePath, $Arguments, $Module
                $st.RegSvrCalls++
                if ($st.RegSvrCalls -eq 1) { return 4 }
                if ($st.InjectDllErr -and $st.RegSvrCalls -eq 2) { return 3 }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Unlock-UltixProtectedDoSvc" -Value {
                param([int]$TargetStart = 2, [switch]$ForceTargetStart, [switch]$StartService, [string]$Module = "")
                [void]$st.DoSvcCalls.Add("Target=${TargetStart}:Force=$($ForceTargetStart.IsPresent):Start=$($StartService.IsPresent):Mod=${Module}")
                return $false
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [switch]$StartService, [string]$Module = "")
                $null = $Module
                [void]$st.SvcRestores.Add("${ServiceName}:${StartValue}:Start=$($StartService.IsPresent)")
            } -Force
            Set-Item -Path "Function:\global:Get-Service" -Value {
                [CmdletBinding()]
                param([string]$Name = "")
                $initStatus = if ($st.WuauservDead -and $Name -eq "wuauserv") {
                    "Stopped"
                } elseif ($Name -eq "bits") {
                    "StartPending"
                } else {
                    "Running"
                }
                $obj = [PSCustomObject]@{ Name = $Name; Status = $initStatus; Tracker = $st }
                $obj | Add-Member -MemberType ScriptMethod -Name Refresh -Value {
                    if ($this.Status -eq "StartPending") { $this.Status = "Running" }
                }
                $obj | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
                    $this.Tracker.ScDisposed++
                }
                return $obj
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Case 1: Clean pass (regsvr32 exit 0 + exit 4 N/A, 5 services restored, 4 live Running checked & disposed)
            $st.Logs.Clear(); $st.RmDirs.Clear(); $st.SvcRestores.Clear(); $st.DoSvcCalls.Clear()
            $st.RegSvrCalls = 0; $st.ScDisposed = 0; $st.InjectDllErr = $false; $st.InjectSkip = $false; $st.WuauservDead = $false
            Repair-WindowsUpdateSubsystem -ControlsToDisable @()
            $wu1Log = $st.Logs -join "`n"
            $wu1Ok  = ($st.RegSvrCalls -ge 2) -and
                      ($wu1Log -match '1 N/A on this OS build') -and
                      ($wu1Log -match '\[5/5\] \[OK\] Windows Update, Delivery Optimization & Cryptographic services restored and online') -and
                      ($st.DoSvcCalls.Count -eq 1) -and ($st.DoSvcCalls[0] -eq "Target=2:Force=False:Start=True:Mod=Z6_Integrity") -and
                      ($st.SvcRestores -contains "cryptSvc:2:Start=True") -and
                      ($st.SvcRestores -contains "bits:3:Start=True") -and
                      ($st.SvcRestores -contains "wuauserv:3:Start=True") -and
                      ($st.SvcRestores -contains "msiserver:3:Start=False") -and
                      ($st.ScDisposed -eq 4)

            # Case 2: Error pass (partial dir skip + regsvr32 exit 3 + wuauserv Status=Stopped)
            $st.Logs.Clear(); $st.RmDirs.Clear(); $st.SvcRestores.Clear(); $st.DoSvcCalls.Clear()
            $st.RegSvrCalls = 0; $st.ScDisposed = 0; $st.InjectDllErr = $true; $st.InjectSkip = $true; $st.WuauservDead = $true
            Repair-WindowsUpdateSubsystem -ControlsToDisable @()
            $wu2Log   = $st.Logs -join "`n"
            $dirCheck = if ($st.RmDirs.Count -ge 1) {
                ($wu2Log -match '\[3/5\] \[\!\] Catroot2/DataStore flush partial') -and ($wu2Log -match 'Simulated lock')
            } else {
                $true
            }
            $wu2Ok = $dirCheck -and
                     ($wu2Log -match '\[4/5\] \[\!\].*1 failed:.*\(Exit 3\)') -and
                     ($wu2Log -match "Service 'wuauserv' is not running after restore \(Current: Stopped\)") -and
                     ($wu2Log -match '\[5/5\] \[\!\] Service restoration completed with 1 failure\(s\)') -and
                     ($st.ScDisposed -eq 4)

            return [PSCustomObject]@{
                Ok     = ($wu1Ok -and $wu2Ok)
                Detail = "CleanPass=$wu1Ok, ErrPass=$wu2Ok, RmDirs=$($st.RmDirs.Count), RegCalls=$($st.RegSvrCalls), ScDisp=$($st.ScDisposed)"
            }
        }
    $wuObj = if ($isoWu.Output.Count -gt 0) { $isoWu.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5f] Repair-WindowsUpdateSubsystem: regsvr32 (0/4/err), partial dir skip, 5-service finally restore (DoSvc delegation) & live Status .Dispose()" `
        -Condition ((-not $isoWu.HadErrors) -and ($null -ne $wuObj) -and $wuObj.Ok) `
        -Detail $(if ($isoWu.HadErrors) { $isoWu.Errors -join "; " } elseif ($null -ne $wuObj) { $wuObj.Detail } else { "No result" })

    # 5g. Repair-UwpGamingRuntime (offline mode: $svcMap null->map, DoSvc -ForceTargetStart, single-svc fault isolation, Deprovisioned -EscalateAcl, ProxyEnable try/catch & AppVersion -Arguments)
    $isoUwp = Invoke-UltixIsolatedRunspace `
        -PreloadFunctions @("Repair-UwpGamingRuntime") `
        -ScriptBlock {
            Set-StrictMode -Off

            $deprovRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Appx\AppxAllUserStore\Deprovisioned"
            $mockStore  = "$env:SystemDrive\__WinUltix_Mock__\StoreLocalCache"
            Set-Variable -Name "AppVersion" -Scope Global -Value "v3.99-test"

            $st = @{
                Logs           = [System.Collections.Generic.List[string]]::new()
                CapturedArgs   = $null
                SvcCalls       = [ordered]@{}
                DoSvcCall      = ""
                DeprovKeys     = @()
                RegRemCalls    = [System.Collections.Generic.List[PSCustomObject]]::new()
                ProxyCalls     = 0
                OfflineChecked = $false
                UnexpectedDel  = $false
                InjectFaults   = $true
            }

            Set-Item -Path "Function:\global:Confirm-Z6Operation" -Value { param($Title, $Message, $Icon) $null = $Title, $Message, $Icon; return $true } -Force
            Set-Item -Path "Function:\global:Write-GUI" -Value { param([AllowEmptyString()][string]$Message = "", [switch]$DeferUpdate) $null = $Message, $DeferUpdate } -Force
            Set-Item -Path "Function:\global:Update-Progress" -Value { param([int]$Percent) $null = $Percent } -Force
            Set-Item -Path "Function:\global:Unlock-UltixTrustedInstaller" -Value { param([string]$Module = "") $null = $Module } -Force
            Set-Item -Path "Function:\global:Test-Path" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "")
                $p = if (-not [string]::IsNullOrEmpty($LiteralPath)) { $LiteralPath } else { $Path }
                if ($p -eq $deprovRoot) { return $true }
                if ($p -match '\\Services\\(AppXSvc|ClipSVC|StateRepository|dosvc|GamingServices)$') { return $true }
                return $false
            } -Force
            Set-Item -Path "Function:\global:Get-ItemProperty" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [string[]]$Name = @())
                $null = $Path, $Name
                if ($LiteralPath -like '*\AppXSvc')         { return [PSCustomObject]@{} }
                if ($LiteralPath -like '*\ClipSVC')         { return [PSCustomObject]@{ Start = 2 } }
                if ($LiteralPath -like '*\StateRepository') { return [PSCustomObject]@{ Start = 4 } }
                if ($LiteralPath -like '*\GamingServices')  { return [PSCustomObject]@{ Start = 4 } }
                return $null
            } -Force
            Set-Item -Path "Function:\global:Unlock-UltixProtectedDoSvc" -Value {
                param([int]$TargetStart = 2, [switch]$ForceTargetStart, [switch]$StartService, [string]$Module = "")
                $st.DoSvcCall = "Target=${TargetStart}:Force=$($ForceTargetStart.IsPresent):Start=$($StartService.IsPresent):Mod=${Module}"
                return $false
            } -Force
            Set-Item -Path "Function:\global:Set-ProtectedServiceStart" -Value {
                param([string]$ServiceName, [int]$StartValue, [switch]$StartService, [string]$Module = "")
                $null = $StartService, $Module
                $st.SvcCalls[$ServiceName] = [int]$StartValue
                if ($st.InjectFaults -and $ServiceName -eq "ClipSVC") {
                    throw [System.InvalidOperationException]::new("Simulated ClipSVC SCM failure")
                }
            } -Force
            Set-Item -Path "Function:\global:Get-ChildItem" -Value {
                [CmdletBinding()]
                param([string]$LiteralPath = "", [string]$Path = "", [switch]$Directory)
                $null = $Directory
                if ($LiteralPath -eq $deprovRoot) {
                    $st.DeprovKeys = @(
                        [WinUltix.TestMockDeprovKey]::new("Microsoft.WindowsStore_8wekyb3d8bbwe")
                        [WinUltix.TestMockDeprovKey]::new("Microsoft.DesktopAppInstaller_8wekyb3d8bbwe")
                        [WinUltix.TestMockDeprovKey]::new("Contoso.UnrelatedApp_1234")
                    )
                    return $st.DeprovKeys
                }
                if ($Path -like '*Microsoft.WindowsStore_*\LocalCache') {
                    return @([PSCustomObject]@{ FullName = $mockStore })
                }
                return @()
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixRegItem" -Value {
                param([string]$Path, [switch]$IgnoreMissing, [switch]$EscalateAcl, [string]$Module = "")
                [void]$st.RegRemCalls.Add([PSCustomObject]@{
                    Path          = $Path
                    IgnoreMissing = $IgnoreMissing.IsPresent
                    EscalateAcl   = $EscalateAcl.IsPresent
                    Module        = $Module
                })
                if ($st.InjectFaults -and $Path -like '*Microsoft.DesktopAppInstaller_*') {
                    throw [System.UnauthorizedAccessException]::new("Simulated Deprovisioned lock")
                }
            } -Force
            Set-Item -Path "Function:\global:Stop-UltixProcess" -Value {
                param([string[]]$Name, [string]$Module = "", [switch]$PassThru)
                $null = $Name, $Module
                if ($PassThru.IsPresent) { return [PSCustomObject]@{ Found = 0; Killed = 0; Exited = 0; Failed = 0; AllTerminated = $true } }
                return 0
            } -Force
            Set-Item -Path "Function:\global:Remove-UltixDirectoryTree" -Value {
                param([string]$Path, [switch]$KeepRoot, [string]$Module = "")
                $null = $Path, $KeepRoot, $Module
                return [PSCustomObject]@{ Deleted = 2; Skipped = 0; BytesFreed = [int64]512; FirstError = "" }
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixStep" -Value {
                param([string]$Command, [scriptblock]$Action, [string]$SuccessOutput = "", [string]$Module = "")
                $null = $Command, $Action, $SuccessOutput, $Module
                return "Mocked step OK"
            } -Force
            Set-Item -Path "Function:\global:Get-AppxPackage" -Value {
                [CmdletBinding()]
                param([switch]$AllUsers)
                $null = $AllUsers
                return @()
            } -Force
            Set-Item -Path "Function:\global:Invoke-UltixExe" -Value {
                param([string]$FilePath, [string[]]$Arguments = @(), [string]$Module = "")
                $null = $FilePath, $Arguments, $Module
                return 0
            } -Force
            Set-Item -Path "Function:\global:Set-UltixRegValue" -Value {
                param([string]$Path, [string]$Name = "", $Value = $null, [string]$Type = "", [string]$Module = "")
                $null = $Path, $Value, $Type, $Module
                if ($Name -eq "ProxyEnable") {
                    $st.ProxyCalls++
                    if ($st.InjectFaults) {
                        throw [System.UnauthorizedAccessException]::new("Simulated ProxyEnable write denial")
                    }
                }
            } -Force
            Set-Item -Path "Function:\global:Get-UltixActiveNetworkAdapters" -Value {
                $st.OfflineChecked = $true
                return @()
            } -Force
            Set-Item -Path "Function:\global:Remove-Item" -Value {
                [CmdletBinding()]
                param([Parameter(ValueFromRemainingArguments=$true)]$Rest)
                $null = $Rest
                $st.UnexpectedDel = $true
                throw "Safety guard: Remove-Item must not run in offline mock."
            } -Force
            Set-Item -Path "Function:\global:Invoke-AsyncTask" -Value {
                param([scriptblock]$ScriptBlock, [array]$Arguments = @(), [scriptblock]$OnComplete = $null, [object[]]$ControlsToDisable = @())
                $null = $ControlsToDisable
                $st.CapturedArgs = $Arguments
                $workerSync = [hashtable]::Synchronized(@{ Logs = [System.Collections.Concurrent.ConcurrentQueue[string]]::new(); Progress = 0 })
                Set-Variable -Name "UltixSync" -Scope Global -Value $workerSync
                $out = @(& $ScriptBlock @Arguments)
                $ln = $null
                while ($workerSync.Logs.TryDequeue([ref]$ln)) { [void]$st.Logs.Add($ln) }
                Set-Variable -Name "UltixSync" -Scope Global -Value $null
                if ($null -ne $OnComplete) { & $OnComplete $out }
            } -Force

            # Pass 1: Fault-injected offline run
            $st.InjectFaults = $true
            Repair-UwpGamingRuntime -ControlsToDisable @()
            $u1Log      = $st.Logs -join "`n"
            $deprovDisp = @($st.DeprovKeys | Where-Object -FilterScript { $_.IsDisposed }).Count

            $appVerOk = ($null -ne $st.CapturedArgs) -and ($st.CapturedArgs.Count -ge 1) -and ($st.CapturedArgs[0] -eq "v3.99-test")
            $svcMapOk = ($st.SvcCalls["AppXSvc"] -eq 3) -and ($st.SvcCalls["ClipSVC"] -eq 2) -and
                        ($st.SvcCalls["StateRepository"] -eq 3) -and ($st.SvcCalls["GamingServices"] -eq 3) -and
                        ($st.DoSvcCall -eq "Target=2:Force=True:Start=True:Mod=Z6_Integrity") -and
                        ($u1Log -match "Service 'ClipSVC' unlock/start failed") -and
                        ($u1Log -match 'Services \(1 failed\)')
            $deprovOk = ($st.RegRemCalls.Count -eq 2) -and
                        (@($st.RegRemCalls | Where-Object -FilterScript { $_.Path -like '*Contoso.UnrelatedApp*' }).Count -eq 0) -and
                        (@($st.RegRemCalls | Where-Object -FilterScript { $_.EscalateAcl -and $_.IgnoreMissing -and $_.Module -eq "Z6_Integrity" }).Count -eq 2) -and
                        ($u1Log -match 'Deprovisioned locks \(1 failed\)') -and
                        ($deprovDisp -eq 3)
            $proxyIsoOk = ($st.ProxyCalls -eq 1) -and $st.OfflineChecked -and (-not $st.UnexpectedDel) -and
                          ($u1Log -match 'Failed to reset WinINet ProxyEnable registry value') -and
                          ($u1Log -match 'WinINet ProxyEnable reset') -and
                          ($u1Log -match 'Offline environment detected')

            # Pass 2: Clean offline run -> [OK] offline summary
            $st.Logs.Clear(); $st.SvcCalls.Clear(); $st.RegRemCalls.Clear()
            $st.DoSvcCall = ""; $st.DeprovKeys = @(); $st.ProxyCalls = 0; $st.OfflineChecked = $false; $st.InjectFaults = $false
            Repair-UwpGamingRuntime -ControlsToDisable @()
            $u2Ok = (($st.Logs -join "`n") -match '\[OK\] Local Store, WinGet & Xbox repair completed \(offline mode:') -and (-not $st.UnexpectedDel)

            return [PSCustomObject]@{
                Ok     = ($appVerOk -and $svcMapOk -and $deprovOk -and $proxyIsoOk -and $u2Ok)
                Detail = "AppVer=$appVerOk, SvcMap=$svcMapOk, Deprov=$deprovOk (Disp=$deprovDisp/3), ProxyIso=$proxyIsoOk, CleanOffline=$u2Ok"
            }
        }
    $uwpObj = if ($isoUwp.Output.Count -gt 0) { $isoUwp.Output[-1] } else { $null }
    Assert-UltixTest -Name "[FirstAid 5g] Repair-UwpGamingRuntime (offline): `$svcMap null->map, DoSvc -ForceTargetStart, Deprovisioned -EscalateAcl, ProxyEnable try/catch & AppVersion" `
        -Condition ((-not $isoUwp.HadErrors) -and ($null -ne $uwpObj) -and $uwpObj.Ok) `
        -Detail $(if ($isoUwp.HadErrors) { $isoUwp.Errors -join "; " } elseif ($null -ne $uwpObj) { $uwpObj.Detail } else { "No result" })
} catch [System.OperationCanceledException] {
    $null = $_
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 09_Z6_Integrity" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
