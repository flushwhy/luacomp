# Build luacomp.exe. Works from any folder.
function Import-VsEnvironment {
  if ($env:LIB) { return }
  $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
  if (-not (Test-Path $vswhere)) { return }
  $vs = & $vswhere -latest -products * -property installationPath
  if (-not $vs) { return }
  $vcvars = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat"
  if (-not (Test-Path $vcvars)) { return }
  Write-Host "Loading Visual Studio build environment..."
  cmd /c "`"$vcvars`" >nul && set" | ForEach-Object {
    if ($_ -match '^(.*?)=(.*)$') { Set-Item -Path "env:$($matches[1])" -Value $matches[2] }
  }
}

Import-VsEnvironment
Push-Location $PSScriptRoot
dune build
if ($LASTEXITCODE -ne 0) { Pop-Location; exit 1 }
Copy-Item _build\default\compiler\main.exe luacomp.exe -Force
Pop-Location
Write-Host "built luacomp.exe"
