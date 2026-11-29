# Benchmark plain Lua programs with luacomp, stock Lua, and LuaJIT if available.
param([int]$Repeat = 3)

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }

function Find-Command([string[]]$names) {
  foreach ($name in $names) {
    $command = Get-Command $name -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
  }
  return $null
}

$lua = if ($env:LUA) { $env:LUA } else { Find-Command @("lua54", "lua5.4", "lua", "lua5.1") }
$luajit = if ($env:LUAJIT) { $env:LUAJIT } else { Find-Command @("luajit") }

$tempDirectory = Join-Path $env:TEMP "luacomp-bench"
New-Item -ItemType Directory -Force $tempDirectory | Out-Null
$failureCount = 0

function Median([double[]]$values) {
  $sortedTimes = @($values | Sort-Object)
  $middleIndex = [int][math]::Floor($sortedTimes.Count / 2)
  if ($sortedTimes.Count % 2 -eq 1) { return $sortedTimes[$middleIndex] }
  return ($sortedTimes[$middleIndex - 1] + $sortedTimes[$middleIndex]) / 2.0
}

function Run-Engine([string]$label, [string]$engineCommand, [string[]]$arguments, [string]$expected, [string]$file) {
  if (-not $engineCommand) { Write-Host ("  {0,-10} skipped" -f $label); return }
  $measuredTimes = @()
  $actualOutput = ""
  for ($sampleIndex = 0; $sampleIndex -lt $Repeat; $sampleIndex++) {
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    $actualOutput = (& $engineCommand @arguments 2>&1) -join "`n"
    $stopwatch.Stop()
    if ($LASTEXITCODE -ne 0) {
      Write-Host ("  {0,-10} runtime error" -f $label)
      $script:failureCount++
      return
    }
    $measuredTimes += $stopwatch.Elapsed.TotalMilliseconds
  }
  $outputsMatch = $actualOutput.TrimEnd() -eq $expected.TrimEnd()
  $medianMs = Median $measuredTimes
  Write-Host ("  {0,-10} {1,9:N1} ms  {2}" -f $label, $medianMs, $(if ($outputsMatch) { "ok" } else { "output mismatch: $actualOutput" }))
  if (-not $outputsMatch) { $script:failureCount++ }
}

foreach ($file in Get-ChildItem (Join-Path $PSScriptRoot "bench\*.lua")) {
  $programName = $file.BaseName
  $expectedFile = $file.FullName -replace '\.lua$', '.expected'
  if (-not (Test-Path $expectedFile)) { Write-Host "FAIL  $programName has no .expected file"; $failureCount++; continue }
  $expected = (Get-Content $expectedFile) -join "`n"
  $compiledProgram = Join-Path $tempDirectory "$programName.exe"

  # Build once; the timed runs below measure execution only.
  & $luacomp build $file.FullName -o $compiledProgram
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  $programName (compile)"; $failureCount++; continue }

  Write-Host $programName
  Run-Engine "luacomp" $compiledProgram @() $expected $file.FullName
  Run-Engine "lua" $lua @($file.FullName) $expected $file.FullName
  Run-Engine "luajit" $luajit @($file.FullName) $expected $file.FullName
}

if ($failureCount -gt 0) { exit 1 }
