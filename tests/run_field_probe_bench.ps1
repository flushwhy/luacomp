param(
  [string]$Luacomp = "",
  [string]$OutCsv = "",
  [int]$Runs = 7
)
# Script checks exit codes explicitly; native stderr (luacomp progress) must not terminate.
$ErrorActionPreference = "Continue"
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path $PSScriptRoot -Parent
if (-not $Luacomp) { $Luacomp = Join-Path $root "luacomp.exe" }
if (-not (Test-Path $Luacomp)) { throw "luacomp not found: $Luacomp" }
if (-not $OutCsv) { $OutCsv = Join-Path $env:TEMP "field_probe_long_matrix.csv" }
$tmp = Join-Path $env:TEMP "luacomp-field-probe-long"
New-Item -ItemType Directory -Force $tmp | Out-Null

$workloads = @()
foreach ($f in @(Get-ChildItem (Join-Path $root "tests\bench_field_probe\*.lua") | Sort-Object Name)) {
  $workloads += [pscustomobject]@{ Name=$f.BaseName; Path=$f.FullName; Lua="5.4" }
}

$modes = @("profile","on","off")
$rows = @()
foreach ($w in $workloads) {
  $hashes = @{}
  foreach ($mode in $modes) {
    $exe = Join-Path $tmp ("{0}__{1}.exe" -f $w.Name, $mode)
    $flags = @("build", $w.Path, "--field-probe", $mode, "-o", $exe)
    $buildSw = [System.Diagnostics.Stopwatch]::StartNew()
    & $Luacomp @flags *> (Join-Path $tmp ("{0}__{1}.build.txt" -f $w.Name,$mode))
    $buildExit = $LASTEXITCODE
    $buildSw.Stop()
    $runtimes = @()
    $sha = ""
    $runExit = -1
    if ($buildExit -eq 0) {
      # 1 unrecorded warmup
      $outW = Join-Path $tmp ("{0}__{1}.warm.out" -f $w.Name,$mode)
      $errW = Join-Path $tmp ("{0}__{1}.warm.err" -f $w.Name,$mode)
      cmd /c "`"$exe`" >`"$outW`" 2>`"$errW`"" | Out-Null
      $warmExit = $LASTEXITCODE
      for ($i=0; $i -lt $Runs; $i++) {
        $outF = Join-Path $tmp ("{0}__{1}.out" -f $w.Name,$mode)
        $errF = Join-Path $tmp ("{0}__{1}.err" -f $w.Name,$mode)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        cmd /c "`"$exe`" >`"$outF`" 2>`"$errF`"" | Out-Null
        $runExit = $LASTEXITCODE
        $sw.Stop()
        $runtimes += [double]$sw.Elapsed.TotalMilliseconds
        $ms = [System.IO.MemoryStream]::new()
        if (Test-Path $outF) { $b=[System.IO.File]::ReadAllBytes($outF); $ms.Write($b,0,$b.Length) }
        if (Test-Path $errF) { $b=[System.IO.File]::ReadAllBytes($errF); $ms.Write($b,0,$b.Length) }
        $sha = ([System.BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash($ms.ToArray()))).Replace("-","").ToLowerInvariant()
      }
      if ($runExit -ne 0 -and $warmExit -ne 0) { $runExit = $warmExit }
    }
    $hashes[$mode] = $sha
    $median=""; $min=""; $max=""; $q1=""; $q3=""; $iqr=""
    if ($runtimes.Count -gt 0) {
      $sorted = @($runtimes | Sort-Object)
      $n = $sorted.Count
      $median = [math]::Round($sorted[[int][math]::Floor($n/2)],3)
      $q1i = [int][math]::Floor(($n-1)*0.25); $q3i = [int][math]::Floor(($n-1)*0.75)
      $q1 = [math]::Round($sorted[$q1i],3)
      $q3 = [math]::Round($sorted[$q3i],3)
      $iqr = [math]::Round(($sorted[$q3i] - $sorted[$q1i]),3)
      $min = [math]::Round(($sorted | Measure-Object -Minimum).Minimum,3)
      $max = [math]::Round(($sorted | Measure-Object -Maximum).Maximum,3)
    }
    $rows += [pscustomobject]@{
      workload=$w.Name; lua=$w.Lua; mode=$mode; runs=$Runs; warmup=1;
      build_ms=[math]::Round($buildSw.Elapsed.TotalMilliseconds,3);
      build_exit=$buildExit; run_exit=$runExit;
      runtime_ms_median=$median; runtime_ms_q1=$q1; runtime_ms_q3=$q3; runtime_ms_iqr=$iqr;
      runtime_ms_min=$min; runtime_ms_max=$max;
      stdout_sha256=$sha
    }
  }
  $parity = ($hashes["profile"] -ne "" -and $hashes["profile"] -eq $hashes["on"] -and $hashes["profile"] -eq $hashes["off"])
  foreach ($r in $rows | Where-Object { $_.workload -eq $w.Name }) { Add-Member -InputObject $r -NotePropertyName parity_all_modes -NotePropertyValue $parity -Force }
  $status = if ($parity) { "PARITY" } else { "MISMATCH" }
  Write-Host "$status  $($w.Name)  profile=$($hashes['profile'])  on=$($hashes['on'])  off=$($hashes['off'])"
}
$rows | Export-Csv -NoTypeInformation -Encoding UTF8 $OutCsv
$bad = @($rows | Where-Object { -not $_.parity_all_modes } | Select-Object -ExpandProperty workload -Unique)
Write-Host ""
Write-Host "CSV: $OutCsv"
Write-Host ("workloads={0} rows={1} mismatches={2}" -f $workloads.Count, $rows.Count, $bad.Count)
if ($bad.Count -gt 0) { Write-Host "MISMATCHES: $($bad -join ', ')"; exit 1 }
exit 0
