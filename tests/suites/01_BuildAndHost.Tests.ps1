# ULTIX_SUITE_TIER: Static,Mock
# ==========================================
# SUITE 01: COMPILER, MANAGED C# HOST, MANIFEST & LAUNCHER CONTRACTS (TIER 1/2)
# Dynamic Manifest Parsing, ConvertTo-AsciiSafePowerShell, In-Memory CleanHost.cs
# Compilation (CSharpCodeProvider), app.manifest XML, PID-Scoped Splash & Re-Launch Hydration
# ==========================================

[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [switch]$EmitJsonResult,
    [switch]$FailFast
)

Set-StrictMode -Version Latest

$harnessPath = Join-Path (Split-Path -Path $PSScriptRoot -Parent) "TestHarness.ps1"
. $harnessPath

Initialize-UltixTestSuite -Name "01_BuildAndHost" -Tier "Static,Mock" -FailFast:$FailFast

try {
    $root        = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
    $compileFile = Join-Path $root "Compile-WinUltix.ps1"
    $mainFile    = Join-Path $root "src\WinUltix.ps1"
    $startCmd    = Join-Path $root "start.cmd"

    $compileRaw  = [System.IO.File]::ReadAllText($compileFile, [System.Text.UTF8Encoding]::new($false))
    $mainRaw     = [System.IO.File]::ReadAllText($mainFile, [System.Text.UTF8Encoding]::new($false))
    $compileAst  = (Test-UltixAstString -Content $compileRaw).Ast

    # ------------------------------------------
    # 1. COMPILER MANIFEST, VERSION & TESTS ISOLATION
    # ------------------------------------------
    Assert-UltixTest -Name "Compile-WinUltix.ps1 dynamically parses manifest from src\WinUltix.ps1 (no hardcoded module list)" `
        -Condition (($compileRaw -match 'Join-Path\\s\+\\\$ModulesDir') -and ($compileRaw -notmatch 'Z7D_UsbClassifier\.ps1') -and ($compileRaw -notmatch 'Core_Profiles\.ps1'))

    Assert-UltixTest -Name "Compile-WinUltix.ps1 completely ignores .\tests\ directory" `
        -Condition ($compileRaw -notmatch '(?i)(^|[\s"''\\])tests([\\/"'']|$)')

    Assert-UltixTest -Name "Compile-WinUltix.ps1 enforces hard throw on non-ASCII monolith detection" `
        -Condition ($compileRaw -match 'throw\s+"\[!\]\s*Build aborted:\s*Non-ASCII')

    Assert-UltixTest -Name "Compile-WinUltix.ps1 performs deterministic .NET 4.x GAC lookup for System.Management.Automation.dll" `
        -Condition (($compileRaw -match 'GAC_MSIL\\System\.Management\.Automation') -and ($compileRaw -match 'v4\\\.0_'))

    # Single Source of Truth version extraction check
    $verMatch = [regex]::Match($mainRaw, '\$Global:AppVersion\s*=\s*["'']([^"'']+)["'']')
    $appVer   = if ($verMatch.Success) { $verMatch.Groups[1].Value.Trim() } else { "" }
    $verCore  = ($appVer -replace '^[vV]', '') -replace '[^0-9\.].*$', ''
    $verParts = @($verCore.Split('.') | Where-Object { $_ -ne '' })
    while ($verParts.Count -lt 4) { $verParts += '0' }
    $asmVer   = ($verParts[0..3]) -join '.'

    Assert-UltixTest -Name "src\WinUltix.ps1 declares valid `$Global:AppVersion and derives 4-part AssemblyVersion" `
        -Condition (($appVer -match '^v\d+\.\d+') -and ($asmVer -match '^\d+\.\d+\.\d+\.\d+$')) `
        -Detail "AppVersion=$appVer, AssemblyVersion=$asmVer"

    # ------------------------------------------
    # 2. IN-MEMORY UNIT TESTS: ConvertTo-AsciiSafePowerShell
    # ------------------------------------------
    $compileFns = @(Get-UltixTopLevelFunctions -Ast $compileAst)
    $fnSeg      = ($compileFns | Where-Object { $_.Name -eq "ConvertTo-AsciiSafeSegment" } | Select-Object -First 1)
    $fnPs       = ($compileFns | Where-Object { $_.Name -eq "ConvertTo-AsciiSafePowerShell" } | Select-Object -First 1)

    Assert-UltixTest -Name "Compile-WinUltix.ps1 defines ConvertTo-AsciiSafeSegment and ConvertTo-AsciiSafePowerShell" `
        -Condition (($null -ne $fnSeg) -and ($null -ne $fnPs))

    if ($null -ne $fnSeg -and $null -ne $fnPs) {
        . ([scriptblock]::Create($fnSeg.Ast.Extent.Text))
        . ([scriptblock]::Create($fnPs.Ast.Extent.Text))

        # Construct synthetic Unicode input using [char] so this test file stays 100% 7-bit ASCII
        $emDash  = [string][char]0x2014
        $enDash  = [string][char]0x2013
        $arrow   = [string][char]0x2192
        $star    = [string][char]0x2605
        $check   = [string][char]0x2713
        $micro   = [string][char]0x00B5
        $nbsp    = [string][char]0x00A0
        $lQuote  = [string][char]0x201C
        $rQuote  = [string][char]0x201D

        $syntheticPs = @(
            "# Header comment with em-dash $emDash and arrow $arrow",
            "    `$expStr = `"Rate:${nbsp}50${micro}s $check $star $emDash $enDash`"",
            "    `$litStr = 'Literal $star $check $micro $lQuote test $rQuote'",
            "    Add-Type -TypeDefinition @`"",
            "    // CSharp $star $check $micro",
            "    public class Demo { public string S = `"$micro`"; }",
            "`"@",
            "    `$hereLit = @'",
            "    Keep   indentation   inside   here-string",
            "'@"
        ) -join "`r`n"

        $safeCompact = ConvertTo-AsciiSafePowerShell -Content $syntheticPs -Compact
        $hasNonAscii = [regex]::IsMatch($safeCompact, '[^\x00-\x7F]')
        $astOut      = Test-UltixAstString -Content $safeCompact

        Assert-UltixTest -Name "ConvertTo-AsciiSafePowerShell -Compact produces 100% 7-bit ASCII and valid PS 5.1 AST" `
            -Condition ((-not $hasNonAscii) -and $astOut.Success) `
            -Detail $astOut.ErrorSummary

        Assert-UltixTest -Name "ConvertTo-AsciiSafePowerShell encodes glyphs in Expandable strings as `$([char]0x....)" `
            -Condition (($safeCompact -match '\$\(\[char\]0x00B5\)') -and ($safeCompact -match '\$\(\[char\]0x2713\)') -and ($safeCompact -match '\$\(\[char\]0x2605\)'))

        Assert-UltixTest -Name "ConvertTo-AsciiSafePowerShell encodes glyphs in Add-Type here-strings as C# \uXXXX" `
            -Condition (($safeCompact -match '\\u2605') -and ($safeCompact -match '\\u2713') -and ($safeCompact -match '\\u00B5'))

        Assert-UltixTest -Name "ConvertTo-AsciiSafePowerShell strips comments and preserves column-0 here-string delimiters" `
            -Condition (($safeCompact -notmatch '# Header comment') -and ($safeCompact -match '(?m)^"@\r?$') -and ($safeCompact -match "(?m)^'@\r?$") -and ($safeCompact -match '    Keep   indentation   inside   here-string'))
    }

    # ------------------------------------------
    # 3. IN-MEMORY COMPILATION & AUDIT OF CleanHost.cs
    # ------------------------------------------
    $csAssign = $compileAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $n.Left.Extent.Text -eq '$csharpSource'
    }, $true)

    $csTemplate = $null
    if ($null -ne $csAssign -and $csAssign.Right -is [System.Management.Automation.Language.CommandExpressionAst] -and
        $csAssign.Right.Expression -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        $csTemplate = $csAssign.Right.Expression.Value
    }

    Assert-UltixTest -Name "Extracted CleanHost.cs source template via AST from Compile-WinUltix.ps1" `
        -Condition (-not [string]::IsNullOrWhiteSpace($csTemplate))

    if (-not [string]::IsNullOrWhiteSpace($csTemplate)) {
        $csRendered = $csTemplate.Replace("__ASSEMBLY_VERSION__", $asmVer).Replace("__APP_VERSION__", $appVer)

        Assert-UltixTest -Name "CleanHost.cs is 100% pure managed C# (zero [DllImport] attributes)" `
            -Condition ($csRendered -notmatch '\[\s*DllImport\b')

        Assert-UltixTest -Name "CleanHost.cs checks splashReadyEvent.WaitOne(0) before showing Startup Error dialog" `
            -Condition (($csRendered -match 'bool\s+guiShown\s*=\s*splashReadyEvent\.WaitOne\(0\)') -and ($csRendered -match 'if\s*\(!guiShown\s*&&\s*ps\.HadErrors'))

        Assert-UltixTest -Name "CleanHost.cs null-guards ErrorRecord, Exception and InvocationInfo" `
            -Condition (($csRendered -match 'err\s*!=\s*null\s*&&\s*err\.Exception\s*!=\s*null') -and ($csRendered -match 'err\s*!=\s*null\s*&&\s*err\.InvocationInfo\s*!=\s*null'))

        Assert-UltixTest -Name "CleanHost.cs resets reused EventWaitHandle and joins splashThread on shutdown" `
            -Condition (($csRendered -match 'if\s*\(!createdNew\)\s*\{\s*splashReadyEvent\.Reset\(\);') -and ($csRendered -match 'splashThread\.Join\(1000\)'))

        Assert-UltixTest -Name "CleanHost.cs validates PNG IHDR width bounds (1..1024 px)" `
            -Condition ($csRendered -match 'if\s*\(w\s*<=\s*0\s*\|\|\s*w\s*>\s*1024\)\s*continue;')

        # Compile CleanHost.cs strictly in memory via CSharpCodeProvider
        $provider = $null
        try {
            $provider = New-Object Microsoft.CSharp.CSharpCodeProvider
            $cp = New-Object System.CodeDom.Compiler.CompilerParameters
            $cp.GenerateInMemory   = $true
            $cp.GenerateExecutable = $false
            $cp.TreatWarningsAsErrors = $false
            [void]$cp.ReferencedAssemblies.Add("System.dll")
            [void]$cp.ReferencedAssemblies.Add("System.Core.dll")
            [void]$cp.ReferencedAssemblies.Add("System.Drawing.dll")
            [void]$cp.ReferencedAssemblies.Add("System.Windows.Forms.dll")
            [void]$cp.ReferencedAssemblies.Add([psobject].Assembly.Location)

            $cr = $provider.CompileAssemblyFromSource($cp, $csRendered)
            $errLines = @($cr.Errors | Where-Object { -not $_.IsWarning } | ForEach-Object { "L$($_.Line): $($_.ErrorNumber) $($_.ErrorText)" })
            Assert-UltixTest -Name "CleanHost.cs compiles cleanly in memory via CSharpCodeProvider (.NET 4.x)" `
                -Condition ($errLines.Count -eq 0) `
                -Detail ($errLines -join " ; ")

            if ($errLines.Count -eq 0) {
                $asm = $cr.CompiledAssembly
                $tSplash = $asm.GetType("WinUltixLauncher.DarkSplashForm", $false)
                $tProg   = $asm.GetType("WinUltixLauncher.Program", $false)
                Assert-UltixTest -Name "Compiled CleanHost assembly exposes WinUltixLauncher.DarkSplashForm and Program" `
                    -Condition (($null -ne $tSplash) -and ($null -ne $tProg))
            }
        } finally {
            if ($null -ne $provider) { $provider.Dispose() }
        }
    }

    # ------------------------------------------
    # 4. XML VALIDATION OF app.manifest
    # ------------------------------------------
    $manAssign = $compileAst.Find({
        param($n)
        $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
        $n.Left.Extent.Text -eq '$manifestSource'
    }, $true)

    $manText = $null
    if ($null -ne $manAssign -and $manAssign.Right -is [System.Management.Automation.Language.CommandExpressionAst] -and
        $manAssign.Right.Expression -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
        $manText = $manAssign.Right.Expression.Value
    }

    $manXml = $null
    $xmlErr = ""
    if (-not [string]::IsNullOrWhiteSpace($manText)) {
        try {
            $manXml = [xml]$manText
        } catch {
            $xmlErr = $_.Exception.Message
        }
    }

    Assert-UltixTest -Name "app.manifest extracted from Compile-WinUltix.ps1 parses as valid XML" `
        -Condition ($null -ne $manXml) `
        -Detail $xmlErr

    if ($null -ne $manXml) {
        $nsm = New-Object System.Xml.XmlNamespaceManager($manXml.NameTable)
        $nsm.AddNamespace("asmv1", "urn:schemas-microsoft-com:asm.v1")
        $nsm.AddNamespace("asmv2", "urn:schemas-microsoft-com:asm.v2")
        $nsm.AddNamespace("asmv3", "urn:schemas-microsoft-com:asm.v3")
        $nsm.AddNamespace("compat", "urn:schemas-microsoft-com:compatibility.v1")
        $nsm.AddNamespace("ws2005", "http://schemas.microsoft.com/SMI/2005/WindowsSettings")
        $nsm.AddNamespace("ws2016", "http://schemas.microsoft.com/SMI/2016/WindowsSettings")
        $nsm.AddNamespace("ws2017", "http://schemas.microsoft.com/SMI/2017/WindowsSettings")

        $reqLevel  = $manXml.SelectSingleNode("//asmv3:requestedExecutionLevel", $nsm)
        $osNode    = $manXml.SelectSingleNode("//compat:supportedOS", $nsm)
        $dpiAware  = $manXml.SelectSingleNode("//ws2005:dpiAware", $nsm)
        $dpiAwness = $manXml.SelectSingleNode("//ws2016:dpiAwareness", $nsm)
        $gdiScale  = $manXml.SelectSingleNode("//ws2017:gdiScaling", $nsm)

        Assert-UltixTest -Name "app.manifest requests requireAdministrator (uiAccess=false) and targets Win10/11 GUID" `
            -Condition (($null -ne $reqLevel) -and ($reqLevel.GetAttribute("level") -eq "requireAdministrator") -and
                        ($reqLevel.GetAttribute("uiAccess") -eq "false") -and ($null -ne $osNode) -and
                        ($osNode.GetAttribute("Id") -eq "{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"))

        Assert-UltixTest -Name "app.manifest declares PerMonitorV2 DPI awareness and GDI scaling" `
            -Condition (($null -ne $dpiAware) -and ($dpiAware.InnerText.Trim() -eq "true/pm") -and
                        ($null -ne $dpiAwness) -and ($dpiAwness.InnerText -match 'PerMonitorV2') -and
                        ($null -ne $gdiScale) -and ($gdiScale.InnerText.Trim() -eq "true"))
    }

    # ------------------------------------------
    # 5. HOST <-> LAUNCHER CONTRACTS (SPLASH EVENT, PS 5.1 GATE, RE-LAUNCH HYDRATION, CLEANUP)
    # ------------------------------------------
    $csEventMatch   = if ($null -ne $csTemplate) { [regex]::Match($csTemplate, '@"(Local\\WinUltix_Splash_Close_)"\s*\+\s*System\.Diagnostics\.Process\.GetCurrentProcess\(\)\.Id') } else { $null }
    $mainEventMatch = [regex]::Match($mainRaw, 'OpenExisting\("(Local\\WinUltix_Splash_Close_)\$PID"\)')

    Assert-UltixTest -Name "PID-scoped splash event prefix matches identically between CleanHost.cs and src\WinUltix.ps1" `
        -Condition (($null -ne $csEventMatch) -and $csEventMatch.Success -and $mainEventMatch.Success -and
                    ($csEventMatch.Groups[1].Value -eq $mainEventMatch.Groups[1].Value)) `
        -Detail "Prefix=$($mainEventMatch.Groups[1].Value)"

    Assert-UltixTest -Name "WinUltix.ps1 enforces Desktop/PS 5.1 + Administrator relaunch gate before module loading" `
        -Condition (($mainRaw -match '\$isDesktop\s*=') -and ($mainRaw -match '\$isAdmin\s*=') -and
                    ($mainRaw -match 'if\s*\(-not\s+\$isDesktop\s+-or\s+-not\s+\$isAdmin\)') -and
                    ($mainRaw -match '\$spArgs\.Verb\s*=\s*"RunAs"'))

    Assert-UltixTest -Name "WinUltix.ps1 uses Dictionary<string,object> + ReferenceEquals for repeatable session hydration" `
        -Condition (($mainRaw -match 'Dictionary\[string,\s*object\]') -and
                    ($mainRaw -match '\[object\]::ReferenceEquals\(\$baselineFunctions\[\$fn\.Name\],\s*\$fn\.ScriptBlock\)'))

    # Functional simulation of repeated launch in the same PowerShell Runspace
    $relaunchRes = Invoke-UltixIsolatedRunspace -ScriptBlock {
        $runPass = {
            $baseline = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($fn in (Get-ChildItem -Path Function:\)) {
                $baseline[$fn.Name] = $fn.ScriptBlock
            }

            # Simulate dot-sourcing a WinUltix module defining two toolkit functions
            . ([scriptblock]::Create('function Invoke-SyntheticUltixA { return 1 }; function Invoke-SyntheticUltixB { return 2 }'))

            $discovered = [System.Collections.Generic.List[string]]::new()
            foreach ($fn in (Get-ChildItem -Path Function:\)) {
                $isToolkit = (-not $baseline.ContainsKey($fn.Name)) -or (-not [object]::ReferenceEquals($baseline[$fn.Name], $fn.ScriptBlock))
                if ($isToolkit) {
                    $discovered.Add($fn.Name)
                    Set-Item -Path "Function:\global:$($fn.Name)" -Value $fn.ScriptBlock -Force
                }
            }
            return @($discovered)
        }

        $pass1 = @(& $runPass)
        $pass2 = @(& $runPass)
        return [PSCustomObject]@{ Pass1Count = $pass1.Count; Pass2Count = $pass2.Count; Pass2HasA = ($pass2 -contains 'Invoke-SyntheticUltixA') }
    }

    $rlObj = if ($relaunchRes.Output.Count -gt 0) { $relaunchRes.Output[-1] } else { $null }
    Assert-UltixTest -Name "Repeated-launch simulation discovers redefined toolkit functions on 2nd run inside same session" `
        -Condition ((-not $relaunchRes.HadErrors) -and ($null -ne $rlObj) -and ($rlObj.Pass1Count -ge 2) -and ($rlObj.Pass2Count -ge 2) -and $rlObj.Pass2HasA) `
        -Detail "Pass1=$($rlObj.Pass1Count), Pass2=$($rlObj.Pass2Count)"

    Assert-UltixTest -Name "WinUltix.ps1 main finally block tears down ActiveTasks, ETW profiler, ExpertConsole, Form & GDI cache" `
        -Condition (($mainRaw -match '\[WinUltix\.DpcDriverProfiler\]::Stop\(\)') -and
                    ($mainRaw -match '\[WinUltix\.ExpertConsole\]::Shutdown\(\)') -and
                    ($mainRaw -match '\$global:UltixActiveTasks\.Clear\(\)') -and
                    ($mainRaw -match '\$global:UltixFontCache\.Clear\(\)') -and
                    ($mainRaw -match '\$global:form\.Dispose\(\)'))

    if (Test-Path -LiteralPath $startCmd) {
        $cmdText = [System.IO.File]::ReadAllText($startCmd, [System.Text.UTF8Encoding]::new($false))
        $psSpawns = [regex]::Matches($cmdText, '(?i)\bpowershell(\.exe)?\b').Count
        Assert-UltixTest -Name "start.cmd uses single powershell.exe invocation without -WindowStyle Hidden" `
            -Condition (($psSpawns -eq 1) -and ($cmdText -notmatch '(?i)-WindowStyle\s+Hidden')) `
            -Detail "PowerShellInvocations=$psSpawns"
    } else {
        Skip-UltixTest -Name "start.cmd launcher checks" -Reason "start.cmd not present in repo root"
    }
} catch [System.OperationCanceledException] {
    # FailFast already recorded the failure
} catch {
    $loc = if ($null -ne $_.InvocationInfo) { " at $($_.InvocationInfo.ScriptName):L$($_.InvocationInfo.ScriptLineNumber)" } else { "" }
    Assert-UltixTest -Name "Unhandled exception in 01_BuildAndHost" -Condition $false -Detail "$($_.Exception.Message)$loc" -NoFailFast
}

$ec = Complete-UltixTestSuite -EmitJsonResult:$EmitJsonResult
exit $ec
