# Head-to-head stability check against LuaJIT. Each workload is launched many
# times per engine with a high-resolution stopwatch. Reports median, tails,
# standard deviation, and coefficient of variation. Startup cost is included
# for both engines, so the comparison is fair but absolute numbers include a
# few milliseconds of process setup. Use -Repeat 201 for a long stress run.
param([int]$Repeat = 51, [int]$Warmup = 3, [string]$Filter = "*")

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
$luajit = if ($env:LUAJIT) { $env:LUAJIT } else {
  $command = Get-Command luajit -ErrorAction SilentlyContinue
  if ($command) { $command.Source } else { $null }
}
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }
if (-not $luajit -or -not (Test-Path $luajit)) { Write-Host "LuaJIT not found. Set LUAJIT to its path."; exit 1 }

$temp = Join-Path $env:TEMP "luacomp-stability"
New-Item -ItemType Directory -Force $temp | Out-Null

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

$files = @(Get-ChildItem (Join-Path $PSScriptRoot "bench\*.lua") | Where-Object { $_.Name -like $Filter })
if ($files.Count -eq 0) { Write-Host "no benchmark files matched $Filter"; exit 1 }

Write-Host ("stability: {0} measured runs after {1} warm-ups per engine, high-resolution wall clock" -f $Repeat, $Warmup)
Write-Host ("{0,-24} {1,10} {2,10} {3,9} {4,9} {5,8} {6,-8} {7,-9} {8}" -f
  "workload", "lc median", "jit median", "lc CV%", "jit CV%", "ratio", "speed", "stability", "outliers")
$attention = 0

foreach ($file in $files) {
  $name = $file.BaseName
  $exe = Join-Path $temp "$name.exe"
  & $luacomp build $file.FullName -o $exe | Out-Null
  if ($LASTEXITCODE -ne 0) { Write-Host ("{0,-24} luacomp build failed" -f $name); $attention++; continue }

  # A freshly written executable pays a one-time AV/page-cache cold start on
  # Windows. Warm both engines so the samples measure steady-state behaviour.
  for ($sample = 0; $sample -lt $Warmup; $sample++) {
    & $exe | Out-Null
    & $luajit $file.FullName | Out-Null
  }

  $compilerTimes = @()
  $jitTimes = @()
  for ($sample = 0; $sample -lt $Repeat; $sample++) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    & $exe | Out-Null
    $watch.Stop()
    $compilerTimes += $watch.Elapsed.TotalMilliseconds

    $watch = [Diagnostics.Stopwatch]::StartNew()
    & $luajit $file.FullName | Out-Null
    $watch.Stop()
    $jitTimes += $watch.Elapsed.TotalMilliseconds
  }

  $compilerStats = Get-Stats $compilerTimes
  $jitStats = Get-Stats $jitTimes
  $ratio = if ($jitStats.Median -gt 0) { $compilerStats.Median / $jitStats.Median } else { 0 }
  $stability = "stable"
  if ($compilerStats.CV -gt 10.0 -and $compilerStats.CV -gt $jitStats.CV * 1.5) { $stability = "unstable" }
  elseif ($compilerStats.Tail -gt [math]::Max(1.5, $jitStats.Tail * 1.5)) { $stability = "tail" }
  if ($stability -ne "stable") { $attention++ }

  $speed = "same"
  if ($ratio -gt 1.25) { $speed = "slower" }
  elseif ($ratio -lt 0.8) { $speed = "faster" }

  $outliers = "lc {0} / jit {1}" -f $compilerStats.Outliers, $jitStats.Outliers
  Write-Host ("{0,-24} {1,9:N2}  {2,9:N2}  {3,8:N1}  {4,8:N1}  {5,7:N2}  {6,-8} {7,-9} {8}" -f
    $name, $compilerStats.Median, $jitStats.Median,
    $compilerStats.CV, $jitStats.CV, $ratio, $speed, $stability, $outliers)
  Write-Host ("    luacomp med/p95/p99/max {0:N2}/{1:N2}/{2:N2}/{3:N2} ms   stddev {4:N2}" -f
    $compilerStats.Median, $compilerStats.P95, $compilerStats.P99, $compilerStats.Max, $compilerStats.StdDev)
  Write-Host ("    LuaJIT  med/p95/p99/max {0:N2}/{1:N2}/{2:N2}/{3:N2} ms   stddev {4:N2}" -f
    $jitStats.Median, $jitStats.P95, $jitStats.P99, $jitStats.Max, $jitStats.StdDev)
}

Write-Host ("workloads with unstable variance or tails: {0}" -f $attention)
