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

Push-Location $PSScriptRoot
try {
  Import-VsEnvironment

  # opam installs dune into its switch, which is not necessarily on the
  # PATH of a fresh PowerShell process (such as a GitHub Actions step).
  # Prefer the active PATH, then fall back to the current opam switch.
  $dune = Get-Command dune -ErrorAction SilentlyContinue
  if ($dune) {
    & $dune.Source build
  } else {
    $opam = Get-Command opam -ErrorAction SilentlyContinue
    if (-not $opam) {
      Write-Error "dune was not found, and opam is not available. Install dune or run this script from an opam environment."
      exit 1
    }
    & $opam.Source exec -- dune build
  }

  if ($LASTEXITCODE -ne 0) {
    Write-Error "dune build failed with exit code $LASTEXITCODE."
    exit $LASTEXITCODE
  }

  $compiler = Join-Path $PSScriptRoot "_build\default\compiler\main.exe"
  if (-not (Test-Path $compiler)) {
    Write-Error "Build completed without producing $compiler."
    exit 1
  }

  Copy-Item $compiler (Join-Path $PSScriptRoot "luacomp.exe") -Force -ErrorAction Stop
  Write-Host "built luacomp.exe"
} finally {
  Pop-Location
}
