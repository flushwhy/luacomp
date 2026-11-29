# Windows leak regression harness for luacomp. Works from any folder.
# This catches gross or regressed leaks. It cannot prove zero leaks.
param(
  [int] $Repeat = 3,
  [int] $Warmup = 1,
  [ValidateSet('O0', 'O1', 'O2', 'O3')]
  [string] $Optimization = 'O0',
  [ValidateSet('5.4', '5.1')]
  [string] $Lua = '5.4',
  [int] $GrowthKiB = 1024,
  [int] $MonotonicKiB = 512,
  [int] $NoiseKiB = 64,
  [int] $SlopeBytesPerSecond = 1048576,
  [int] $SlopeTotalBytes = 33554432,
  [int] $SlopeBaselineBytes = 16777216,
  [int] $SlopeWarmupSamples = 2,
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

function Get-NormalizedOutput([string[]]$lines) {
  $kept = @($lines | ForEach-Object {
    $text = $_.ToString() -replace "`r$", ''
    $text -replace 'kb=\d+', 'kb=<n>'
  } | Where-Object { $_.Trim().Length -gt 0 })
  return ($kept -join "`n")
}

function Test-MonotonicGrowth([int[]]$values, [int]$noise_kib, [int]$limit_kib) {
  if ($values.Count -lt 3) { return $false }
  for ($index = 1; $index -lt $values.Count; $index++) {
    if (($values[$index] - $values[$index - 1]) -le $noise_kib) { return $false }
  }
  $total = $values[$values.Count - 1] - $values[0]
  return ($total -gt $limit_kib)
}

function Get-SampleSlope([object[]]$samples, [string]$property_name) {
  $count = $samples.Count
  if ($count -lt 6) { return 0.0 }

  $mean_time = 0.0
  $mean_value = 0.0
  foreach ($sample in $samples) {
    $mean_time += [double]$sample.TimeSeconds
    $mean_value += [double]$sample.$property_name
  }
  $mean_time /= $count
  $mean_value /= $count

  $numerator = 0.0
  $denominator = 0.0
  foreach ($sample in $samples) {
    $time_delta = [double]$sample.TimeSeconds - $mean_time
    $value_delta = [double]$sample.$property_name - $mean_value
    $numerator += $time_delta * $value_delta
    $denominator += $time_delta * $time_delta
  }
  if ($denominator -le 0) { return 0.0 }
  return $numerator / $denominator
}

function Get-LowerEnvelopeRise([object[]]$samples, [string]$property_name) {
  $count = $samples.Count
  if ($count -lt 9) { return 0.0 }

  $third = [int]($count / 3)
  $last_start = $count - $third
  $first_min = [double]::PositiveInfinity
  $last_min = [double]::PositiveInfinity

  for ($index = 0; $index -lt $count; $index++) {
    $value = [double]$samples[$index].$property_name
    if ($index -lt $third -and $value -lt $first_min) { $first_min = $value }
    if ($index -ge $last_start -and $value -lt $last_min) { $last_min = $value }
  }
  return $last_min - $first_min
}

function Invoke-MeasuredProgram([string]$executable_path) {
  $start_info = New-Object Diagnostics.ProcessStartInfo
  $start_info.FileName = $executable_path
  $start_info.UseShellExecute = $false
  $start_info.RedirectStandardOutput = $true
  $start_info.RedirectStandardError = $true
  $start_info.CreateNoWindow = $true

  $program = New-Object Diagnostics.Process
  $program.StartInfo = $start_info
  $samples = New-Object 'System.Collections.Generic.List[object]'
  $watch = [Diagnostics.Stopwatch]::StartNew()
  $stdout = ''
  $stderr = ''
  $exit_code = -1

  try {
    $null = $program.Start()
    $stdout_task = $program.StandardOutput.ReadToEndAsync()
    $stderr_task = $program.StandardError.ReadToEndAsync()

    while (-not $program.HasExited) {
      Start-Sleep -Milliseconds 40
      try {
        $program.Refresh()
        if ($program.HasExited) { break }
        $samples.Add([pscustomobject]@{
          TimeSeconds = $watch.Elapsed.TotalSeconds
          PrivateBytes = [double]$program.PrivateMemorySize64
          WorkingSet = [double]$program.WorkingSet64
        })
      } catch {
        break
      }
    }

    $program.WaitForExit()
    $stdout = $stdout_task.GetAwaiter().GetResult()
    $stderr = $stderr_task.GetAwaiter().GetResult()
    $exit_code = $program.ExitCode
  } finally {
    if ($program -and -not $program.HasExited) {
      try { $program.Kill() } catch { }
    }
    $program.Dispose()
  }

  return [pscustomobject]@{
    ExitCode = $exit_code
    Stdout = $stdout
    Stderr = $stderr
    Samples = $samples.ToArray()
  }
}

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($env:LUACOMP) { $env:LUACOMP } else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) {
  if ($NoBuild) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }
  & (Join-Path $root "build.ps1")
  if ($LASTEXITCODE -ne 0) { exit 1 }
}

Import-VsEnvironment

# Use a private build cache so a stale sanitized runtime cannot skew results.
$env:CC = 'clang'
$env:LUACOMP_SANITIZE = 'none'
$env:LUACOMP_ASAN = '0'
$env:LUACOMP_UBSAN = '0'
$env:LUACOMP_CACHE = Join-Path $env:TEMP "luacomp-leak-cache"
$env:LUACOMP_NO_CACHE = '1'
Remove-Item Env:ASAN_OPTIONS -ErrorAction SilentlyContinue
Remove-Item Env:UBSAN_OPTIONS -ErrorAction SilentlyContinue

$source_dir = Join-Path $PSScriptRoot "leak"
$out_dir = Join-Path $env:TEMP "luacomp-leak-tests"
Remove-Item -Recurse -Force $out_dir -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $out_dir | Out-Null

Write-Host "Leak regression check: gross leaks only, not a proof of zero leaks."
Write-Host "Windows LeakSanitizer is unsupported; use tests/leak.sh on Linux."
Write-Host ("Thresholds: retained {0} KiB, monotonic {1} KiB, noise {2} KiB" -f
  $GrowthKiB, $MonotonicKiB, $NoiseKiB)
Write-Host ("Private slope {0} KiB/s, net {1} MiB, envelope {2} MiB; Lua {3}, {4}" -f
  [int]($SlopeBytesPerSecond / 1024), [int]($SlopeTotalBytes / 1048576),
  [int]($SlopeBaselineBytes / 1048576), $Lua, $Optimization)

$pass = 0
$fail = 0
$sources = @(Get-ChildItem (Join-Path $source_dir "*.lua") | Sort-Object Name)

foreach ($source in $sources) {
  $name = $source.BaseName
  $expected_file = $source.FullName -replace '\.lua$', '.expected'
  if (-not (Test-Path $expected_file)) {
    Write-Host "FAIL  $name has no .expected file"
    $fail++
    continue
  }

  $exe = Join-Path $out_dir "$name.exe"
  $build_args = @('build', $source.FullName, '-o', $exe, "-$Optimization", '--plain')
  if ($Lua -eq '5.1') { $build_args += @('--lua', '5.1') }
  $build_output = @(& $luacomp @build_args 2>&1)
  if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL  $name (build)"
    $build_output | ForEach-Object { Write-Host $_ }
    $fail++
    continue
  }

  Write-Host "program $name"
  $warm_bad = $false
  for ($index = 1; $index -le $Warmup; $index++) {
    & $exe | Out-Null
    if ($LASTEXITCODE -ne 0) { $warm_bad = $true }
  }
  if ($warm_bad) {
    Write-Host "FAIL  $name (warm-up exit $LASTEXITCODE)"
    $fail++
    continue
  }

  $expected = Get-NormalizedOutput (Get-Content $expected_file)

  for ($run = 1; $run -le $Repeat; $run++) {
    $result = Invoke-MeasuredProgram $exe
    $stdout_lines = @($result.Stdout -split "`r?`n")
    $actual = Get-NormalizedOutput $stdout_lines
    $reasons = New-Object 'System.Collections.Generic.List[string]'

    if ($result.ExitCode -ne 0) { $reasons.Add("exit $($result.ExitCode)") }
    if ($result.Stderr.Trim()) { $reasons.Add("stderr: $($result.Stderr.Trim())") }
    if ($actual -ne $expected) { $reasons.Add('output mismatch') }

    $checkpoints = @()
    $pattern = '(?m)^CHECKPOINT\s+(\S+)\s+(\S+)\s+kb=(\d+)\s*$'
    foreach ($found in [regex]::Matches($result.Stdout, $pattern)) {
      if ($found.Groups[1].Value -ne $name) { $reasons.Add('checkpoint name mismatch') }
      $checkpoints += [pscustomobject]@{
        Label = $found.Groups[2].Value
        UsedKiB = [int]$found.Groups[3].Value
      }
    }

    $retained = 0
    $private_slope = 0.0
    $working_slope = 0.0
    $private_growth = 0.0
    $envelope_rise = 0.0

    if ($checkpoints.Count -lt 3) {
      $reasons.Add('too few checkpoints')
    } else {
      $values = @($checkpoints | ForEach-Object { $_.UsedKiB })
      $baseline_entry = $checkpoints |
        Where-Object { $_.Label -eq 'warmup' } |
        Select-Object -First 1
      $last_entry = $checkpoints |
        Where-Object { $_.Label -eq 'final' } |
        Select-Object -Last 1
      $baseline = $baseline_entry.UsedKiB
      $last = $last_entry.UsedKiB
      if ($null -eq $baseline -or $null -eq $last) {
        $reasons.Add('missing warmup or final checkpoint')
      } else {
        $retained = $last - $baseline
        if ($retained -gt $GrowthKiB) { $reasons.Add("retained +$retained KiB") }
        if (Test-MonotonicGrowth $values $NoiseKiB $MonotonicKiB) {
          $reasons.Add("monotonic +$retained KiB")
        }
      }

      $window = @($result.Samples | Select-Object -Skip $SlopeWarmupSamples)
      if ($window.Count -lt 6) {
        $reasons.Add('too few memory samples')
      } else {
        $private_slope = Get-SampleSlope $window 'PrivateBytes'
        $working_slope = Get-SampleSlope $window 'WorkingSet'
        $private_growth = $window[-1].PrivateBytes - $window[0].PrivateBytes
        $envelope_rise = Get-LowerEnvelopeRise $window 'PrivateBytes'

        # CRT heaps commit and decommit during churn. A rising lower envelope
        # plus a large net rise is needed before private bytes count as a leak.
        if ($private_slope -gt $SlopeBytesPerSecond -and
            $private_growth -gt $SlopeTotalBytes -and
            $envelope_rise -gt $SlopeBaselineBytes) {
          $reasons.Add("private slope $([int]($private_slope / 1024)) KiB/s, " +
            "net $([int]($private_growth / 1048576)) MiB, " +
            "envelope $([int]($envelope_rise / 1048576)) MiB")
        }
      }
    }

    $summary = (("retained {0} KiB, private {1:N0} KiB/s, envelope {2:N0} MiB, " +
      "working {3:N0} KiB/s, {4} samples") -f
      $retained, ($private_slope / 1024), ($envelope_rise / 1048576),
      ($working_slope / 1024), $result.Samples.Count)

    if ($reasons.Count -eq 0) {
      Write-Host ("ok    {0} run {1}/{2}: {3}" -f $name, $run, $Repeat, $summary)
      $pass++
    } else {
      Write-Host ("FAIL  {0} run {1}/{2}: {3}" -f $name, $run, $Repeat, $summary)
      $reasons | ForEach-Object { Write-Host "      $_" }
      $actual -split "`n" | ForEach-Object { Write-Host "      out: $_" }
      $fail++
    }
  }
}

Write-Host "$pass passed, $fail failed"
if ($fail -gt 0) { exit 1 }
