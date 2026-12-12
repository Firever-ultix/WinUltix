# ==========================================
# WINULTIX - UNIFIED REGRESSION TEST RUNNER (PS 5.1)
# Isolated Per-Suite Process Runner | 100% Read-Only | 7-Bit ASCII Pure
# ==========================================

[CmdletBinding()]
param(
    [string[]]$Suite = @(),
    [ValidateSet("All", "Static", "Mock", "Live")]
    [string]$Tier = "All",
    [switch]$IncludeLive,
    [switch]$FailFast,
    [string]$RepoRoot = "",
    [switch]$Gui
)

Set-StrictMode -Version Latest

$harnessPath = Join-Path $PSScriptRoot "TestHarness.ps1"
if (-not (Test-Path -LiteralPath $harnessPath)) {
    Write-Error "[!] Missing test harness: $harnessPath"
    exit 1
}
. $harnessPath

$resolvedRoot = Resolve-UltixRepoRoot -RepoRoot $RepoRoot
$suitesDir    = Join-Path $PSScriptRoot "suites"
if (-not (Test-Path -LiteralPath $suitesDir)) {
    Write-Error "[!] Missing suites directory: $suitesDir"
    exit 1
}

$ps51Exe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
if (-not (Test-Path -LiteralPath $ps51Exe)) {
    Write-Error "[!] Windows PowerShell 5.1 executable not found at: $ps51Exe"
    exit 1
}

function Get-UltixSuiteMetadata {
    param([Parameter(Mandatory=$true)][System.IO.FileInfo]$File)

    $tiers = @("Mock")
    $headLines = @(Get-Content -LiteralPath $File.FullName -TotalCount 12 -ErrorAction SilentlyContinue)
    foreach ($hl in $headLines) {
        if ($hl -match '^\s*#\s*ULTIX_SUITE_TIER\s*:\s*(.+)$') {
            $parsed = @($matches[1].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
            if ($parsed.Count -gt 0) { $tiers = $parsed }
            break
        }
    }
    return [PSCustomObject]@{
        Name     = $File.BaseName
        FileName = $File.Name
        FullPath = $File.FullName
        Tiers    = $tiers
    }
}

function Get-UltixDiscoveredSuites {
    param([Parameter(Mandatory=$true)][string]$SuitesDir)

    return @(Get-ChildItem -LiteralPath $SuitesDir -Filter "*.Tests.ps1" -File | Sort-Object Name | ForEach-Object {
        Get-UltixSuiteMetadata -File $_
    })
}

function Start-UltixTestConsoleWindow {
    param(
        [Parameter(Mandatory=$true)][string]$PsExe,
        [Parameter(Mandatory=$true)][string]$RunnerPath,
        [Parameter(Mandatory=$true)][string]$RepoRoot,
        [Parameter(Mandatory=$true)][string]$WindowTitle,
        [string]$SuiteFilter = "",
        [string]$Tier = "All",
        [switch]$IncludeLive,
        [switch]$FailFast
    )

    $runnerEsc = $RunnerPath -replace "'", "''"
    $rootEsc   = $RepoRoot -replace "'", "''"
    $titleEsc  = $WindowTitle -replace "'", "''"

    $extraArgs = ""
    if (-not [string]::IsNullOrWhiteSpace($SuiteFilter)) {
        $suiteEsc   = $SuiteFilter -replace "'", "''"
        $extraArgs += " -Suite '$suiteEsc'"
    }
    if ($Tier -ne "All") {
        $tierEsc    = $Tier -replace "'", "''"
        $extraArgs += " -Tier '$tierEsc'"
    }
    if ($IncludeLive.IsPresent) {
        $extraArgs += " -IncludeLive"
    }
    if ($FailFast.IsPresent) {
        $extraArgs += " -FailFast"
    }

    $psCmd = "`$Host.UI.RawUI.WindowTitle = '$titleEsc'; " +
             "& '$runnerEsc' -RepoRoot '$rootEsc'$extraArgs; " +
             "`$ec = if (`$null -ne `$LASTEXITCODE) { [int]`$LASTEXITCODE } elseif (`$?) { 0 } else { 1 }; " +
             "`$col = if (`$ec -eq 0) { 'Green' } else { 'Red' }; " +
             "Write-Host ''; " +
             "Write-Host ('[EXIT CODE: ' + `$ec + '] Press any key to close...') -ForegroundColor `$col; " +
             "try { [void][System.Console]::ReadKey(`$true) } catch { `$null = Read-Host 'Press Enter to close' }"

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName         = $PsExe
    $psi.Arguments        = "-NoProfile -ExecutionPolicy Bypass -STA -Command `"$psCmd`""
    $psi.WorkingDirectory = $RepoRoot
    $psi.UseShellExecute  = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        [void][System.Windows.Forms.MessageBox]::Show(
            "Failed to launch test console:`r`n$($_.Exception.Message)",
            "WinUltix Test Launcher",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        )
    } finally {
        if ($null -ne $proc) { $proc.Dispose() }
    }
}

function Update-UltixGuiRunAllLabel {
    param([Parameter(Mandatory=$true)][hashtable]$Context)

    if ($Context.ChkIncludeLive.Checked) {
        $Context.BtnRunAll.Text = "Run All Suites (incl. Live)"
    } else {
        $Context.BtnRunAll.Text = "Run All Suites"
    }
}

function Update-UltixGuiSuiteButtons {
    param([Parameter(Mandatory=$true)][hashtable]$Context)

    $pnl = $Context.SuitePanel
    $oldControls = @($pnl.Controls)
    $pnl.Controls.Clear()
    foreach ($oc in $oldControls) {
        $oc.Dispose()
    }

    $suites = @(Get-UltixDiscoveredSuites -SuitesDir $Context.SuitesDir)
    $Context.HeaderSub.Text = "{0} suite(s) found | {1}" -f $suites.Count, $Context.RepoRoot

    $padX      = 16
    $colGap    = 10
    $rowGap    = 8
    $btnWidth  = 285
    $btnHeight = 40
    $maxGridH  = 460

    if ($suites.Count -eq 0) {
        $lblEmpty = New-Object System.Windows.Forms.Label
        $lblEmpty.Text      = "No *.Tests.ps1 files found under tests\suites."
        $lblEmpty.ForeColor = [System.Drawing.Color]::FromArgb(220, 140, 140)
        $lblEmpty.Font      = $Context.FontNormal
        $lblEmpty.AutoSize  = $true
        $lblEmpty.Location  = New-Object System.Drawing.Point(4, 8)
        $pnl.Controls.Add($lblEmpty)
        $gridHeight = 42
    } else {
        for ($i = 0; $i -lt $suites.Count; $i++) {
            $s   = $suites[$i]
            $col = $i % 2
            $row = [int][Math]::Floor($i / 2)

            $isLiveOnly  = ($s.Tiers.Count -eq 1 -and $s.Tiers[0] -eq "Live")
            $displayName = $s.Name -replace '\.Tests$', ''
            $tierTag     = ($s.Tiers -join ',')

            $btn = New-Object System.Windows.Forms.Button
            $btn.Text        = "[{0}] {1}" -f $tierTag, $displayName
            $btn.Tag         = $s
            $btn.UseMnemonic = $false
            $btn.Font        = $Context.FontNormal
            $btn.FlatStyle   = [System.Windows.Forms.FlatStyle]::Flat
            $btn.TextAlign   = [System.Drawing.ContentAlignment]::MiddleLeft
            $btn.Padding     = New-Object System.Windows.Forms.Padding(10, 0, 6, 0)
            $btn.Size        = New-Object System.Drawing.Size($btnWidth, $btnHeight)
            $btn.Location    = New-Object System.Drawing.Point(($col * ($btnWidth + $colGap)), ($row * ($btnHeight + $rowGap)))
            $btn.Cursor      = [System.Windows.Forms.Cursors]::Hand

            if ($isLiveOnly) {
                $btn.BackColor = [System.Drawing.Color]::FromArgb(62, 48, 30)
                $btn.ForeColor = [System.Drawing.Color]::FromArgb(255, 210, 130)
                $btn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(145, 105, 45)
            } else {
                $btn.BackColor = [System.Drawing.Color]::FromArgb(43, 45, 56)
                $btn.ForeColor = [System.Drawing.Color]::FromArgb(230, 234, 240)
                $btn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(72, 76, 94)
            }
            $btn.FlatAppearance.BorderSize = 1

            $btn.Add_Click({
                $formRef = $this.FindForm()
                if ($null -eq $formRef -or $null -eq $formRef.Tag) { return }
                $c = $formRef.Tag
                $suiteMeta = $this.Tag
                $isLive = ($suiteMeta.Tiers.Count -eq 1 -and $suiteMeta.Tiers[0] -eq "Live")
                $tierArg = if ($isLive) { "Live" } else { "All" }
                $shortName = $suiteMeta.Name -replace '\.Tests$', ''
                Start-UltixTestConsoleWindow `
                    -PsExe $c.PsExe `
                    -RunnerPath $c.RunnerPath `
                    -RepoRoot $c.RepoRoot `
                    -WindowTitle ("WinUltix Tests - {0}" -f $shortName) `
                    -SuiteFilter $suiteMeta.FileName `
                    -Tier $tierArg `
                    -FailFast:$c.ChkFailFast.Checked
            })

            $pnl.Controls.Add($btn)
        }
        $rows = [int][Math]::Ceiling($suites.Count / 2.0)
        $gridHeight = ($rows * $btnHeight) + (($rows - 1) * $rowGap)
    }

    $needsScroll = ($gridHeight -gt $maxGridH)
    $panelHeight = if ($needsScroll) { $maxGridH } else { $gridHeight }
    $panelWidth  = if ($needsScroll) { ($btnWidth * 2) + $colGap + 22 } else { ($btnWidth * 2) + $colGap }

    $pnl.AutoScroll = $needsScroll
    $pnl.Size       = New-Object System.Drawing.Size($panelWidth, $panelHeight)

    $formW = $panelWidth + ($padX * 2)
    $yOpts = $pnl.Bottom + 14
    $chkLiveX = $padX + [Math]::Max(110, ($Context.ChkFailFast.PreferredSize.Width + 20))
    $Context.ChkFailFast.Location    = New-Object System.Drawing.Point($padX, ($yOpts + 5))
    $Context.ChkIncludeLive.Location = New-Object System.Drawing.Point($chkLiveX, ($yOpts + 5))
    $Context.BtnRefresh.Location     = New-Object System.Drawing.Point(($formW - $padX - $Context.BtnRefresh.Width), $yOpts)

    $yRunAll = $yOpts + 42
    $Context.BtnRunAll.Location = New-Object System.Drawing.Point($padX, $yRunAll)
    $Context.BtnRunAll.Size     = New-Object System.Drawing.Size($panelWidth, 46)
    $Context.BtnRunAll.Enabled  = ($suites.Count -gt 0)

    $Context.HeaderSub.Size  = New-Object System.Drawing.Size($panelWidth, 22)
    $Context.Form.ClientSize = New-Object System.Drawing.Size($formW, ($yRunAll + 46 + 16))
    Update-UltixGuiRunAllLabel -Context $Context
}

function Show-WinUltixTestsGui {
    param(
        [Parameter(Mandatory=$true)][string]$PsExe,
        [Parameter(Mandatory=$true)][string]$RunnerPath,
        [Parameter(Mandatory=$true)][string]$SuitesDir,
        [Parameter(Mandatory=$true)][string]$RepoRoot,
        [switch]$DefaultFailFast,
        [switch]$DefaultIncludeLive
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $fontTitle  = $null
    $fontSub    = $null
    $fontNormal = $null
    $fontBold   = $null
    $form       = $null

    try {
        $fontTitle  = New-Object System.Drawing.Font("Segoe UI", 13, [System.Drawing.FontStyle]::Bold)
        $fontSub    = New-Object System.Drawing.Font("Segoe UI", 9.5)
        $fontNormal = New-Object System.Drawing.Font("Segoe UI", 10)
        $fontBold   = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)

        $form = New-Object System.Windows.Forms.Form
        $form.Text            = "WinUltix Test Launcher"
        $form.BackColor       = [System.Drawing.Color]::FromArgb(26, 27, 34)
        $form.ForeColor       = [System.Drawing.Color]::FromArgb(230, 234, 240)
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
        $form.MaximizeBox     = $false
        $form.StartPosition   = [System.Windows.Forms.FormStartPosition]::CenterScreen

        $lblTitle = New-Object System.Windows.Forms.Label
        $lblTitle.Text      = "WinUltix Regression Test Launcher"
        $lblTitle.Font      = $fontTitle
        $lblTitle.ForeColor = [System.Drawing.Color]::FromArgb(120, 200, 255)
        $lblTitle.AutoSize  = $true
        $lblTitle.Location  = New-Object System.Drawing.Point(16, 12)
        $form.Controls.Add($lblTitle)

        $lblSub = New-Object System.Windows.Forms.Label
        $lblSub.Font         = $fontSub
        $lblSub.ForeColor    = [System.Drawing.Color]::FromArgb(150, 156, 170)
        $lblSub.AutoSize     = $false
        $lblSub.AutoEllipsis = $true
        $lblSub.Location     = New-Object System.Drawing.Point(16, 40)
        $lblSub.Size         = New-Object System.Drawing.Size(580, 22)
        $form.Controls.Add($lblSub)

        $pnlSuites = New-Object System.Windows.Forms.Panel
        $pnlSuites.Location  = New-Object System.Drawing.Point(16, 68)
        $pnlSuites.BackColor = $form.BackColor
        $form.Controls.Add($pnlSuites)

        $chkFailFast = New-Object System.Windows.Forms.CheckBox
        $chkFailFast.Text      = "FailFast"
        $chkFailFast.Font      = $fontNormal
        $chkFailFast.ForeColor = $form.ForeColor
        $chkFailFast.AutoSize  = $true
        $chkFailFast.Checked   = $DefaultFailFast.IsPresent
        $form.Controls.Add($chkFailFast)

        $chkIncludeLive = New-Object System.Windows.Forms.CheckBox
        $chkIncludeLive.Text      = "Include Live (Run All)"
        $chkIncludeLive.Font      = $fontNormal
        $chkIncludeLive.ForeColor = $form.ForeColor
        $chkIncludeLive.AutoSize  = $true
        $chkIncludeLive.Checked   = $DefaultIncludeLive.IsPresent
        $form.Controls.Add($chkIncludeLive)

        $btnRefresh = New-Object System.Windows.Forms.Button
        $btnRefresh.Text        = "Refresh"
        $btnRefresh.Font        = $fontNormal
        $btnRefresh.FlatStyle   = [System.Windows.Forms.FlatStyle]::Flat
        $btnRefresh.BackColor   = [System.Drawing.Color]::FromArgb(38, 40, 50)
        $btnRefresh.ForeColor   = [System.Drawing.Color]::FromArgb(210, 216, 226)
        $btnRefresh.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(72, 76, 94)
        $btnRefresh.FlatAppearance.BorderSize  = 1
        $btnRefresh.Size        = New-Object System.Drawing.Size(80, 26)
        $btnRefresh.Cursor      = [System.Windows.Forms.Cursors]::Hand
        $form.Controls.Add($btnRefresh)

        $btnRunAll = New-Object System.Windows.Forms.Button
        $btnRunAll.Text        = "Run All Suites"
        $btnRunAll.Font        = $fontBold
        $btnRunAll.FlatStyle   = [System.Windows.Forms.FlatStyle]::Flat
        $btnRunAll.BackColor   = [System.Drawing.Color]::FromArgb(30, 105, 165)
        $btnRunAll.ForeColor   = [System.Drawing.Color]::White
        $btnRunAll.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(65, 145, 210)
        $btnRunAll.FlatAppearance.BorderSize  = 1
        $btnRunAll.Cursor      = [System.Windows.Forms.Cursors]::Hand
        $form.Controls.Add($btnRunAll)

        $ctx = @{
            Form           = $form
            HeaderSub      = $lblSub
            SuitePanel     = $pnlSuites
            ChkFailFast    = $chkFailFast
            ChkIncludeLive = $chkIncludeLive
            BtnRefresh     = $btnRefresh
            BtnRunAll      = $btnRunAll
            FontNormal     = $fontNormal
            PsExe          = $PsExe
            RunnerPath     = $RunnerPath
            SuitesDir      = $SuitesDir
            RepoRoot       = $RepoRoot
        }
        $form.Tag = $ctx

        $chkIncludeLive.Add_CheckedChanged({
            $formRef = $this.FindForm()
            if ($null -ne $formRef -and $null -ne $formRef.Tag) {
                Update-UltixGuiRunAllLabel -Context $formRef.Tag
            }
        })

        $btnRefresh.Add_Click({
            $formRef = $this.FindForm()
            if ($null -ne $formRef -and $null -ne $formRef.Tag) {
                Update-UltixGuiSuiteButtons -Context $formRef.Tag
            }
        })

        $btnRunAll.Add_Click({
            $formRef = $this.FindForm()
            if ($null -eq $formRef -or $null -eq $formRef.Tag) { return }
            $c = $formRef.Tag
            Start-UltixTestConsoleWindow `
                -PsExe $c.PsExe `
                -RunnerPath $c.RunnerPath `
                -RepoRoot $c.RepoRoot `
                -WindowTitle "WinUltix Tests - All Suites" `
                -Tier "All" `
                -IncludeLive:$c.ChkIncludeLive.Checked `
                -FailFast:$c.ChkFailFast.Checked
        })

        Update-UltixGuiSuiteButtons -Context $ctx
        [void]$form.ShowDialog()
    } finally {
        if ($null -ne $form)       { $form.Dispose() }
        if ($null -ne $fontBold)   { $fontBold.Dispose() }
        if ($null -ne $fontNormal) { $fontNormal.Dispose() }
        if ($null -ne $fontSub)    { $fontSub.Dispose() }
        if ($null -ne $fontTitle)  { $fontTitle.Dispose() }
    }
}

if ($Gui.IsPresent) {
    Show-WinUltixTestsGui `
        -PsExe $ps51Exe `
        -RunnerPath $PSCommandPath `
        -SuitesDir $suitesDir `
        -RepoRoot $resolvedRoot `
        -DefaultFailFast:$FailFast.IsPresent `
        -DefaultIncludeLive:$IncludeLive.IsPresent
    exit 0
}

$allSuites = @(Get-UltixDiscoveredSuites -SuitesDir $suitesDir)

if ($allSuites.Count -eq 0) {
    Write-Error "[!] No *.Tests.ps1 files found under $suitesDir"
    exit 1
}

# Filter suites by Tier / -IncludeLive and optional -Suite selector
$selectedSuites = [System.Collections.Generic.List[PSCustomObject]]::new()
$skippedLiveCnt = 0

foreach ($s in $allSuites) {
    $isLiveOnly = ($s.Tiers.Count -eq 1 -and $s.Tiers[0] -eq "Live")
    $tierMatch  = $false

    if ($Tier -eq "All") {
        if ($isLiveOnly) {
            if ($IncludeLive.IsPresent) {
                $tierMatch = $true
            } else {
                $skippedLiveCnt++
                continue
            }
        } else {
            $tierMatch = $true
        }
    } else {
        $tierMatch = ($s.Tiers -contains $Tier)
    }

    if (-not $tierMatch) { continue }

    if ($Suite.Count -gt 0) {
        $nameHit = $false
        foreach ($flt in $Suite) {
            if ([string]::IsNullOrWhiteSpace($flt)) { continue }
            $cleanFlt = $flt.Trim()
            if ($s.FileName -like $cleanFlt -or $s.Name -like $cleanFlt -or
                $s.FileName.IndexOf($cleanFlt, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $nameHit = $true
                break
            }
        }
        if (-not $nameHit) { continue }
    }

    [void]$selectedSuites.Add($s)
}

if ($selectedSuites.Count -eq 0) {
    Write-Warning "[!] Zero test suites matched filters (Tier=$Tier, IncludeLive=$($IncludeLive.IsPresent), Suite=$($Suite -join ','))."
    exit 1
}

$totalSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " WINULTIX REGRESSION TEST RUNNER (Windows PowerShell 5.1)" -ForegroundColor Cyan
Write-Host " RepoRoot : $resolvedRoot" -ForegroundColor Gray
Write-Host (" Mode     : Tier={0} | IncludeLive={1} | FailFast={2} | Suites={3}" -f $Tier, $IncludeLive.IsPresent, $FailFast.IsPresent, $selectedSuites.Count) -ForegroundColor Gray
if ($skippedLiveCnt -gt 0) {
    Write-Host " Note     : $skippedLiveCnt Live suite(s) skipped (pass -IncludeLive or -Tier Live to include)." -ForegroundColor DarkGray
}
Write-Host "============================================================" -ForegroundColor Cyan

$suiteReports = [System.Collections.Generic.List[PSCustomObject]]::new()
$totalPassed  = 0
$totalFailed  = 0
$totalSkipped = 0
$crashedCnt   = 0
$sentinel     = "__ULTIX_TEST_RESULT__:"

foreach ($s in $selectedSuites) {
    $argParts = @(
        "-NoProfile",
        "-NonInteractive",
        "-ExecutionPolicy", "Bypass",
        "-STA",
        "-File", "`"$($s.FullPath)`"",
        "-RepoRoot", "`"$resolvedRoot`"",
        "-EmitJsonResult"
    )
    if ($FailFast.IsPresent) {
        $argParts += "-FailFast"
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $ps51Exe
    $psi.Arguments              = ($argParts -join " ")
    $psi.WorkingDirectory       = $resolvedRoot
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true

    $proc = $null
    $stdoutText = ""
    $stderrText = ""
    $childExit  = -1
    $childSw    = [System.Diagnostics.Stopwatch]::StartNew()

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -eq $proc) {
            throw "Failed to spawn isolated powershell.exe process for $($s.FileName)."
        }
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $stdoutText = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        $stderrText = $stderrTask.GetAwaiter().GetResult()
        $childExit  = [int]$proc.ExitCode
    } finally {
        $childSw.Stop()
        if ($null -ne $proc) { $proc.Dispose() }
    }

    $parsedResult = $null
    foreach ($line in ($stdoutText -split "\r?\n")) {
        if ($line.StartsWith($sentinel, [System.StringComparison]::Ordinal)) {
            $jsonBody = $line.Substring($sentinel.Length)
            try {
                $parsedResult = $jsonBody | ConvertFrom-Json -ErrorAction Stop
            } catch {
                $parsedResult = $null
            }
            continue
        }
        if ($line -match '^\s*\[PASS\]') {
            Write-Host $line -ForegroundColor Green
        } elseif ($line -match '^\s*\[FAIL\]') {
            Write-Host $line -ForegroundColor Red
        } elseif ($line -match '^\s*\[SKIP\]') {
            Write-Host $line -ForegroundColor Yellow
        } elseif ($line -match '^=== SUITE:') {
            Write-Host $line -ForegroundColor Cyan
        } elseif ($line -match '^--- \[(PASS|FAIL)\]') {
            $c = if ($matches[1] -eq "PASS") { "Green" } else { "Red" }
            Write-Host $line -ForegroundColor $c
        } elseif (-not [string]::IsNullOrEmpty($line)) {
            Write-Host $line
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($stderrText)) {
        Write-Host "  [STDERR] $($s.FileName):" -ForegroundColor Red
        foreach ($el in ($stderrText -split "\r?\n")) {
            if (-not [string]::IsNullOrWhiteSpace($el)) {
                Write-Host "    $el" -ForegroundColor DarkRed
            }
        }
    }

    if ($null -eq $parsedResult) {
        $crashedCnt++
        $totalFailed++
        [void]$suiteReports.Add([PSCustomObject]@{
            Suite      = $s.Name
            Status     = "CRASH"
            Passed     = 0
            Failed     = 1
            Skipped    = 0
            DurationMs = [int]$childSw.ElapsedMilliseconds
            ExitCode   = $childExit
        })
        Write-Host "  [FAIL] Suite $($s.FileName) crashed or did not emit structured result (ExitCode=$childExit)." -ForegroundColor Red
    } else {
        $pCnt = [int]$parsedResult.Passed
        $fCnt = [int]$parsedResult.Failed
        $sCnt = [int]$parsedResult.Skipped
        if ($childExit -ne 0 -and $fCnt -eq 0) {
            $fCnt = 1
        }
        $totalPassed  += $pCnt
        $totalFailed  += $fCnt
        $totalSkipped += $sCnt

        $stLabel = if ($fCnt -eq 0 -and $childExit -eq 0) { "PASS" } else { "FAIL" }
        [void]$suiteReports.Add([PSCustomObject]@{
            Suite      = [string]$parsedResult.Suite
            Status     = $stLabel
            Passed     = $pCnt
            Failed     = $fCnt
            Skipped    = $sCnt
            DurationMs = [int]$parsedResult.DurationMs
            ExitCode   = $childExit
        })
    }

    if ($FailFast.IsPresent -and ($totalFailed -gt 0 -or $crashedCnt -gt 0)) {
        Write-Host "`n[!] FailFast enabled: aborting remaining suites." -ForegroundColor Yellow
        break
    }
}

$totalSw.Stop()

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " GLOBAL SUMMARY" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
foreach ($rep in $suiteReports) {
    $rowColor = if ($rep.Status -eq "PASS") { "Green" } else { "Red" }
    Write-Host ("  [{0,-5}] {1,-32} Pass:{2,4}  Fail:{3,3}  Skip:{4,3}  ({5} ms)" -f `
        $rep.Status, $rep.Suite, $rep.Passed, $rep.Failed, $rep.Skipped, $rep.DurationMs) -ForegroundColor $rowColor
}
Write-Host "------------------------------------------------------------" -ForegroundColor Cyan
$overallColor = if ($totalFailed -eq 0 -and $crashedCnt -eq 0) { "Green" } else { "Red" }
$overallTag   = if ($totalFailed -eq 0 -and $crashedCnt -eq 0) { "ALL PASSED" } else { "FAILED" }
Write-Host ("  RESULT: {0} | Suites: {1} | Passed: {2} | Failed: {3} | Skipped: {4} | Time: {5} ms" -f `
    $overallTag, $suiteReports.Count, $totalPassed, $totalFailed, $totalSkipped, [int]$totalSw.ElapsedMilliseconds) -ForegroundColor $overallColor
Write-Host "============================================================" -ForegroundColor Cyan

if ($totalFailed -gt 0 -or $crashedCnt -gt 0) {
    exit 1
}
exit 0
