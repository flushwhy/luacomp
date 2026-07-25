# Windows test runner. Works from any folder.
$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }
$tmp = Join-Path $env:TEMP "luacomp-tests"
New-Item -ItemType Directory -Force $tmp | Out-Null
$pass = 0; $fail = 0
$files = @(Get-ChildItem (Join-Path $root "tests\programs\*.lua")) + @(Get-ChildItem (Join-Path $root "tests\programs51\*.lua"))
foreach ($f in $files) {
  $name = $f.BaseName
  $flags = if ($f.DirectoryName -like "*programs51") { @("--lua", "5.1") } else { @() }
  $exe = Join-Path $tmp "$name.exe"
  & $luacomp build $f.FullName @flags -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  $name (compile)"; $fail++; continue }
  $actual = (& $exe 2>&1) -join "`n"
  $expected = (Get-Content ($f.FullName -replace '\.lua$', '.expected')) -join "`n"
  if ($actual.TrimEnd() -eq $expected.TrimEnd()) { Write-Host "ok    $name"; $pass++ }
  else { Write-Host "FAIL  $name"; $fail++ }
}
Write-Host "$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
