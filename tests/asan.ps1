# Opt-in sanitizer test runner for the luacomp runtime. Works from any folder.
param(
  [ValidateSet('address', 'undefined', 'address,undefined')]
  [string] $Sanitizer = 'address',
  [ValidateSet('O0', 'O1', 'O2', 'O3')]
  [string] $Optimization = 'O0',
  [switch] $SkipLove,
  [switch] $NoBuild
)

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

$root = Split-Path $PSScriptRoot -Parent
$luacomp = Join-Path $root "luacomp.exe"
if (-not (Test-Path $luacomp)) {
  if ($NoBuild) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }
  & (Join-Path $root "build.ps1")
  if ($LASTEXITCODE -ne 0) { exit 1 }
}

Import-VsEnvironment

# Keep sanitizer builds isolated from normal builds and from the user's cache.
$env:CC = 'clang'
$env:LUACOMP_SANITIZE = $Sanitizer
$env:LUACOMP_ASAN = '0'
$env:LUACOMP_UBSAN = '0'
$env:LUACOMP_CACHE = Join-Path $env:TEMP "luacomp-asan-cache"
$env:LUACOMP_NO_CACHE = '1'
Remove-Item Env:ASAN_OPTIONS -ErrorAction SilentlyContinue
Remove-Item Env:UBSAN_OPTIONS -ErrorAction SilentlyContinue

$srcDir = Join-Path $PSScriptRoot "asan"
$outDir = Join-Path $env:TEMP "luacomp-asan-tests"
Remove-Item -Recurse -Force $outDir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $outDir | Out-Null

Write-Host "Sanitizer: $Sanitizer (opt: $Optimization)"
Write-Host "Note: LeakSanitizer is unavailable on Windows ASan; see docs/MEMORY_TESTING.md for Linux leak checks."

$pass = 0
$fail = 0
$files = @(Get-ChildItem (Join-Path $srcDir "*.lua") | Sort-Object Name)
foreach ($f in $files) {
  if ($SkipLove -and $f.BaseName -eq 'love_headless') { continue }
  $exe = Join-Path $outDir "$($f.BaseName).exe"
  $buildOutput = @(& $luacomp build $f.FullName -o $exe "-$Optimization" --plain 2>&1)
  if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL  $($f.BaseName) (build)"
    $buildOutput | ForEach-Object { Write-Host $_ }
    $fail++
    continue
  }

  if ($f.BaseName -eq 'love_headless') { $env:LOVE_FRAMES = '3' }
  $raw = @(& $exe 2>&1)
  $code = $LASTEXITCODE
  Remove-Item Env:LOVE_FRAMES -ErrorAction SilentlyContinue

  # This Windows ASan build emits a harmless interceptor warning in some UCRT calls.
  $lines = @($raw | ForEach-Object { $_.ToString() } | Where-Object { $_ -notmatch 'interception_win: unhandled instruction' })
  $findings = @($lines | Where-Object {
    $_ -match 'ERROR: AddressSanitizer|SUMMARY: AddressSanitizer|runtime error:|SUMMARY: UndefinedBehaviorSanitizer'
  })
  $actual = ($lines -join "`n").TrimEnd()
  $expected = ((Get-Content ($f.FullName -replace '\.lua$', '.expected')) -join "`n").TrimEnd()

  if ($code -eq 0 -and $actual -eq $expected -and $findings.Count -eq 0) {
    Write-Host "ok    $($f.BaseName)"
    $pass++
  } else {
    Write-Host "FAIL  $($f.BaseName) (exit $code)"
    $lines | ForEach-Object { Write-Host $_ }
    if ($findings.Count -gt 0) { Write-Host "sanitizer findings:"; $findings | ForEach-Object { Write-Host $_ } }
    $fail++
  }
}

Write-Host "$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
