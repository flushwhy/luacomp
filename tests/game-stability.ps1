# Stability check for Lumen's Lua logic. The same plain Lua sources and the same
# no-op LÖVE stub run under luacomp and LuaJIT, so the comparison covers the
# game scripts without the C renderer. Reports warm steady-state variance.
param(
  [int]$Repeat = 31,
  [int]$Warmup = 3,
  [int]$Frames = 300,
  [switch]$SkipBuild
)

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
$luajit = if ($env:LUAJIT) { $env:LUAJIT } else {
  $command = Get-Command luajit -ErrorAction SilentlyContinue
  if ($command) { $command.Source } else { $null }
}
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }
if (-not $luajit -or -not (Test-Path $luajit)) { Write-Host "LuaJIT not found. Set LUAJIT to its path."; exit 1 }

$source = Join-Path $root "examples\lumen"
$gameLogic = Join-Path $PSScriptRoot "game-logic"
foreach ($path in @($source, $gameLogic)) {
  if (-not (Test-Path $path)) { Write-Host "source directory not found: $path"; exit 1 }
}

$temp = Join-Path $env:TEMP "luacomp-game-stability"
New-Item -ItemType Directory -Force $temp | Out-Null
Get-ChildItem (Join-Path $source "*.lua") | Copy-Item -Destination $temp -Force
Copy-Item (Join-Path $gameLogic "driver.lua") -Destination $temp -Force
Copy-Item (Join-Path $gameLogic "love_stub.lua") -Destination $temp -Force

$driver = Join-Path $temp "driver.lua"
$logicExe = Join-Path $temp "lumen-logic.exe"
if (-not $SkipBuild) {
  & $luacomp build $driver --no-love --lua 5.1 -o $logicExe | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Host "FAILED to build luacomp game logic driver"; exit 1 }
}

function Get-Stats([double[]]$values) {
  $sorted = @($values | Sort-Object)
  $count = $sorted.Count
  $middle = [int][math]::Floor($count / 2)
  $median = if ($count % 2 -eq 1) { $sorted[$middle] }
            else { ($sorted[$middle - 1] + $sorted[$middle]) / 2.0 }
  $mean = ($values | Measure-Object -Average).Average
  $sumSquares = 0.0
  $outliers = 0
  foreach ($value in $values) {
    $sumSquares += ($value - $mean) * ($value - $mean)
    if ($median -gt 0 -and $value -gt $median * 1.5) { $outliers++ }
  }
  $stdDev = [math]::Sqrt($sumSquares / $count)
  $maximum = $sorted[$count - 1]
  [pscustomobject]@{
    Median = $median
    Min = $sorted[0]
    P95 = $sorted[[math]::Min($count - 1, [int][math]::Floor($count * 0.95))]
    P99 = $sorted[[math]::Min($count - 1, [int][math]::Floor($count * 0.99))]
    Max = $maximum
    StdDev = $stdDev
    CV = if ($mean -gt 0) { 100.0 * $stdDev / $mean } else { 0.0 }
    Tail = if ($median -gt 0) { $maximum / $median } else { 1.0 }
    Outliers = $outliers
  }
}

function Extract-Draws([string[]]$output) {
  foreach ($line in $output) {
    if ($line -match 'DRAWS\s+(\d+)') { return [int]$Matches[1] }
  }
  return -1
}

function Run-Engine([string]$engine, [string[]]$arguments, [bool]$demo) {
  $env:LUMEN_DIR = $temp
  $env:LUMEN_FRAMES = "$Frames"
  if ($demo) { $env:LUMEN_DEMO = "1" } else { Remove-Item Env:LUMEN_DEMO -ErrorAction SilentlyContinue }

  for ($sample = 0; $sample -lt $Warmup; $sample++) {
    & $engine @arguments | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host "run failed for $engine"; exit 1 }
  }

  $times = @()
  $draws = @()
  for ($sample = 0; $sample -lt $Repeat; $sample++) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $output = @(& $engine @arguments 2>&1)
    $watch.Stop()
    if ($LASTEXITCODE -ne 0) { Write-Host "run failed for $engine"; exit 1 }
    $times += $watch.Elapsed.TotalMilliseconds
    $draws += Extract-Draws $output
  }

  Remove-Item Env:LUMEN_DIR, Env:LUMEN_FRAMES -ErrorAction SilentlyContinue
  Remove-Item Env:LUMEN_DEMO -ErrorAction SilentlyContinue
  return [pscustomobject]@{ Times = $times; Draws = $draws }
}

Write-Host ("Lumen logic stability: {0} frames, {1} measured runs after {2} warm-ups" -f $Frames, $Repeat, $Warmup)
Write-Host ("{0,-8} {1,10} {2,10} {3,9} {4,9} {5,8} {6,-10} {7,-14} {8}" -f
  "mode", "lc median", "jit median", "lc CV%", "jit CV%", "ratio", "DRAWS", "stability", "speed")
$attention = 0

foreach ($mode in @(@("idle", $false), @("demo", $true))) {
  $compilerRun = Run-Engine $logicExe @() $mode[1]
  $jitRun = Run-Engine $luajit @($driver) $mode[1]

  $compilerStats = Get-Stats $compilerRun.Times
  $jitStats = Get-Stats $jitRun.Times
  $ratio = if ($jitStats.Median -gt 0) { $compilerStats.Median / $jitStats.Median } else { 0 }

  $drawSets = @($compilerRun.Draws | Sort-Object -Unique)
  $jitDrawSets = @($jitRun.Draws | Sort-Object -Unique)
  $drawLabel = "match"
  if ($drawSets.Count -ne 1 -or $jitDrawSets.Count -ne 1 -or $drawSets[0] -ne $jitDrawSets[0]) {
    $drawLabel = "mismatch"
  }

  $stability = "stable"
  if ($drawLabel -ne "match") { $stability = "work-mismatch" }
  elseif ($compilerStats.CV -gt 10.0 -and $compilerStats.CV -gt $jitStats.CV * 1.5) { $stability = "unstable" }
  elseif ($compilerStats.Tail -gt [math]::Max(1.5, $jitStats.Tail * 1.5)) { $stability = "tail" }
  if ($stability -ne "stable") { $attention++ }

  $speed = "same"
  if ($ratio -gt 1.25) { $speed = "slower" }
  elseif ($ratio -lt 0.8) { $speed = "faster" }

  Write-Host ("{0,-8} {1,10:N2}  {2,10:N2}  {3,8:N1}  {4,8:N1}  {5,7:N2}  {6,-10} {7,-14} {8}" -f
    $mode[0], $compilerStats.Median, $jitStats.Median,
    $compilerStats.CV, $jitStats.CV, $ratio, $drawLabel, $stability, $speed)
  Write-Host ("    luacomp med/p95/p99/max {0:N2}/{1:N2}/{2:N2}/{3:N2} ms   outliers {4}" -f
    $compilerStats.Median, $compilerStats.P95, $compilerStats.P99, $compilerStats.Max, $compilerStats.Outliers)
  Write-Host ("    LuaJIT  med/p95/p99/max {0:N2}/{1:N2}/{2:N2}/{3:N2} ms   outliers {4}" -f
    $jitStats.Median, $jitStats.P95, $jitStats.P99, $jitStats.Max, $jitStats.Outliers)
}

Write-Host ("modes with unstable variance, tails, or mismatched work: {0}" -f $attention)
