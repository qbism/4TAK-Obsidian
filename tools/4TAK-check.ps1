<#
.SYNOPSIS
  Official single-run / smoke test runner for 4TAK.

.DESCRIPTION
  Runs one seed (or -Smoke: the three Lua unit tests plus one quick Deanship
  generation) in a fresh isolated scratch runner. The runner is copied from a
  template runner (default %TEMP%\opencode\4TAKchecks-single) and refreshed
  with the working tree's scripts/games/data/etc, so the working tree is never
  modified. Seed and fixture overrides are applied only to the isolated copy
  and restored in finally; the copy is removed unless -KeepRunner is given.

  By default generation is quick (q2tool points at a nonexistent path).
  Use -Compile for a real q2tool BSP compile/leak check. Artifacts and a compact
  report.json are written under -OutDir (default
  %TEMP%\opencode\4TAK-check\<tag>). Exits nonzero on failure.

.PARAMETER Seed
  Seed word passed to the generator. Default: Deanship.

.PARAMETER Quick
  Generation-only mode (default). Skips q2tool BSP compilation. Cannot be
  combined with -Compile.

.PARAMETER Compile
  Use the real q2tool for BSP compile/leak checks. Respects TAK4TOOL if set,
  otherwise uses C:\Users\PC\quake2\q2tool.exe.

.PARAMETER Fixture
  Fixture name from tools/4TAKbrush/fixtures (with or without .lua) or a path
  to a Lua fixture file. Appended only to the isolated runner's
  scripts/mezzanine.lua and restored in finally.

.PARAMETER OutDir
  Artifact directory (logs, status, maps/, report.json, optional route.txt and
  checker logs). Relative paths resolve from the current directory.

.PARAMETER Tag
  Optional run label used in report.json and the default OutDir name.

.PARAMETER Runner
  Base scratch runner template containing obsidian-headless.exe and CONFIG.txt.
  Default: %TEMP%\opencode\4TAKchecks-single.

.PARAMETER NoMaps
  Do not copy exported maps/BSPs to OutDir\maps. Checker runs still use the
  isolated runner's map when available.

.PARAMETER Checks
  Run check_storeys.js (when the final layout has storeys, writing route.txt)
  and check_balance.js against the exported map. check_balance runs its
  --check regression assertions for unmodified Deanship runs.

.PARAMETER Smoke
  Run test_vertical.lua, test_bridges.lua, test_city.lua,
  test_story_context.lua and test_story_gameplay.lua, then one quick Deanship
  generation. Smoke forces quick mode.

.PARAMETER Lua
  Lua interpreter path override. Otherwise auto-detects lua on PATH, then
  %TEMP%\opencode\wave_lua.exe.

.PARAMETER KeepRunner
  Keep the isolated scratch runner directory for inspection.

.PARAMETER TimeoutSeconds
  Generation timeout. Default: 300s quick, 900s compile.

.EXAMPLE
  .\tools\4TAK-check.ps1 -Smoke
  .\tools\4TAK-check.ps1 -Seed Deanship -Quick
  .\tools\4TAK-check.ps1 -Seed Deanship -Compile -Checks -OutDir out\deanship
  .\tools\4TAK-check.ps1 -Seed Deanship -Fixture bridge_fixture -Compile -Tag bridge
#>
[CmdletBinding()]
param(
    [string]$Seed = "Deanship",
    [switch]$Quick,
    [switch]$Compile,
    [string]$Fixture = "",
    [string]$OutDir = "",
    [string]$Tag = "",
    [string]$Runner = "$env:TEMP\opencode\4TAKchecks-single",
    [switch]$NoMaps,
    [switch]$Checks,
    [switch]$Smoke,
    [string]$Lua = "",
    [switch]$KeepRunner,
    [int]$TimeoutSeconds = 0
)

$ErrorActionPreference = "Stop"
$started = Get-Date
$repoRoot = Split-Path $PSScriptRoot -Parent
$latin1 = [System.Text.Encoding]::GetEncoding(28591)
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$syncDirs = @("scripts", "games", "data", "language", "misc", "ports", "presets", "theme", "addons", "modules")

$tagValue = if ($Tag) { $Tag } elseif ($Smoke) { "smoke" } else { $Seed }
$modeValue = if ($Compile) { "compile" } else { "quick" }

$report = [ordered]@{
    schema = "4tak-check-report"
    version = 1
    generatedAt = $started.ToUniversalTime().ToString("o")
    seed = $Seed
    tag = $tagValue
    mode = $modeValue
    smoke = [bool]$Smoke
    fixture = $null
    fixturePath = $null
    phase = "not-run"
    errors = $null
    effectiveErrors = $null
    warnings = $null
    failureClass = "setup"
    passed = $false
    exitCode = 1
    processExitCode = $null
    elapsedSeconds = $null
    timeout = $false
    rerolls = 0
    layoutMetrics = $null
    check = [ordered]@{
        summary = $null
        errors = $null
        warnings = $null
        lines = @()
    }
    nav = [ordered]@{
        summary = $null
        exitReachable = $null
        nodes = $null
        rooms = $null
        upper = $null
        warningCount = 0
        warnings = @()
    }
    counts = [ordered]@{
        storeys = 0
        annexes = 0
        bridges = 0
        crossings = 0
        upstairsKeys = 0
    }
    lines = [ordered]@{
        storeys = @()
        annexes = @()
        bridges = @()
        crossings = @()
        upstairsKeys = @()
    }
    artifacts = [ordered]@{
        dir = $null
        report = $null
        logs = $null
        status = $null
        map = $null
        bsp = $null
        route = $null
        stdout = $null
        stderr = $null
        checkStoreys = $null
        checkBalance = $null
        luaTests = $null
        mapsDir = $null
    }
    checks = [ordered]@{
        luaTests = @()
        storeys = $null
        balance = $null
    }
    runner = [ordered]@{
        template = $Runner
        isolated = $null
        kept = $false
    }
    error = $null
}

$outDirResolved = $null
$reportPath = $null
$runRoot = $null
$stage = "setup"
$passedFlag = $false
$exitCodeValue = 1
$obsidianPath = $null
$mezzPath = $null
$origObsidian = $null
$origMezz = $null
$oldEnv = @{}

function Get-SummaryLine {
    param([string]$Text, [int]$MaxLength = 300)
    if (-not $Text) { return $null }
    $line = @($Text -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
    if (-not $line) { return $null }
    $line = $line.Trim()
    if ($line.Length -gt $MaxLength) { $line = $line.Substring(0, $MaxLength) }
    return $line
}

function Resolve-LuaInterpreter {
    param([string]$Override, [string]$Root)
    if ($Override) {
        if (Test-Path -LiteralPath $Override -PathType Leaf) {
            return (Resolve-Path -LiteralPath $Override).Path
        }
        $cmd = Get-Command $Override -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        throw "Lua interpreter not found: $Override"
    }
    $cmd = Get-Command lua -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $wave = Join-Path $env:TEMP "opencode\wave_lua.exe"
    if (Test-Path -LiteralPath $wave -PathType Leaf) { return $wave }
    throw "Lua 5.4 not found: put 'lua' on PATH, install $wave, or pass -Lua <path>"
}

function Copy-RunnerTemplate {
    param(
        [string]$Template,
        [string]$Root,
        [string]$Dest,
        [string[]]$SyncDirs
    )
    $templateFull = [System.IO.Path]::GetFullPath($Template).TrimEnd('\')
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\')
    if ($templateFull -ieq $rootFull) {
        throw "Runner template must be a scratch runner copy, not the repository root: $Template"
    }
    $exe = Join-Path $Template "obsidian-headless.exe"
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        throw "runner template missing obsidian-headless.exe: $Template"
    }
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null

    $exclude = @()
    foreach ($name in @("leakcheck_build", "trace", "trial") + $SyncDirs) {
        $path = Join-Path $Template $name
        if (Test-Path -LiteralPath $path) { $exclude += $path }
    }
    $rcArgs = @($Template, $Dest, "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NP")
    if ($exclude.Count -gt 0) {
        $rcArgs += "/XD"
        $rcArgs += $exclude
    }
    $rcArgs += "/XF"
    $rcArgs += @("LOGS.txt", "leakcheck.status.txt", "leakcheck.pak", "sweep-out.log", "sweep-err.log")
    & robocopy @rcArgs | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy of runner template failed ($LASTEXITCODE): $Template -> $Dest" }

    foreach ($dir in $SyncDirs) {
        $src = Join-Path $Root $dir
        if (-not (Test-Path -LiteralPath $src -PathType Container)) {
            if ($dir -in @("scripts", "games", "data")) {
                throw "repository directory missing: $src"
            }
            continue
        }
        $dst = Join-Path $Dest $dir
        New-Item -ItemType Directory -Force -Path $dst | Out-Null
        & robocopy $src $dst /E /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy of $dir failed ($LASTEXITCODE): $src -> $dst" }
    }

    if (-not (Test-Path -LiteralPath (Join-Path $Dest "obsidian-headless.exe") -PathType Leaf)) {
        throw "isolated runner missing obsidian-headless.exe"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $Dest "scripts\obsidian.lua") -PathType Leaf)) {
        throw "isolated runner missing scripts\obsidian.lua"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $Dest "scripts\mezzanine.lua") -PathType Leaf)) {
        throw "isolated runner missing scripts\mezzanine.lua"
    }
}

try {
    if ($Compile -and $Quick) { throw "-Quick and -Compile are mutually exclusive" }
    if ($Smoke -and $Compile) { throw "-Smoke runs a quick generation; omit -Compile" }
    if ($TimeoutSeconds -lt 0) { throw "-TimeoutSeconds must be non-negative" }

    if ($OutDir) {
        if ([System.IO.Path]::IsPathRooted($OutDir)) {
            $outDirResolved = [System.IO.Path]::GetFullPath($OutDir)
        } else {
            $outDirResolved = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $OutDir))
        }
    } else {
        $safeTag = [regex]::Replace($tagValue, "[^A-Za-z0-9._-]", "_")
        if (-not $safeTag) { $safeTag = "run" }
        $outDirResolved = Join-Path $env:TEMP "opencode\4TAK-check\$safeTag"
    }
    New-Item -ItemType Directory -Force -Path $outDirResolved | Out-Null
    $outDirResolved = (Resolve-Path -LiteralPath $outDirResolved).Path
    $reportPath = Join-Path $outDirResolved "report.json"
    $report.tag = $tagValue
    $report.mode = $modeValue
    $report.smoke = [bool]$Smoke
    $report.artifacts.dir = $outDirResolved
    $report.artifacts.report = $reportPath

    # Remove previous known artifacts so stale files are never reported.
    foreach ($name in @("report.json", "LOGS.txt", "leakcheck.status.txt", "stdout.log", "stderr.log",
                        "route.txt", "check_storeys.log", "check_balance.log", "lua-tests.log")) {
        Remove-Item -LiteralPath (Join-Path $outDirResolved $name) -Force -ErrorAction SilentlyContinue
    }
    $mapsOut = Join-Path $outDirResolved "maps"
    if (Test-Path -LiteralPath $mapsOut -PathType Container) {
        Get-ChildItem -LiteralPath $mapsOut -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like "4TAK_*" } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }

    # Resolve fixture early so a bad name fails before any long work.
    $fixturePath = $null
    $fixtureName = $null
    if ($Fixture) {
        if (Test-Path -LiteralPath $Fixture -PathType Leaf) {
            $fixturePath = (Resolve-Path -LiteralPath $Fixture).Path
        } else {
            $fixtureDir = Join-Path $repoRoot "tools\4TAKbrush\fixtures"
            $name = if ($Fixture.EndsWith(".lua")) { $Fixture } else { "$Fixture.lua" }
            $candidate = Join-Path $fixtureDir $name
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $fixturePath = (Resolve-Path -LiteralPath $candidate).Path
            } else {
                throw "fixture not found: '$Fixture' (looked in $fixtureDir)"
            }
        }
        $fixtureName = Split-Path $fixturePath -Leaf
        $report.fixture = $fixtureName
        $report.fixturePath = $fixturePath
    }

    # --- Smoke: standalone Lua unit tests -----------------------------------
    if ($Smoke) {
        $stage = "lua-tests"
        $luaExe = Resolve-LuaInterpreter -Override $Lua -Root $repoRoot
        $tests = @("test_vertical.lua", "test_bridges.lua", "test_city.lua", "test_story_context.lua", "test_story_gameplay.lua")
        $luaLog = [System.Text.StringBuilder]::new()
        $testResults = @()
        Push-Location $repoRoot
        try {
            foreach ($testName in $tests) {
                $testPath = Join-Path $repoRoot "tools\4TAKbrush\$testName"
                $out = @(& $luaExe $testPath 2>&1 | ForEach-Object { $_.ToString() })
                $code = $LASTEXITCODE
                $text = $out -join "`n"
                [void]$luaLog.AppendLine("=== $testName (exit $code) ===")
                if ($text) { [void]$luaLog.AppendLine($text) }
                $testResults += [ordered]@{
                    name = $testName
                    passed = ($code -eq 0)
                    exitCode = $code
                    summary = (Get-SummaryLine -Text $text)
                }
            }
        } finally {
            Pop-Location
        }
        $luaLogPath = Join-Path $outDirResolved "lua-tests.log"
        [System.IO.File]::WriteAllText($luaLogPath, $luaLog.ToString(), $utf8NoBom)
        $report.checks.luaTests = $testResults
        $report.artifacts.luaTests = $luaLogPath
        $failedTests = @($testResults | Where-Object { -not $_.passed } | ForEach-Object { $_.name })
        if ($failedTests.Count -gt 0) {
            throw "Lua unit test(s) failed: $($failedTests -join ', ')"
        }
    }

    # --- Fresh isolated runner ----------------------------------------------
    $stage = "runner"
    $runRoot = Join-Path $env:TEMP "opencode\4TAK-run-$([guid]::NewGuid().ToString('N').Substring(0, 12))"
    $report.runner.isolated = $runRoot
    Copy-RunnerTemplate -Template $Runner -Root $repoRoot -Dest $runRoot -SyncDirs $syncDirs

    $obsidianPath = Join-Path $runRoot "scripts\obsidian.lua"
    $mezzPath = Join-Path $runRoot "scripts\mezzanine.lua"
    $origObsidian = [System.IO.File]::ReadAllBytes($obsidianPath)
    $origMezz = [System.IO.File]::ReadAllBytes($mezzPath)

    # Seed override: same tail-append contract as seed_sweep.ps1, isolated copy only.
    $seedEscaped = $Seed.Replace('\', '\\').Replace("'", "\'")
    $obsidianText = $latin1.GetString($origObsidian)
    $obsidianLines = @($obsidianText -split "`r?`n")
    while ($obsidianLines.Count -gt 0) {
        $last = $obsidianLines[-1].Trim()
        if ($last -match '^function ob_get_(random_words|password)\(\) return ' -or $last -eq "") {
            if ($obsidianLines.Count -eq 1) { $obsidianLines = @() }
            else { $obsidianLines = $obsidianLines[0..($obsidianLines.Count - 2)] }
        } else {
            break
        }
    }
    $newObsidian = ($obsidianLines -join "`r`n") +
        "`r`nfunction ob_get_random_words() return '$seedEscaped' end`r`n" +
        "function ob_get_password() return '$seedEscaped' end`r`n"
    [System.IO.File]::WriteAllBytes($obsidianPath, $latin1.GetBytes($newObsidian))

    if ($fixturePath) {
        $mezzText = $latin1.GetString($origMezz)
        if (-not $mezzText.EndsWith("`n")) { $mezzText += "`r`n" }
        $fixtureText = $latin1.GetString([System.IO.File]::ReadAllBytes($fixturePath))
        $mezzText += "`r`n-- 4TAK-check fixture: $fixtureName`r`n" + $fixtureText + "`r`n"
        [System.IO.File]::WriteAllBytes($mezzPath, $latin1.GetBytes($mezzText))
    }

    # --- Run generation ------------------------------------------------------
    $stage = "generate"
    $q2tool = "C:\nonexistent\q2tool.exe"
    if ($Compile) {
        $candidates = @()
        if ($env:TAK4TOOL) { $candidates += $env:TAK4TOOL }
        $candidates += "C:\Users\PC\quake2\q2tool.exe"
        $q2tool = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1
        if (-not $q2tool) {
            throw "q2tool.exe not found for -Compile; set TAK4TOOL or install at C:\Users\PC\quake2\q2tool.exe"
        }
    }
    $baseDir = if ($env:TAK4_BASEDIR) { $env:TAK4_BASEDIR } else { "C:\Users\PC\quake2\baseq2" }
    $gameDir = if ($env:TAK4_GAMEDIR) { $env:TAK4_GAMEDIR } else { "C:\Users\PC\quake2" }
    $toolFlags = if ($env:TAK4TOOL_FLAGS) { $env:TAK4TOOL_FLAGS } else { "-bsp -qbsp -vis -fast" }
    foreach ($name in @("TAK4TOOL", "TAK4TOOL_FLAGS", "TAK4_BASEDIR", "TAK4_GAMEDIR", "TAK4_STRICT_NAV")) {
        $oldEnv[$name] = [Environment]::GetEnvironmentVariable($name, "Process")
    }
    [Environment]::SetEnvironmentVariable("TAK4TOOL", $q2tool, "Process")
    [Environment]::SetEnvironmentVariable("TAK4TOOL_FLAGS", $toolFlags, "Process")
    [Environment]::SetEnvironmentVariable("TAK4_BASEDIR", $baseDir, "Process")
    [Environment]::SetEnvironmentVariable("TAK4_GAMEDIR", $gameDir, "Process")
    [Environment]::SetEnvironmentVariable("TAK4_STRICT_NAV", "1", "Process")

    $timeout = if ($TimeoutSeconds -gt 0) { $TimeoutSeconds } elseif ($Compile) { 900 } else { 300 }
    $stdoutPath = Join-Path $outDirResolved "stdout.log"
    $stderrPath = Join-Path $outDirResolved "stderr.log"
    $report.artifacts.stdout = $stdoutPath
    $report.artifacts.stderr = $stderrPath
    $proc = Start-Process -FilePath (Join-Path $runRoot "obsidian-headless.exe") -WorkingDirectory $runRoot `
        -ArgumentList "-b", "leakcheck.pak", "-v" `
        -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -PassThru
    if (-not $proc.WaitForExit($timeout * 1000)) {
        $report.timeout = $true
        try { $proc.Kill() } catch { }
        $proc.WaitForExit()
    }
    $proc.Refresh()
    $report.processExitCode = $proc.ExitCode

    # --- Collect artifacts and parse the final attempt -----------------------
    $stage = "parse"
    $runnerLogs = Join-Path $runRoot "LOGS.txt"
    $runnerStatus = Join-Path $runRoot "leakcheck.status.txt"
    $statusLines = @()
    if (Test-Path -LiteralPath $runnerStatus -PathType Leaf) {
        Copy-Item -LiteralPath $runnerStatus -Destination (Join-Path $outDirResolved "leakcheck.status.txt") -Force
        $report.artifacts.status = Join-Path $outDirResolved "leakcheck.status.txt"
        $statusLines = @(Get-Content -LiteralPath $runnerStatus -ErrorAction SilentlyContinue)
    }
    $logText = ""
    if (Test-Path -LiteralPath $runnerLogs -PathType Leaf) {
        Copy-Item -LiteralPath $runnerLogs -Destination (Join-Path $outDirResolved "LOGS.txt") -Force
        $report.artifacts.logs = Join-Path $outDirResolved "LOGS.txt"
        $logText = Get-Content -LiteralPath $runnerLogs -Raw
    }
    $statusText = $statusLines -join "`n"

    $mapDir = Join-Path $runRoot "leakcheck_build\maps"
    $mapFiles = @(Get-ChildItem -LiteralPath $mapDir -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @(".map", ".bsp", ".pts", ".prt") -or $_.Name -like "*.q2tool.log" })
    $mapSrc = @($mapFiles | Where-Object { $_.Name -eq "4TAK_01.map" }) | Select-Object -First 1
    if (-not $mapSrc) {
        $mapSrc = @($mapFiles | Where-Object { $_.Extension -eq ".map" } | Sort-Object Length -Descending) | Select-Object -First 1
    }
    $bspSrc = $null
    if ($mapSrc) {
        $bspCandidate = Join-Path $mapDir ($mapSrc.BaseName + ".bsp")
        if (Test-Path -LiteralPath $bspCandidate -PathType Leaf) { $bspSrc = Get-Item -LiteralPath $bspCandidate }
    }
    if (-not $NoMaps -and $mapFiles.Count -gt 0) {
        $mapsCopy = Join-Path $outDirResolved "maps"
        New-Item -ItemType Directory -Force -Path $mapsCopy | Out-Null
        foreach ($file in $mapFiles) {
            Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $mapsCopy $file.Name) -Force
        }
        $report.artifacts.mapsDir = $mapsCopy
        if ($mapSrc) { $report.artifacts.map = Join-Path $mapsCopy $mapSrc.Name }
        if ($bspSrc) { $report.artifacts.bsp = Join-Path $mapsCopy $bspSrc.Name }
    }

    if ($statusText -match '(?m)^phase=(.*)$') { $report.phase = $Matches[1].Trim() }
    if ($statusText -match '(?m)^check_errors=(\d+)') { $report.errors = [int]$Matches[1] }
    if ($statusText -match '(?m)^check_warnings=(\d+)') { $report.warnings = [int]$Matches[1] }
    $statusElapsed = -1
    if ($statusText -match '(?m)^elapsed=(\d+)') { $statusElapsed = [int]$Matches[1] }
    $report.elapsedSeconds = if ($statusElapsed -ge 0) { $statusElapsed } else { [math]::Round(((Get-Date) - $started).TotalSeconds, 1) }
    $report.rerolls = ([regex]::Matches($logText, "RETRYING MAP")).Count

    $finalLog = if ($logText) { @($logText -split "RETRYING MAP")[-1] } else { "" }
    $finalLines = @($finalLog -split "`r?`n")

    # Failure classification mirrors seed_sweep.ps1; quick mode ignores the
    # expected "compilation failed" check error from the missing q2tool.
    $errLines = @($statusLines | Where-Object { $_ -match '^check=ERROR' })
    $effectiveErrLines = if (-not $Compile) {
        @($errLines | Where-Object { $_ -notmatch 'compilation failed' })
    } else { $errLines }
    $class = "ok"
    if ($report.timeout) {
        $class = "timeout"
    } elseif ($logText -match "ERROR MESSAGE") {
        $class = "lua-error"
    } elseif ($effectiveErrLines -match "incomplete elevator|shootable movewith|would not be touchable|path missing corner|elevator has fewer") {
        $class = "machinery"
    } elseif ($effectiveErrLines -match "exit unreachable|exit blocked|unmapped (start|exit)|navigation not checked|unreachable key") {
        $class = "nav"
    } elseif ($effectiveErrLines -match "rejected layout|missing planned key|missing pickup for key_|exit reachable without|bypassable quest locks|quest graph blocks exit") {
        $class = "quest"
    } elseif ($effectiveErrLines -match "compilation failed") {
        $class = "leak"
    } elseif ($effectiveErrLines.Count -gt 0) {
        $class = "check"
    } elseif ($Compile -and $report.phase -ne "done") {
        $class = "incomplete"
    } elseif (-not $statusText) {
        $class = if ($report.processExitCode -ne 0) { "runner" } else { "no-status" }
    } elseif ($Compile -and $report.processExitCode -ne 0) {
        $class = "runner"
    }
    $report.failureClass = $class
    # Quick mode expects the compile error from the nonexistent q2tool; report
    # it raw in errors and excluding that expected error in effectiveErrors.
    $report.effectiveErrors = $effectiveErrLines.Count

    # Layout metrics (last occurrence in the final attempt).
    $metricMatches = [regex]::Matches($finalLog, "4TAK layout metrics: reachable=(\S+) bypass=(\d+) avoidable=([\d.]+) pathlen=(\d+) deadends=(\d+) loops=(\d+) blocked_doors=(\d+)")
    if ($metricMatches.Count -gt 0) {
        $m = $metricMatches[$metricMatches.Count - 1]
        $report.layoutMetrics = [ordered]@{
            reachable = ($m.Groups[1].Value -eq "true")
            bypass = [int]$m.Groups[2].Value
            avoidable = [double]::Parse($m.Groups[3].Value, [System.Globalization.CultureInfo]::InvariantCulture)
            pathlen = [int]$m.Groups[4].Value
            deadends = [int]$m.Groups[5].Value
            loops = [int]$m.Groups[6].Value
            blockedDoors = [int]$m.Groups[7].Value
        }
    } else {
        $report.layoutMetrics = $null
    }

    # Feature counts and representative lines from the final attempt.
    $featurePatterns = [ordered]@{
        storeys = "^4TAK storeys:"
        annexes = "^4TAK annex:"
        bridges = "^4TAK bridge:"
        crossings = "^4TAK crossing:"
        upstairsKeys = "^4TAK upstairs key:"
    }
    foreach ($key in $featurePatterns.Keys) {
        $matched = @($finalLines | Where-Object { $_ -match $featurePatterns[$key] } | ForEach-Object { $_.Trim() })
        $report.counts[$key] = $matched.Count
        $report.lines[$key] = $matched
    }

    # Final 4TAK CHECK summary.
    $checkLines = @($finalLines | Where-Object { $_ -match "^4TAK CHECK:" } | ForEach-Object { $_.Trim() })
    $summaryLine = @($checkLines | Where-Object { $_ -match "^4TAK CHECK:\s*\d+\s+errors?,\s*\d+\s+warnings?$" }) | Select-Object -Last 1
    if (-not $summaryLine) { $summaryLine = $checkLines | Select-Object -Last 1 }
    $report.check.summary = $summaryLine
    $report.check.lines = $checkLines
    if ($null -ne $report.errors) { $report.check.errors = $report.errors } else { $report.check.errors = $null }
    if ($null -ne $report.warnings) { $report.check.warnings = $report.warnings } else { $report.check.warnings = $null }
    if ($summaryLine -match "^4TAK CHECK:\s*(\d+)\s+errors?,\s*(\d+)\s+warnings?$") {
        if ($null -eq $report.check.errors) { $report.check.errors = [int]$Matches[1] }
        if ($null -eq $report.check.warnings) { $report.check.warnings = [int]$Matches[2] }
    }

    # Navigation summary.
    $navLine = @($finalLines | Where-Object { $_ -match "^NAV REACHABILITY" } | ForEach-Object { $_.Trim() }) | Select-Object -Last 1
    $report.nav.summary = $navLine
    if ($navLine) {
        $report.nav.exitReachable = ($navLine -match "^NAV REACHABILITY: exit reachable")
        if ($navLine -match "(\d+/\d+) nodes, (\d+/\d+) rooms") {
            $report.nav.nodes = $Matches[1]
            $report.nav.rooms = $Matches[2]
        }
    }
    $upperMatch = [regex]::Match($finalLog, "exit reachable, nodes \d+/\d+, rooms \d+/\d+, upper (\d+/\d+)")
    if (-not $upperMatch.Success) {
        $upperMatch = [regex]::Match($finalLog, "mezzanine upper nodes reachable from start: (\d+/\d+)")
    }
    if ($upperMatch.Success) { $report.nav.upper = $upperMatch.Groups[1].Value }
    $navWarnings = @($finalLines | Where-Object { $_ -match "^NAV WARNING:" } | ForEach-Object { $_.Trim() })
    $report.nav.warningCount = $navWarnings.Count
    $report.nav.warnings = @($navWarnings | Select-Object -First 20)

    # --- Optional tool checks ------------------------------------------------
    $checksPassed = $true
    if ($Checks) {
        $stage = "checks"
        $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
        if (-not $nodeCmd) { throw "node not found on PATH; required for -Checks" }
        $checkMapPath = if ($mapSrc) { $mapSrc.FullName } else { $null }
        $checkLogPath = if ($report.artifacts.logs) { $report.artifacts.logs } elseif (Test-Path -LiteralPath $runnerLogs) { $runnerLogs } else { $null }

        if (-not $checkMapPath -or -not $checkLogPath) {
            $report.checks.storeys = [ordered]@{ ran = $false; passed = $false; reason = "map or LOGS.txt not produced" }
            $report.checks.balance = [ordered]@{ ran = $false; passed = $false; reason = "map not produced" }
            $checksPassed = $false
        } else {
            if ($report.counts.storeys -gt 0) {
                $routePath = Join-Path $outDirResolved "route.txt"
                $storeyLog = Join-Path $outDirResolved "check_storeys.log"
                $storeyScript = Join-Path $repoRoot "tools\4TAKbrush\check_storeys.js"
                $storeyOut = @(& node $storeyScript $checkMapPath $checkLogPath "--route=$routePath" 2>&1 | ForEach-Object { $_.ToString() })
                $storeyCode = $LASTEXITCODE
                $storeyText = $storeyOut -join "`n"
                [System.IO.File]::WriteAllText($storeyLog, $storeyText + "`n", $utf8NoBom)
                if (Test-Path -LiteralPath $routePath -PathType Leaf) { $report.artifacts.route = $routePath }
                $report.artifacts.checkStoreys = $storeyLog
                $report.checks.storeys = [ordered]@{
                    ran = $true
                    passed = ($storeyCode -eq 0)
                    exitCode = $storeyCode
                    summary = (Get-SummaryLine -Text $storeyText)
                    output = $storeyLog
                }
                if ($storeyCode -ne 0) { $checksPassed = $false }
            } else {
                $report.checks.storeys = [ordered]@{ ran = $false; reason = "no storey in final layout" }
            }

            $balanceLog = Join-Path $outDirResolved "check_balance.log"
            $balanceScript = Join-Path $repoRoot "tools\4TAKbrush\check_balance.js"
            $balanceArgs = @($balanceScript, $checkMapPath)
            $balanceCheck = ($Seed -eq "Deanship" -and -not $fixturePath)
            if ($balanceCheck) { $balanceArgs += "--check" }
            $balanceOut = @(& node @balanceArgs 2>&1 | ForEach-Object { $_.ToString() })
            $balanceCode = $LASTEXITCODE
            $balanceText = $balanceOut -join "`n"
            [System.IO.File]::WriteAllText($balanceLog, $balanceText + "`n", $utf8NoBom)
            $report.artifacts.checkBalance = $balanceLog
            $report.checks.balance = [ordered]@{
                ran = $true
                passed = ($balanceCode -eq 0)
                exitCode = $balanceCode
                asserted = $balanceCheck
                summary = (Get-SummaryLine -Text $balanceText 500)
                output = $balanceLog
            }
            if ($balanceCode -ne 0) { $checksPassed = $false }
        }
    }

    $luaPassed = $true
    if ($Smoke) {
        $luaPassed = (@($report.checks.luaTests | Where-Object { -not $_.passed }).Count -eq 0)
    }
    $passedFlag = ($report.failureClass -eq "ok" -and $luaPassed -and $checksPassed)
} catch {
    $message = $_.Exception.Message
    $report.error = $message
    if ($report.failureClass -in @("setup", "ok", "")) {
        $report.failureClass = switch ($stage) {
            "lua-tests" { "lua-test" }
            "runner" { "runner" }
            "generate" { "runner" }
            "parse" { "parse" }
            "checks" { "check" }
            default { "setup" }
        }
    }
    $passedFlag = $false
} finally {
    # Restore seeded/fixture runner files before deleting the copy.
    if ($runRoot) {
        try {
            if ($obsidianPath -and $origObsidian -and (Test-Path -LiteralPath $obsidianPath -PathType Leaf)) {
                [System.IO.File]::WriteAllBytes($obsidianPath, $origObsidian)
            }
            if ($mezzPath -and $origMezz -and (Test-Path -LiteralPath $mezzPath -PathType Leaf)) {
                [System.IO.File]::WriteAllBytes($mezzPath, $origMezz)
            }
        } catch {
            Write-Warning "could not restore isolated runner scripts: $($_.Exception.Message)"
        }
        if (-not (Test-Path -LiteralPath $runRoot)) {
            $report.runner.isolated = $null
        } elseif ($KeepRunner) {
            $report.runner.kept = $true
        } else {
            try {
                Remove-Item -LiteralPath $runRoot -Recurse -Force -ErrorAction Stop
                $report.runner.isolated = $null
            } catch {
                Write-Warning "could not remove isolated runner ${runRoot}: $($_.Exception.Message)"
                $report.runner.kept = $true
            }
        }
    }

    foreach ($name in $oldEnv.Keys) {
        [Environment]::SetEnvironmentVariable($name, $oldEnv[$name], "Process")
    }

    $report.passed = $passedFlag
    $exitCodeValue = if ($passedFlag) { 0 } else { 1 }
    $report.exitCode = $exitCodeValue
    $report.generatedAt = (Get-Date).ToUniversalTime().ToString("o")
    if ($null -eq $report.elapsedSeconds) {
        $report.elapsedSeconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    }

    if ($reportPath) {
        try {
            $json = $report | ConvertTo-Json -Depth 12
            [System.IO.File]::WriteAllText($reportPath, $json + "`n", $utf8NoBom)
        } catch {
            Write-Warning "could not write report.json: $($_.Exception.Message)"
            $exitCodeValue = 1
            $report.exitCode = 1
            $passedFlag = $false
        }
    }

    # --- Concise console summary --------------------------------------------
    Write-Host ""
    $fixtureLabel = if ($report.fixture) { $report.fixture } elseif ($Fixture) { $Fixture } else { "none" }
    Write-Host ("4TAK-check [{0}] seed='{1}' mode={2} fixture={3}" -f $report.tag, $report.seed, $report.mode, $fixtureLabel)
    if ($Smoke) {
        $luaTotal = @($report.checks.luaTests).Count
        $luaPass = @($report.checks.luaTests | Where-Object { $_.passed }).Count
        Write-Host ("lua tests: {0}/{1} passed" -f $luaPass, $luaTotal)
    }
    Write-Host ("phase={0} errors={1} warnings={2} class={3} rerolls={4} elapsed={5}s" -f `
        $report.phase, $report.errors, $report.warnings, $report.failureClass, $report.rerolls, $report.elapsedSeconds)
    if ($report.check.summary) { Write-Host ("check: {0}" -f $report.check.summary) }
    if ($report.nav.summary) { Write-Host ("nav: {0}" -f $report.nav.summary) }
    Write-Host ("features: storeys={0} annexes={1} bridges={2} crossings={3} upstairsKeys={4}" -f `
        $report.counts.storeys, $report.counts.annexes, $report.counts.bridges, $report.counts.crossings, $report.counts.upstairsKeys)
    if ($report.layoutMetrics) {
        $lm = $report.layoutMetrics
        Write-Host ("metrics: reachable={0} bypass={1} avoidable={2} pathlen={3} deadends={4} loops={5} blocked={6}" -f `
            $lm.reachable, $lm.bypass, $lm.avoidable, $lm.pathlen, $lm.deadends, $lm.loops, $lm.blockedDoors)
    }
    if ($report.checks.storeys) {
        $cs = $report.checks.storeys
        if ($cs.ran) { Write-Host ("check_storeys: {0} ({1})" -f $(if ($cs.passed) { "PASS" } else { "FAIL" }), $cs.summary) }
        else { Write-Host ("check_storeys: skipped ({0})" -f $cs.reason) }
    }
    if ($report.checks.balance) {
        $cb = $report.checks.balance
        if ($cb.ran) { Write-Host ("check_balance: {0}{1}" -f $(if ($cb.passed) { "PASS" } else { "FAIL" }), $(if ($cb.asserted) { " (--check)" } else { "" })) }
        else { Write-Host ("check_balance: skipped ({0})" -f $cb.reason) }
    }
    if ($report.error) { Write-Host ("ERROR: {0}" -f $report.error) }
    if ($reportPath) { Write-Host ("report: {0}" -f $reportPath) }
    if ($report.artifacts.dir) { Write-Host ("artifacts: {0}" -f $report.artifacts.dir) }
    $resultWord = if ($passedFlag) { "PASS" } else { "FAIL" }
    Write-Host ("RESULT: {0} (exit {1})" -f $resultWord, $exitCodeValue)
}

exit $exitCodeValue
