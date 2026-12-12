# ==========================================
# WINULTIX - REGRESSION TEST HARNESS (PS 5.1)
# 100% Read-Only | Zero External Dependencies | 7-Bit ASCII Pure
# ==========================================

Set-StrictMode -Version Latest

$script:UltixResultSentinel = "__ULTIX_TEST_RESULT__:"
$script:UltixSuiteState     = $null

function Initialize-UltixTestSuite {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][string]$Tier,
        [switch]$FailFast
    )
    $script:UltixSuiteState = [ordered]@{
        Suite      = $Name
        Tier       = $Tier
        Passed     = 0
        Failed     = 0
        Skipped    = 0
        Failures   = [System.Collections.Generic.List[string]]::new()
        FailFast   = $FailFast.IsPresent
        Aborted    = $false
        Stopwatch  = [System.Diagnostics.Stopwatch]::StartNew()
    }
    [Console]::Out.WriteLine("=== SUITE: $Name [Tier: $Tier] ===")
}

function Assert-UltixTest {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][bool]$Condition,
        [string]$Detail = "",
        [switch]$NoFailFast
    )
    if ($null -eq $script:UltixSuiteState) {
        throw "Test harness not initialized. Call Initialize-UltixTestSuite first."
    }
    if ($script:UltixSuiteState.Aborted -and -not $NoFailFast.IsPresent) { return }

    if ($Condition) {
        $script:UltixSuiteState.Passed++
        $suffix = if (-not [string]::IsNullOrWhiteSpace($Detail)) { " ($Detail)" } else { "" }
        [Console]::Out.WriteLine("  [PASS] $Name$suffix")
    } else {
        $script:UltixSuiteState.Failed++
        $msg = if (-not [string]::IsNullOrWhiteSpace($Detail)) { "$Name :: $Detail" } else { $Name }
        [void]$script:UltixSuiteState.Failures.Add($msg)
        [Console]::Out.WriteLine("  [FAIL] $msg")
        if ($script:UltixSuiteState.FailFast -and -not $NoFailFast.IsPresent) {
            $script:UltixSuiteState.Aborted = $true
            throw [System.OperationCanceledException]::new("FailFast triggered on: $Name")
        }
    }
}

function Assert-UltixThrows {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][scriptblock]$ScriptBlock,
        [string]$ExpectedMessagePattern = "",
        [type]$ExpectedExceptionType = $null
    )
    $threw   = $false
    $caught  = $null
    try {
        [void](& $ScriptBlock)
    } catch {
        $threw  = $true
        $caught = $_
    }

    if (-not $threw) {
        Assert-UltixTest -Name $Name -Condition $false -Detail "Expected exception, but ScriptBlock completed without throwing."
        return
    }

    $exObj = if ($null -ne $caught -and $null -ne $caught.Exception) { $caught.Exception } else { $null }
    $exMsg = if ($null -ne $exObj) { [string]$exObj.Message } else { [string]$caught }

    if ($null -ne $ExpectedExceptionType) {
        $typeMatch = ($null -ne $exObj) -and ($ExpectedExceptionType.IsAssignableFrom($exObj.GetType()))
        if (-not $typeMatch) {
            $actualName = if ($null -ne $exObj) { $exObj.GetType().FullName } else { "<null>" }
            Assert-UltixTest -Name $Name -Condition $false -Detail "Expected exception type '$($ExpectedExceptionType.FullName)', got '$actualName' ($exMsg)."
            return
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($ExpectedMessagePattern)) {
        if ($exMsg -notmatch $ExpectedMessagePattern) {
            Assert-UltixTest -Name $Name -Condition $false -Detail "Exception message '$exMsg' did not match pattern '$ExpectedMessagePattern'."
            return
        }
    }

    Assert-UltixTest -Name $Name -Condition $true
}

function Skip-UltixTest {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [string]$Reason = "Not applicable"
    )
    if ($null -eq $script:UltixSuiteState) {
        throw "Test harness not initialized. Call Initialize-UltixTestSuite first."
    }
    $script:UltixSuiteState.Skipped++
    [Console]::Out.WriteLine("  [SKIP] $Name ($Reason)")
}

function Complete-UltixTestSuite {
    param([switch]$EmitJsonResult)
    if ($null -eq $script:UltixSuiteState) {
        throw "Test harness not initialized. Call Initialize-UltixTestSuite first."
    }
    $script:UltixSuiteState.Stopwatch.Stop()
    $elapsedMs = [int]$script:UltixSuiteState.Stopwatch.ElapsedMilliseconds

    $statusTag = if ($script:UltixSuiteState.Failed -eq 0) { "PASS" } else { "FAIL" }
    [Console]::Out.WriteLine(("--- [{0}] {1}: Passed={2}, Failed={3}, Skipped={4} ({5} ms) ---" -f `
        $statusTag,
        $script:UltixSuiteState.Suite,
        $script:UltixSuiteState.Passed,
        $script:UltixSuiteState.Failed,
        $script:UltixSuiteState.Skipped,
        $elapsedMs))

    if ($EmitJsonResult.IsPresent) {
        $payload = [ordered]@{
            Suite      = $script:UltixSuiteState.Suite
            Tier       = $script:UltixSuiteState.Tier
            Passed     = $script:UltixSuiteState.Passed
            Failed     = $script:UltixSuiteState.Failed
            Skipped    = $script:UltixSuiteState.Skipped
            DurationMs = $elapsedMs
            Failures   = @($script:UltixSuiteState.Failures)
        }
        $json = $payload | ConvertTo-Json -Depth 5 -Compress
        [Console]::Out.WriteLine("$($script:UltixResultSentinel)$json")
    }

    if ($script:UltixSuiteState.Failed -gt 0) { return 1 }
    return 0
}

# ------------------------------------------
# REPO PATH & MANIFEST DISCOVERY
# ------------------------------------------
function Resolve-UltixRepoRoot {
    param([string]$RepoRoot = "")

    $candidates = [System.Collections.Generic.List[string]]::new()
    if (-not [string]::IsNullOrWhiteSpace($RepoRoot)) { [void]$candidates.Add($RepoRoot) }
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        [void]$candidates.Add((Split-Path -Path $PSScriptRoot -Parent))
        [void]$candidates.Add((Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent))
    }
    [void]$candidates.Add((Get-Location).Path)

    foreach ($cand in $candidates) {
        if ([string]::IsNullOrWhiteSpace($cand)) { continue }
        $mainCheck = Join-Path $cand "src\WinUltix.ps1"
        if (Test-Path -LiteralPath $mainCheck) {
            return (Resolve-Path -LiteralPath $cand).Path
        }
    }
    throw "Could not locate WinUltix repository root (expected 'src\WinUltix.ps1')."
}

function Get-UltixManifestModules {
    param([Parameter(Mandatory=$true)][string]$MainScriptPath)

    $raw  = [System.IO.File]::ReadAllText($MainScriptPath, [System.Text.UTF8Encoding]::new($false))
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($line in ($raw -split "\r?\n")) {
        if ($line -match '^\s*\.\s*\(Join-Path\s+\$ModulesDir\s+"([^"]+)"\)') {
            [void]$list.Add($matches[1])
        }
    }
    return @($list)
}

function Get-UltixRepoSourceFiles {
    param([Parameter(Mandatory=$true)][string]$RepoRoot)

    $files       = [System.Collections.Generic.List[PSCustomObject]]::new()
    $compilePath = Join-Path $RepoRoot "Compile-WinUltix.ps1"
    $mainPath    = Join-Path $RepoRoot "src\WinUltix.ps1"
    $startCmd    = Join-Path $RepoRoot "start.cmd"
    $modulesDir  = Join-Path $RepoRoot "src\Modules"

    if (Test-Path -LiteralPath $compilePath) {
        [void]$files.Add([PSCustomObject]@{ Kind = "Compiler"; RelPath = "Compile-WinUltix.ps1"; FullPath = $compilePath })
    }
    if (Test-Path -LiteralPath $mainPath) {
        [void]$files.Add([PSCustomObject]@{ Kind = "Launcher"; RelPath = "src\WinUltix.ps1"; FullPath = $mainPath })
    }
    if (Test-Path -LiteralPath $startCmd) {
        [void]$files.Add([PSCustomObject]@{ Kind = "Batch"; RelPath = "start.cmd"; FullPath = $startCmd })
    }
    if (Test-Path -LiteralPath $modulesDir) {
        $modFiles = @(Get-ChildItem -LiteralPath $modulesDir -Filter "*.ps1" -File | Sort-Object Name)
        foreach ($mf in $modFiles) {
            [void]$files.Add([PSCustomObject]@{
                Kind     = "Module"
                RelPath  = "src\Modules\$($mf.Name)"
                FullPath = $mf.FullName
            })
        }
    }
    return @($files)
}

# ------------------------------------------
# STATIC ANALYSIS TOOLKIT (AST, ASCII, BOM, EMPTY CATCH, FUNCTIONS)
# ------------------------------------------
function Test-UltixAstString {
    param([Parameter(Mandatory=$true)][AllowEmptyString()][string]$Content)

    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Content, [ref]$tokens, [ref]$errors)
    $errList = @(if ($null -ne $errors) { $errors })
    $tokList = @(if ($null -ne $tokens) { $tokens })
    $summary = if ($errList.Count -gt 0) {
        (@($errList | Select-Object -First 5 | ForEach-Object {
            "L$($_.Extent.StartLineNumber):C$($_.Extent.StartColumnNumber) $($_.Message)"
        }) -join " | ")
    } else {
        ""
    }
    return [PSCustomObject]@{
        Success      = ($errList.Count -eq 0)
        Ast          = $ast
        Tokens       = $tokList
        Errors       = $errList
        ErrorSummary = $summary
    }
}

function Test-UltixAstParse {
    param([Parameter(Mandatory=$true)][string]$FilePath)

    $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.UTF8Encoding]::new($false))
    return (Test-UltixAstString -Content $raw)
}

function Test-UltixAsciiAndNoBom {
    param([Parameter(Mandatory=$true)][string]$FilePath)

    [byte[]]$bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)

    $samples = [System.Collections.Generic.List[string]]::new()
    $nonAsciiCount = 0
    $lineNo = 1
    $colNo  = 0
    $startIdx = if ($hasBom) { 3 } else { 0 }

    for ($i = $startIdx; $i -lt $bytes.Length; $i++) {
        $b = $bytes[$i]
        if ($b -eq 0x0A) {
            $lineNo++
            $colNo = 0
            continue
        }
        $colNo++
        if ($b -gt 0x7F) {
            $nonAsciiCount++
            if ($samples.Count -lt 5) {
                [void]$samples.Add(("L{0}:C{1}=0x{2:X2}" -f $lineNo, $colNo, $b))
            }
        }
    }

    return [PSCustomObject]@{
        HasBom        = $hasBom
        NonAsciiCount = $nonAsciiCount
        Samples       = @($samples)
        IsClean       = ((-not $hasBom) -and ($nonAsciiCount -eq 0))
    }
}

function Get-UltixTopLevelFunctions {
    param([Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$Ast)

    $allFns = @($Ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
    }, $true))

    $topLevel = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($fn in $allFns) {
        $isNested = $false
        $cur = $fn.Parent
        while ($null -ne $cur) {
            if ($cur -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
                $isNested = $true
                break
            }
            $cur = $cur.Parent
        }
        if (-not $isNested) {
            [void]$topLevel.Add([PSCustomObject]@{
                Name = [string]$fn.Name
                Line = [int]$fn.Extent.StartLineNumber
                Ast  = $fn
            })
        }
    }
    return @($topLevel)
}

function Find-UltixEmptyCatchClauses {
    param(
        [Parameter(Mandatory=$true)][System.Management.Automation.Language.Ast]$Ast,
        [Parameter(Mandatory=$true)][string]$FileName
    )

    $teardownRegex    = '(?i)\.(Dispose|Close|Stop|Shutdown)\s*\(|FinalReleaseComObject|ReleaseComObject|DpcDriverProfiler\]::Stop|ExpertConsole\]::Shutdown'
    $benignProbeRegex = '(?i)^\{\s*(\$isGone\s*=\s*\$p\.HasExited|\[System\.IO\.File\]::SetAttributes\([^)]*Normal\)|\$_\.Attributes\s*=\s*[''"]Normal[''"])\s*\}$'
    $mutatingRegex    = '(?i)\b(Set-ItemProperty|Set-Item|New-Item|New-ItemProperty|Remove-Item|Remove-ItemProperty|Set-UltixRegValue|Remove-UltixRegItem|New-UltixRegKey|Set-ProtectedServiceStart|Stop-UltixService|Stop-UltixProcess|Invoke-UltixExe|Invoke-UltixStep|Grant-UltixRegistryKeyAccess|Grant-UltixDirectoryAdminAccess|Unlock-UltixTrustedInstaller|Remove-UltixDirectoryTree|Remove-AppxPackage|Remove-AppxProvisionedPackage|Disable-WindowsOptionalFeature|Remove-WindowsCapability|Disable-ScheduledTask|Enable-ScheduledTask|Register-ScheduledTask|Unregister-ScheduledTask|Enable-MMAgent|Disable-MMAgent|Set-NetAdapter|Restart-NetAdapter|Set-DnsClientServerAddress|Add-DnsClientDohServerAddress|Set-DnsClientDohServerAddress|Start-Process|Set-Content|WriteAllText|WriteAllBytes|DeleteSubKey|DeleteSubKeyTree|DeleteValue|SetAccessControl)\b|(?<!\$propInfo\.)\bSetValue\b|\b(powercfg|bcdedit|pnputil|wevtutil|dism|sfc|regsvr32|netsh|icacls|sc\.exe)\b'

    $catches = @($Ast.FindAll({
        param($node)
        $node -is [System.Management.Automation.Language.CatchClauseAst] -and $node.Body.Statements.Count -eq 0
    }, $true))

    $findings = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($cc in $catches) {
        $tryAst = $cc.Parent
        $tryText = if ($tryAst -is [System.Management.Automation.Language.TryStatementAst]) {
            ($tryAst.Body.Extent.Text -replace '\s+', ' ').Trim()
        } else {
            ""
        }

        # Check enclosing function name and whether nested inside a Finally block
        $fnName    = "<script>"
        $inFinally = $false
        $cur       = $cc.Parent
        while ($null -ne $cur) {
            if ($cur -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $fnName -eq "<script>") {
                $fnName = [string]$cur.Name
            }
            if ($cur -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $cur.Finally) {
                $ccStart = $cc.Extent.StartOffset
                if ($ccStart -ge $cur.Finally.Extent.StartOffset -and $ccStart -le $cur.Finally.Extent.EndOffset) {
                    $inFinally = $true
                }
            }
            $cur = $cur.Parent
        }

        $category = "Other"
        if ($tryText -match $benignProbeRegex) {
            $category = "BenignProbe"
        } elseif ($tryText -match $mutatingRegex) {
            $category = "Mutating"
        } elseif ($inFinally) {
            $category = "Teardown"
        } elseif ($tryAst -is [System.Management.Automation.Language.TryStatementAst]) {
            $tryStmts = @($tryAst.Body.Statements)
            if ($tryStmts.Count -gt 0) {
                $allTeardown = $true
                foreach ($st in $tryStmts) {
                    if ($st.Extent.Text -notmatch $teardownRegex) {
                        $allTeardown = $false
                        break
                    }
                }
                if ($allTeardown) { $category = "Teardown" }
            }
        }

        $snippet = if ($tryText.Length -gt 90) { $tryText.Substring(0, 87) + "..." } else { $tryText }
        [void]$findings.Add([PSCustomObject]@{
            File         = $FileName
            Line         = [int]$cc.Extent.StartLineNumber
            FunctionName = $fnName
            Category     = $category
            TrySnippet   = $snippet
        })
    }
    return @($findings)
}

# ------------------------------------------
# TIER 2 HELPERS: AUTO-DISCOVERY & ISOLATED RUNSPACE
# ------------------------------------------
function Find-UltixFunctionSourceFile {
    param(
        [Parameter(Mandatory=$true)][string]$RepoRoot,
        [Parameter(Mandatory=$true)][string]$FunctionName
    )

    $modulesDir = Join-Path $RepoRoot "src\Modules"
    $pattern    = "^\s*function\s+$([regex]::Escape($FunctionName))\b"
    foreach ($mf in (Get-ChildItem -LiteralPath $modulesDir -Filter "*.ps1" -File | Sort-Object Name)) {
        if (Select-String -LiteralPath $mf.FullName -Pattern $pattern -Quiet) {
            $parsed = Test-UltixAstParse -FilePath $mf.FullName
            if ($parsed.Success) {
                $match = @(Get-UltixTopLevelFunctions -Ast $parsed.Ast | Where-Object { $_.Name -eq $FunctionName })
                if ($match.Count -gt 0) {
                    return [PSCustomObject]@{
                        FilePath = $mf.FullName
                        FileName = $mf.Name
                        Ast      = $match[0].Ast
                    }
                }
            }
        }
    }
    return $null
}

function Import-UltixModuleFunctions {
    param(
        [Parameter(Mandatory=$true)][string]$RepoRoot,
        [Parameter(Mandatory=$true)][string[]]$FunctionNames
    )

    $loaded = [System.Collections.Generic.List[string]]::new()
    foreach ($fnName in $FunctionNames) {
        $found = Find-UltixFunctionSourceFile -RepoRoot $RepoRoot -FunctionName $fnName
        if ($null -eq $found) {
            throw "Auto-discovery could not locate function '$fnName' under '$RepoRoot\src\Modules'."
        }
        # Define in global scope of the current isolated test process
        $defSb = [scriptblock]::Create($found.Ast.Extent.Text)
        . $defSb
        $cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction Stop
        Set-Item -Path "Function:\global:$fnName" -Value $cmd.ScriptBlock -Force
        [void]$loaded.Add("$fnName ($($found.FileName))")
    }
    return @($loaded)
}

function Invoke-UltixIsolatedRunspace {
    param(
        [Parameter(Mandatory=$true)][scriptblock]$ScriptBlock,
        [array]$Arguments = @(),
        [string[]]$PreloadFunctions = @(),
        [hashtable]$Variables = @{}
    )

    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach ($fnName in $PreloadFunctions) {
        $cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction Stop
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry -ArgumentList $fnName, $cmd.Definition))
    }

    $rs = $null
    $ps = $null
    try {
        $rs = [runspacefactory]::CreateRunspace($iss)
        $rs.ApartmentState = "STA"
        $rs.ThreadOptions  = "ReuseThread"
        $rs.Open()
        foreach ($kvp in $Variables.GetEnumerator()) {
            $rs.SessionStateProxy.SetVariable([string]$kvp.Key, $kvp.Value)
        }

        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($ScriptBlock)
        foreach ($arg in $Arguments) {
            [void]$ps.AddArgument($arg)
        }

        $outCol = $ps.Invoke()
        $errList = [System.Collections.Generic.List[string]]::new()
        if ($ps.HadErrors -and $ps.Streams.Error.Count -gt 0) {
            foreach ($er in $ps.Streams.Error) {
                [void]$errList.Add($er.ToString())
            }
        }
        return [PSCustomObject]@{
            Output    = @($outCol)
            HadErrors = [bool]$ps.HadErrors
            Errors    = @($errList)
        }
    } finally {
        if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
        if ($null -ne $rs) {
            try { $rs.Close() } catch { }
            try { $rs.Dispose() } catch { }
        }
    }
}
