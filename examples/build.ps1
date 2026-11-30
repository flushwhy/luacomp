# Builds the examples listed in build.conf into examples/bin. Works from any folder.
$examples = $PSScriptRoot
$root = Split-Path $examples -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 at the repo root first."; exit 1 }
$out = Join-Path $examples "bin"
New-Item -ItemType Directory -Force $out | Out-Null

# The config holds example names, global flags, and per-example flags.
$conf = Join-Path $examples "build.conf"
$targets = @()
$common = @()
$per = @{}
if (Test-Path $conf) {
  foreach ($line in Get-Content $conf) {
    $s = $line.Trim()
    if ($s.Length -eq 0 -or $s.StartsWith("#")) { continue }
    if ($s -match '^flags\s*=\s*(.*)$') {
      $common = @($matches[1] -split '\s+' | Where-Object { $_ -ne "" })
    } elseif ($s -match '^([A-Za-z0-9_-]+)\.flags\s*=\s*(.*)$') {
      $per[$matches[1]] = @($matches[2] -split '\s+' | Where-Object { $_ -ne "" })
    } else {
      $targets += $s
    }
  }
}
if ($targets.Count -eq 0) {
  foreach ($dir in Get-ChildItem $examples -Directory) {
    if (Test-Path (Join-Path $dir.FullName "main.lua")) { $targets += $dir.Name }
  }
}

$failed = 0
foreach ($name in $targets) {
  $main = Join-Path (Join-Path $examples $name) "main.lua"
  if (-not (Test-Path $main)) { Write-Host "SKIP    $name (no main.lua)"; continue }
  $extra = @()
  if ($per.ContainsKey($name)) { $extra = $per[$name] }
  $cmdArgs = @("build", $main, "-o", (Join-Path $out $name)) + $common + $extra
  Write-Host "building $name"
  & $luacomp @cmdArgs
  if ($LASTEXITCODE -ne 0) { Write-Host "FAILED  $name"; $failed = 1; break }

  # Stage runtime assets in a shared namespace. A per-executable directory
  # would collide with the extensionless Linux binary of the same name.
  $sourceAssets = Join-Path (Join-Path $examples $name) "assets"
  if (Test-Path $sourceAssets) {
    $targetAssets = Join-Path (Join-Path $out "assets") $name
    New-Item -ItemType Directory -Force $targetAssets | Out-Null
    Copy-Item -Recurse -Force (Join-Path $sourceAssets "*") $targetAssets
  }
}
if ($failed -eq 0) { Write-Host "examples built into $out" }
exit $failed
