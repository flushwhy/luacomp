# Benchmark plain Lua programs with luacomp, stock Lua, and LuaJIT if available.
param([int]$Repeat = 3)

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }

function Find-Command([string[]]$names) {
  foreach ($name in $names) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
  }
  return $null
}

$lua = if ($env:LUA) { $env:LUA } else { Find-Command @("lua54", "lua5.4", "lua", "lua5.1") }
$luajit = if ($env:LUAJIT) { $env:LUAJIT } else { Find-Command @("luajit") }

$tmp = Join-Path $env:TEMP "luacomp-bench"
New-Item -ItemType Directory -Force $tmp | Out-Null
$failed = 0

function Median([double[]]$values) {
  $sorted = @($values | Sort-Object)
  $mid = [int][math]::Floor($sorted.Count / 2)
  if ($sorted.Count % 2 -eq 1) { return $sorted[$mid] }
  return ($sorted[$mid - 1] + $sorted[$mid]) / 2.0
}

function Run-Engine([string]$label, [string]$exe, [string[]]$arguments, [string]$expected, [string]$file) {
  if (-not $exe) { Write-Host ("  {0,-10} skipped" -f $label); return }
  $times = @()
  $actual = ""
  for ($i = 0; $i -lt $Repeat; $i++) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $actual = (& $exe @arguments 2>&1) -join "`n"
    $sw.Stop()
    if ($LASTEXITCODE -ne 0) {
      Write-Host ("  {0,-10} runtime error" -f $label)
      $script:failed++
      return
    }
    $times += $sw.Elapsed.TotalMilliseconds
  }
  $ok = $actual.TrimEnd() -eq $expected.TrimEnd()
  $ms = Median $times
  Write-Host ("  {0,-10} {1,9:N1} ms  {2}" -f $label, $ms, $(if ($ok) { "ok" } else { "output mismatch: $actual" }))
  if (-not $ok) { $script:failed++ }
}

foreach ($file in Get-ChildItem (Join-Path $PSScriptRoot "bench\*.lua")) {
  $name = $file.BaseName
  $expectedFile = $file.FullName -replace '\.lua$', '.expected'
  if (-not (Test-Path $expectedFile)) { Write-Host "FAIL  $name has no .expected file"; $failed++; continue }
  $expected = (Get-Content $expectedFile) -join "`n"
  $exe = Join-Path $tmp "$name.exe"

  & $luacomp build $file.FullName -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  $name (compile)"; $failed++; continue }

  Write-Host $name
  Run-Engine "luacomp" $exe @() $expected $file.FullName
  Run-Engine "lua" $lua @($file.FullName) $expected $file.FullName
  Run-Engine "luajit" $luajit @($file.FullName) $expected $file.FullName
}

if ($failed -gt 0) { exit 1 }
