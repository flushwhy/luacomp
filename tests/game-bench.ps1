# Benchmark the Lumen Vault game in headless mode. Measures the full frame loop
# (update + draw + present) under the luacomp LÖVE runtime. Pass -Baseline to
# compare against another compiler (e.g. the pre-dynamic-values main branch).
param(
  [int]$Repeat = 9,
  [int]$Frames = 300,
  [string]$Baseline = "",
  [switch]$SkipBuild
)

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }

$main = Join-Path $root "examples\lumen\main.lua"
if (-not (Test-Path $main)) { Write-Host "Lumen main.lua not found: $main"; exit 1 }

$tempDirectory = Join-Path $env:TEMP "luacomp-game-bench"
New-Item -ItemType Directory -Force $tempDirectory | Out-Null

function Median([double[]]$values) {
  $sorted = @($values | Sort-Object)
  $middle = [int][math]::Floor($sorted.Count / 2)
  if ($sorted.Count % 2 -eq 1) { return $sorted[$middle] }
  return ($sorted[$middle - 1] + $sorted[$middle]) / 2.0
}

function Build-Game([string]$compiler, [string]$out) {
  & $compiler build $main --gui -o $out | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Host "FAILED to build game with $compiler"; exit 1 }
}

function Bench([string]$exe, [bool]$demo) {
  $env:LOVE_FRAMES = $Frames
  if ($demo) { $env:LUMEN_DEMO = "1" } else { Remove-Item Env:LUMEN_DEMO -ErrorAction SilentlyContinue }
  $times = @()
  for ($i = 0; $i -lt $Repeat; $i++) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    & $exe | Out-Null
    $sw.Stop()
    $times += $sw.Elapsed.TotalMilliseconds
  }
  Remove-Item Env:LOVE_FRAMES -ErrorAction SilentlyContinue
  Remove-Item Env:LUMEN_DEMO -ErrorAction SilentlyContinue
  return ,$times
}

$currentExe = Join-Path $tempDirectory "lumen-current.exe"
if (-not $SkipBuild) { Build-Game $luacomp $currentExe }

$compare = $Baseline -or $env:LUACOMP_BASE
$baseExe = $null
if ($compare) {
  $compiler = if ($Baseline) { $Baseline } else { $env:LUACOMP_BASE }
  if (-not (Test-Path $compiler)) { Write-Host "baseline compiler not found: $compiler"; exit 1 }
  $baseExe = Join-Path $tempDirectory "lumen-baseline.exe"
  Build-Game $compiler $baseExe
}

Write-Host "Lumen Vault headless benchmark: $Frames frames, $Repeat runs per mode"
foreach ($mode in @(@("idle", $false), @("demo", $true))) {
  $currentTimes = Bench $currentExe $mode[1]
  $currentMedian = Median $currentTimes
  if ($baseExe) {
    $baseTimes = Bench $baseExe $mode[1]
    $baseMedian = Median $baseTimes
    $delta = ($currentMedian - $baseMedian) / $baseMedian * 100.0
    Write-Host ("  {0,-4} baseline {1,9:N1} ms   current {2,9:N1} ms   delta {3,6:N1}%" -f $mode[0], $baseMedian, $currentMedian, $delta)
  } else {
    Write-Host ("  {0,-4} current {1,9:N1} ms" -f $mode[0], $currentMedian)
  }
}
