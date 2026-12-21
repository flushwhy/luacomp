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
  # Capture streams separately: merging via 2>&1 can reorder stderr before
  # stdout (seen on gc_order). Concatenate stdout, then stderr.
  $outF = "$exe.out"; $errF = "$exe.err"
  cmd /c "`"$exe`" >`"$outF`" 2>`"$errF`""
  $actual = (@(Get-Content $outF -ErrorAction SilentlyContinue) + @(Get-Content $errF -ErrorAction SilentlyContinue)) -join "`n"
  $expected = (Get-Content ($f.FullName -replace '\.lua$', '.expected')) -join "`n"
  if ($actual.TrimEnd() -eq $expected.TrimEnd()) { Write-Host "ok    $name"; $pass++ }
  else {
    Write-Host "FAIL  $name"
    Write-Host "--- expected ---`n$expected`n--- actual ---`n$actual"
    $fail++
  }
}

# Native plugin regression. A C plugin registers a module that the Lua
# program calls; exercises --plugin compile, link, and cache keys.
$plugDir = Join-Path $root "tests\plugin"
if (Test-Path (Join-Path $plugDir "myplug.c")) {
  $exe = Join-Path $tmp "plugin.exe"
  & $luacomp build (Join-Path $plugDir "main.lua") --plugin (Join-Path $plugDir "myplug.c") -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  plugin (compile)"; $fail++ }
  else {
    $actual = (& $exe 2>&1) -join "`n"
    $expected = (Get-Content (Join-Path $plugDir "main.lua.expected")) -join "`n"
    if ($actual.TrimEnd() -eq $expected.TrimEnd()) { Write-Host "ok    plugin"; $pass++ }
    else { Write-Host "FAIL  plugin"; $actual | ForEach-Object { Write-Host $_ }; $fail++ }
  }

  # LuaLS stub generation for plugins: output must start with ---@meta and
  # declare the registered module functions.
  $stubs = Join-Path $tmp "stubs"
  & $luacomp plugin-stubs --plugin (Join-Path $plugDir "myplug.c") -o $stubs
  $stubFile = Join-Path $stubs "myplug.lua"
  $stubText = if (Test-Path $stubFile) { Get-Content $stubFile -Raw } else { "" }
  if ($stubText.StartsWith("---@meta") -and $stubText -match 'function testplug\.add\(x, y\) end' -and $stubText -match 'function testplug\.bump\(\) end') {
    Write-Host "ok    plugin-stubs"; $pass++
  } else { Write-Host "FAIL  plugin-stubs"; $fail++ }

  # Multiple --plugin flags, the audio hook macro, and a prebuilt object.
  $cc = if ($env:CC) { $env:CC } else { "clang" }
  $prebuilt = Join-Path $tmp "prebuilt.o"
  & $cc -c (Join-Path $plugDir "prebuilt.c") -o $prebuilt -I (Join-Path $root "runtime")
  $multiExe = Join-Path $tmp "multi.exe"
  & $luacomp build (Join-Path $plugDir "multi.lua") --plugin (Join-Path $plugDir "myplug.c") --plugin (Join-Path $plugDir "second.c") --plugin $prebuilt -o $multiExe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  plugin-multi (compile)"; $fail++ }
  else {
    $actual = (& $multiExe 2>&1) -join "`n"
    $expected = (Get-Content (Join-Path $plugDir "multi.lua.expected")) -join "`n"
    if ($actual.TrimEnd() -eq $expected.TrimEnd()) { Write-Host "ok    plugin-multi"; $pass++ }
    else { Write-Host "FAIL  plugin-multi"; $actual | ForEach-Object { Write-Host $_ }; $fail++ }
  }

  # Cache invalidation: editing a plugin .c file must change the program.
  $mutated = Join-Path $tmp "myplug2.c"
  Copy-Item (Join-Path $plugDir "myplug.c") $mutated -Force
  $cacheExe = Join-Path $tmp "plugcache.exe"
  & $luacomp build (Join-Path $plugDir "main.lua") --plugin $mutated -o $cacheExe
  $first = (& $cacheExe 2>&1)[1]
  (Get-Content $mutated -Raw) -replace 'x \+ y', 'x + y + 1' | Set-Content $mutated -NoNewline
  & $luacomp build (Join-Path $plugDir "main.lua") --plugin $mutated -o $cacheExe
  $second = (& $cacheExe 2>&1)[1]
  if ("$first".Trim() -eq "5" -and "$second".Trim() -eq "6") { Write-Host "ok    plugin-cache"; $pass++ }
  else { Write-Host "FAIL  plugin-cache (got '$first' then '$second')"; $fail++ }
}

# goto/label compile-error regressions: invalid programs must fail with the
# documented message instead of emitting broken code.
$gotoBad = Join-Path $root "tests\goto_invalid"
if (Test-Path $gotoBad) {
  foreach ($f in Get-ChildItem (Join-Path $gotoBad "*.lua")) {
    $expected = (Get-Content ($f.FullName -replace '\.lua$', '.expected') -Raw).Trim()
    $out = (& $luacomp build $f.FullName -o (Join-Path $tmp "bad.exe") 2>&1 | Out-String) -replace '\s+', ' '
    if ($LASTEXITCODE -ne 0 -and $out.Contains($expected)) { Write-Host "ok    goto_invalid/$($f.BaseName)"; $pass++ }
    else { Write-Host "FAIL  goto_invalid/$($f.BaseName)"; $fail++ }
  }
}
# Canvas self-check. Offscreen RGBA rendering, alpha retention, drawable
# source, and release guards, run headless.
$canvasDir = Join-Path $root "tests\canvas"
if (Test-Path (Join-Path $canvasDir "main.lua")) {
  $exe = Join-Path $tmp "canvastest.exe"
  & $luacomp build (Join-Path $canvasDir "main.lua") -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  canvas (compile)"; $fail++ }
  else {
    $env:CANVAS_SELFTEST = "1"; $env:LOVE_FRAMES = "1"
    Push-Location $canvasDir
    try { $output = @(& $exe 2>&1); $code = $LASTEXITCODE } finally { Pop-Location }
    Remove-Item Env:CANVAS_SELFTEST, Env:LOVE_FRAMES -ErrorAction SilentlyContinue
    if ($code -eq 0 -and ($output -match 'CANVAS SELFTEST OK')) { Write-Host "ok    canvas selftest"; $pass++ }
    else { Write-Host "FAIL  canvas selftest (exit $code)"; $output | ForEach-Object { Write-Host $_ }; $fail++ }
  }
}

# MP3 decode and spatial-audio self-checks, run headless with raw dump checks.
$mp3Dir = Join-Path $root "tests\mp3"
if (Test-Path (Join-Path $mp3Dir "beep.mp3")) {
  $exe = Join-Path $tmp "mp3test.exe"
  & $luacomp build (Join-Path $mp3Dir "main.lua") -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  mp3 (compile)"; $fail++ }
  else {
    $dump = Join-Path $tmp "mp3.raw"
    Remove-Item $dump -ErrorAction SilentlyContinue
    $env:MP3_SELFTEST = "1"; $env:LOVE_FRAMES = "60"; $env:LOVE_AUDIO_DUMP = $dump
    Push-Location $mp3Dir
    try { $output = @(& $exe 2>&1); $code = $LASTEXITCODE } finally { Pop-Location }
    Remove-Item Env:MP3_SELFTEST, Env:LOVE_FRAMES, Env:LOVE_AUDIO_DUMP -ErrorAction SilentlyContinue
    $dumpOk = (Test-Path $dump) -and ((Get-Item $dump).Length -gt 10000)
    if ($code -eq 0 -and ($output -match 'MP3 SELFTEST OK') -and $dumpOk) { Write-Host "ok    mp3 selftest"; $pass++ }
    else { Write-Host "FAIL  mp3 selftest (exit $code, dump $dumpOk)"; $output | ForEach-Object { Write-Host $_ }; $fail++ }
  }
}

$spDir = Join-Path $root "tests\spatial"
if (Test-Path (Join-Path $spDir "main.lua")) {
  $exe = Join-Path $tmp "spatialtest.exe"
  & $luacomp build (Join-Path $spDir "main.lua") -o $exe
  if ($LASTEXITCODE -ne 0) { Write-Host "FAIL  spatial (compile)"; $fail++ }
  else {
    $dump = Join-Path $tmp "spatial.raw"
    Remove-Item $dump -ErrorAction SilentlyContinue
    $env:SPATIAL_SELFTEST = "1"; $env:LOVE_FRAMES = "90"; $env:LOVE_AUDIO_DUMP = $dump
    $output = @(& $exe 2>&1); $code = $LASTEXITCODE
    Remove-Item Env:SPATIAL_SELFTEST, Env:LOVE_FRAMES, Env:LOVE_AUDIO_DUMP -ErrorAction SilentlyContinue
    $analysis = if (Test-Path $dump) { python (Join-Path $spDir "check_dump.py") $dump 2>&1 } else { "no dump" }
    if ($code -eq 0 -and ($output -match 'SPATIAL SELFTEST OK') -and ($analysis -match 'checks ok')) { Write-Host "ok    spatial selftest"; $pass++ }
    else { Write-Host "FAIL  spatial selftest (exit $code)"; $output | ForEach-Object { Write-Host $_ }; $analysis | ForEach-Object { Write-Host $_ }; $fail++ }
  }
}

# Spaceforge asset regression. The build script must stage PNGs under
# examples/bin/assets/spaceforge, and the loader must find them when the
# executable is started from examples/bin or from the repository root.
$exampleBin = Join-Path $root "examples\bin"
$stagedAssets = Join-Path (Join-Path $exampleBin "assets") "spaceforge"
Remove-Item -Recurse -Force $stagedAssets -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force (Join-Path (Join-Path $exampleBin "spaceforge") "assets") -ErrorAction SilentlyContinue
& (Join-Path $root "examples\build.ps1")
$examplesBuilt = $LASTEXITCODE -eq 0
if (-not $examplesBuilt) {
  Write-Host "FAIL  examples build"
  $fail++
} elseif (-not (Test-Path (Join-Path $stagedAssets "backdrop.png"))) {
  Write-Host "FAIL  spaceforge asset staging"
  $fail++
} else {
  $exe = Join-Path $exampleBin "spaceforge.exe"
  foreach ($where in @(@("examples/bin", $exampleBin), @("repo root", $root))) {
    Remove-Item Env:LOVE_INPUT, Env:LOVE_SHOT, Env:LOVE_SHOT_AT, Env:LOVE_HEADLESS -ErrorAction SilentlyContinue
    $env:LOVE_FRAMES = "3"
    Push-Location $where[1]
    try { $output = @(& $exe 2>&1); $code = $LASTEXITCODE }
    finally { Pop-Location }
    Remove-Item Env:LOVE_FRAMES -ErrorAction SilentlyContinue
    if ($code -eq 0 -and -not ($output -match 'Could not find')) {
      Write-Host "ok    spaceforge assets from $($where[0])"
      $pass++
    } else {
      Write-Host "FAIL  spaceforge assets from $($where[0]) (exit $code)"
      $output | ForEach-Object { Write-Host $_ }
      $fail++
    }
  }
}

# Last Block self-check. Covers the seeded town, zombie waves, pickups,
# collision bounds, and restart memory stability in the compiled example.
if ($examplesBuilt) {
  $bulletExe = Join-Path $exampleBin "bullethell.exe"
  if (-not (Test-Path $bulletExe)) { $bulletExe = Join-Path $exampleBin "bullethell" }
  if (-not (Test-Path $bulletExe)) {
    Write-Host "FAIL  bullethell example missing"
    $fail++
  } else {
    $env:BULLETHELL_SELFTEST = "1"
    $env:LOVE_FRAMES = "1"
    Push-Location $exampleBin
    try { $output = @(& $bulletExe 2>&1); $code = $LASTEXITCODE }
    finally { Pop-Location }
    Remove-Item Env:BULLETHELL_SELFTEST, Env:LOVE_FRAMES -ErrorAction SilentlyContinue
    if ($code -eq 0 -and ($output -match 'SELFTEST OK')) {
      Write-Host "ok    last block selftest"
      $pass++
    } else {
      Write-Host "FAIL  last block selftest (exit $code)"
      $output | ForEach-Object { Write-Host $_ }
      $fail++
    }
  }
}

# Starforge self-check. Covers deterministic waves, forge crafting, sentry
# firing, high-wave bounds, and restart memory stability in the compiled example.
if ($examplesBuilt) {
  $starforgeExe = Join-Path $exampleBin "starforge.exe"
  if (-not (Test-Path $starforgeExe)) { $starforgeExe = Join-Path $exampleBin "starforge" }
  if (-not (Test-Path $starforgeExe)) {
    Write-Host "FAIL  starforge example missing"
    $fail++
  } else {
    $env:STARFORGE_SELFTEST = "1"
    $env:LOVE_FRAMES = "1"
    Push-Location $exampleBin
    try { $output = @(& $starforgeExe 2>&1); $code = $LASTEXITCODE }
    finally { Pop-Location }
    Remove-Item Env:STARFORGE_SELFTEST, Env:LOVE_FRAMES -ErrorAction SilentlyContinue
    if ($code -eq 0 -and ($output -match 'SELFTEST OK')) {
      Write-Host "ok    starforge selftest"
      $pass++
    } else {
      Write-Host "FAIL  starforge selftest (exit $code)"
      $output | ForEach-Object { Write-Host $_ }
      $fail++
    }
  }
}

# Powderline self-check. Covers identity-guarded swap-removal, signed replay
# aims, memoized save reads with one write, and deterministic affix replay.
if ($examplesBuilt) {
  $powderExe = Join-Path $exampleBin "powderline.exe"
  if (-not (Test-Path $powderExe)) { $powderExe = Join-Path $exampleBin "powderline" }
  if (-not (Test-Path $powderExe)) {
    Write-Host "FAIL  powderline example missing"
    $fail++
  } else {
    $env:POWDERLINE_SAVE_PATH = Join-Path $tmp "powderline.save"
    $env:LOVE_FRAMES = "1"
    Remove-Item $env:POWDERLINE_SAVE_PATH -ErrorAction SilentlyContinue
    $selftestOut = Join-Path $tmp "powderline-selftest.out"
    $selftestErr = Join-Path $tmp "powderline-selftest.err"
    Remove-Item $selftestOut, $selftestErr -ErrorAction SilentlyContinue
    # --gui hides the console, so wait for the process and capture redirected streams.
    $process = Start-Process -FilePath $powderExe -ArgumentList @("--selftest") `
      -WorkingDirectory $exampleBin -Wait -PassThru `
      -RedirectStandardOutput $selftestOut -RedirectStandardError $selftestErr
    $code = $process.ExitCode
    $output = @(Get-Content $selftestOut -ErrorAction SilentlyContinue) + @(Get-Content $selftestErr -ErrorAction SilentlyContinue)
    Remove-Item Env:POWDERLINE_SAVE_PATH, Env:LOVE_FRAMES -ErrorAction SilentlyContinue
    if ($code -eq 0 -and ($output -match 'SELFTEST OK')) {
      Write-Host "ok    powderline selftest"
      $pass++
    } else {
      Write-Host "FAIL  powderline selftest (exit $code)"
      $output | ForEach-Object { Write-Host $_ }
      $fail++
    }
  }
}

Write-Host "$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
