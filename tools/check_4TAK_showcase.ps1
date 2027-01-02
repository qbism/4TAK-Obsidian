# Regenerate and validate the 4TAK prefab gallery.
#
#   pwsh -File tools/check_4TAK_showcase.ps1
#   pwsh -File tools/check_4TAK_showcase.ps1 -SkipMovement
#
# Runs the generator/coverage audit, static map checks, q2tool BSP/QBSP/fast VIS
# with warnings treated as failures, structural catalog/map checks, and the
# dedicated-server Pmove stair routes from games/4TAK/showcase/checks.json.

param(
  [string]$Q2Tool = "",
  [string]$GameDir = "$env:USERPROFILE\quake2",
  [string]$Q2Assets = "",
  [switch]$SkipCompile,
  [switch]$SkipMovement
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$work = Join-Path $env:TEMP "opencode\4TAK-showcase-check"
$mapDir = Join-Path $work "maps"
$routeDir = Join-Path $work "routes"
$showcaseMap = Join-Path $repo "games\4TAK\showcase\4TAK_prefab_gallery.map"
$bsp = Join-Path $mapDir "4TAK_prefab_gallery.bsp"

if ($SkipCompile -and -not $SkipMovement) {
  throw "Movement validation needs the compiled BSP; do not combine -SkipCompile with movement."
}
if (-not $Q2Tool) {
  foreach ($candidate in @(
    (Join-Path $GameDir "q2tool.exe"),
    (Join-Path $repo "build\q2tool_bigstack.exe")
  )) {
    if (Test-Path -LiteralPath $candidate) { $Q2Tool = $candidate; break }
  }
}
if (-not $SkipCompile) {
  if (-not $Q2Tool -or -not (Test-Path -LiteralPath $Q2Tool)) {
    throw "q2tool.exe not found. Pass -Q2Tool <path> or set -GameDir."
  }
  if (-not $Q2Assets) { $Q2Assets = Join-Path $work "_assets" }
  if (-not (Test-Path -LiteralPath (Join-Path $Q2Assets "textures"))) {
    $baseq2 = Join-Path $GameDir "baseq2"
    if (-not (Test-Path -LiteralPath $baseq2)) {
      throw "No loose q2tool assets and no baseq2 directory at $baseq2. Pass -Q2Assets."
    }
    New-Item -ItemType Directory -Force $Q2Assets | Out-Null
    & pwsh -NoProfile -File (Join-Path $PSScriptRoot "extract_4TAK_assets.ps1") `
      -Baseq2 $baseq2 -OutDir $Q2Assets *> (Join-Path $work "extract-assets.log")
    if ($LASTEXITCODE -or -not (Test-Path -LiteralPath (Join-Path $Q2Assets "textures"))) {
      Get-Content (Join-Path $work "extract-assets.log") -Tail 20
      throw "Could not extract loose q2tool assets from $baseq2."
    }
  }
}

New-Item -ItemType Directory -Force $mapDir, $routeDir | Out-Null
Push-Location $repo
try {
  Write-Host "== regenerate and coverage audit =="
  node tools/gen_4TAK_showcase.cjs
  if ($LASTEXITCODE) { throw "Showcase generation or coverage audit failed." }

  Write-Host "== 4TAK map checks =="
  $mapCheck = Join-Path $work "map-check.log"
  & (Join-Path $PSScriptRoot "check_4TAK_map.ps1") -Map $showcaseMap *> $mapCheck
  $mapCheckExit = $LASTEXITCODE
  Get-Content $mapCheck
  if ($mapCheckExit -or (Select-String -Path $mapCheck -Pattern "^WARNING:")) {
    throw "4TAK map check reported errors or warnings."
  }

  Write-Host "== showcase catalog/map structure =="
  node tools/check_4TAK_showcase.cjs
  if ($LASTEXITCODE) { throw "Showcase structural checks failed." }

  if (-not $SkipCompile) {
    Write-Host "== q2tool BSP/QBSP/fast VIS =="
    Remove-Item (Join-Path $mapDir "*") -Force -ErrorAction SilentlyContinue
    Copy-Item -LiteralPath $showcaseMap -Destination (Join-Path $mapDir "4TAK_prefab_gallery.map") -Force
    $compileLog = Join-Path $work "compile.log"
    Push-Location $work
    try {
      & $Q2Tool -bsp -qbsp -vis -fast -moddir $work -basedir $Q2Assets -gamedir $GameDir `
        (Join-Path $mapDir "4TAK_prefab_gallery.map") *> $compileLog
      $compileExit = $LASTEXITCODE
    } finally { Pop-Location }
    if ($compileExit) {
      Get-Content $compileLog -Tail 30
      throw "q2tool failed with exit code $compileExit."
    }
    $compileProblems = @(Select-String -Path $compileLog -Pattern "WARNING:|ERROR|\*\*\*\* leaked|mixed face contents")
    if ($compileProblems.Count) {
      $compileProblems | Select-Object -First 20 | ForEach-Object { $_.Line }
      throw "q2tool reported warnings or errors; the gallery must compile cleanly."
    }
    Write-Host "q2tool clean (no warnings or errors)"
  }

  if (-not $SkipMovement) {
    Write-Host "== dedicated-server stair routes =="
    $checks = Get-Content (Join-Path $repo "games\4TAK\showcase\checks.json") -Raw | ConvertFrom-Json
    foreach ($route in $checks.tower.stairRoutes) {
      $routeFile = Join-Path $routeDir "$($route.name).txt"
      $lines = @()
      for ($i = 0; $i -lt $route.waypoints.Count; $i++) {
        $wp = $route.waypoints[$i]
        $prefix = if ($i -eq 0) { "S" } else { "W" }
        $lines += "$prefix $($wp[0]) $($wp[1]) $($wp[2])"
      }
      Set-Content -LiteralPath $routeFile -Value $lines
      $moveLog = Join-Path $work "move-$($route.name).log"
      try {
        & (Join-Path $PSScriptRoot "traversal\test.ps1") -Bsp $bsp -Route $routeFile `
          -GameDir $GameDir *> $moveLog
        if ($LASTEXITCODE) { throw "exit $LASTEXITCODE" }
      } catch {
        Get-Content $moveLog -Tail 12 -ErrorAction SilentlyContinue
        throw "Movement route '$($route.name)' failed: $_"
      }
      $passLine = Get-Content $moveLog | Where-Object { $_ -match "^PASS \d+$" } | Select-Object -Last 1
      Write-Host ("  {0,-8} floors {1}: {2}" -f $route.name, $route.floors, $passLine)
    }
  }

  Write-Host "PASS 4TAK showcase regeneration and validation"
} finally {
  Pop-Location
}
