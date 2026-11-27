# Builds every example into examples/bin. Works from any folder.
$examples = $PSScriptRoot
$root = Split-Path $examples -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 at the repo root first."; exit 1 }
$out = Join-Path $examples "bin"
New-Item -ItemType Directory -Force $out | Out-Null
$failed = 0
foreach ($dir in Get-ChildItem $examples -Directory) {
  $main = Join-Path $dir.FullName "main.lua"
  if (-not (Test-Path $main)) { continue }
  Write-Host "building $($dir.Name)"
  & $luacomp build $main -o (Join-Path $out $dir.Name)
  if ($LASTEXITCODE -ne 0) { Write-Host "FAILED  $($dir.Name)"; $failed = 1; break }
}
if ($failed -eq 0) { Write-Host "examples built into $out" }
exit $failed
