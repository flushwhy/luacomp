# Check emitted LLVM IR structurally instead of relying on a text-level cleanup
# pass: every function variant may be defined at most once, and the specialized
# side entries must still be present when expected.
param([string]$Luacomp = "")

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($Luacomp) { $Luacomp }
           elseif ($env:LUACOMP) { $env:LUACOMP }
           else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }

$files = @(Get-ChildItem (Join-Path $PSScriptRoot "programs\*.lua"))
$files += @(Get-ChildItem (Join-Path $PSScriptRoot "programs51\*.lua"))
$files += @(Get-ChildItem (Join-Path $PSScriptRoot "bench\*.lua"))

$failures = 0
foreach ($file in $files) {
  $flags = if ($file.DirectoryName -like "*programs51") { @("--lua", "5.1") } else { @() }
  $ir = @(& $luacomp emit-ir $file.FullName @flags)
  if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL  $($file.BaseName) (emit IR)"
    $failures++
    continue
  }

  $counts = @{}
  foreach ($line in $ir) {
    if ($line -match '^define\b' -and $line -match '@[A-Za-z0-9_.]+') {
      $symbol = $Matches[0]
      if ($counts.ContainsKey($symbol)) { $counts[$symbol]++ }
      else { $counts[$symbol] = 1 }
    }
  }

  $duplicates = @($counts.GetEnumerator() | Where-Object { $_.Value -gt 1 } | ForEach-Object { "$($_.Key)x$($_.Value)" })
  if ($duplicates.Count -gt 0) {
    Write-Host "FAIL  $($file.BaseName) duplicate defines: $($duplicates -join ', ')"
    $failures++
  }

  if ($file.BaseName -eq "duplicate_fid" -or $file.BaseName -eq "duplicate_fid51") {
    $fast = @($counts.Keys | Where-Object { $_ -match '^@fc\d+$' })
    $plain = @($counts.Keys | Where-Object { $_ -match '^@f\d+$' })
    if ($fast.Count -lt 1 -or $plain.Count -lt 1) {
      Write-Host "FAIL  $($file.BaseName) missing fast or ordinary function"
      $failures++
    }
  }
  if ($file.BaseName -eq "callable_side_entries" -or $file.BaseName -eq "callable_side_entries51") {
    if (-not @($counts.Keys | Where-Object { $_ -match '^@fd\d+$' })) {
      Write-Host "FAIL  $($file.BaseName) missing typed side entry"
      $failures++
    }
  }
  if ($file.BaseName -eq "sort_comparator_fastpath" -or $file.BaseName -eq "sort_comparator_fastpath51") {
    if (-not @($counts.Keys | Where-Object { $_ -match '^@fc\d+$' })) {
      Write-Host "FAIL  $($file.BaseName) missing comparator side entry"
      $failures++
    }
  }

  if ($file.BaseName -eq "field_key_fallback" -or $file.BaseName -eq "field_key_fallback51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i32 @memcmp') {
      Write-Host "FAIL  $($file.BaseName) missing inline string comparison"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_index') {
      Write-Host "FAIL  $($file.BaseName) missing canonical index fallback"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_setindex') {
      Write-Host "FAIL  $($file.BaseName) missing canonical setindex fallback"
      $failures++
    }
  }

  if ($file.BaseName -eq "len_expr_fastpath" -or $file.BaseName -eq "len_expr_fastpath51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i64 @lr_len_i') {
      Write-Host "FAIL  $($file.BaseName) missing raw #table fast path"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_len') {
      Write-Host "FAIL  $($file.BaseName) missing canonical # fallback"
      $failures++
    }
  }

  if ($file.BaseName -eq "trailing_single_call" -or $file.BaseName -eq "trailing_single_call51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call (i64|double) @fd[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing typed side trailing call"
      $failures++
    }
    if ($irText -notmatch 'call i32 @fv[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity outer call"
      $failures++
    }
    if ($irText -notmatch 'call i32 @lr_call_ext') {
      Write-Host "FAIL  $($file.BaseName) missing canonical multi-return fallback"
      $failures++
    }
  }

  if ($file.BaseName -eq "trailing_call") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i32 @fv[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity outer call"
      $failures++
    }
    if ($irText -notmatch 'call (i64|double) @f[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing typed trailing call"
      $failures++
    }
    if ($irText -match 'call i32 @lr_call_ext') {
      Write-Host "FAIL  $($file.BaseName) still uses lr_call_ext for a single result"
      $failures++
    }
  }

  if ($file.BaseName -eq "value_call_registry" -or $file.BaseName -eq "value_call_registry51" -or $file.BaseName -eq "dynamic_call_registry") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'define internal i32 @fx[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity call adapter"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_register_call') {
      Write-Host "FAIL  $($file.BaseName) missing call adapter registration"
      $failures++
    }
    if ($irText -notmatch 'call i32 @fv[0-9]+\(ptr %self') {
      Write-Host "FAIL  $($file.BaseName) adapter does not call a fixed-arity entry"
      $failures++
    }
    if ($irText -notmatch 'define internal i32 @fv[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity value entry"
      $failures++
    }
    if ($irText -notmatch 'call i32 @lr_call') {
      Write-Host "FAIL  $($file.BaseName) missing canonical value call"
      $failures++
    }
  }

  if ($file.BaseName -eq "static_value_call" -or $file.BaseName -eq "static_value_call51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i32 @fv[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity value call"
      $failures++
    }
    if ($irText -notmatch 'define internal i32 @fv[0-9]+\(') {
      Write-Host "FAIL  $($file.BaseName) missing fixed-arity value entry"
      $failures++
    }
    if ($irText -notmatch 'call i32 @lr_call') {
      Write-Host "FAIL  $($file.BaseName) missing canonical value call"
      $failures++
    }
  }

  if ($file.BaseName -eq "ipairs_fastpath" -or $file.BaseName -eq "ipairs_fastpath51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i32 @lr_ipairs_fast') {
      Write-Host "FAIL  $($file.BaseName) missing ipairs shape guard"
      $failures++
    }
    if ($irText -notmatch 'call ptr @table_getint') {
      Write-Host "FAIL  $($file.BaseName) missing raw ipairs element read"
      $failures++
    }
    if ($irText -notmatch 'call i32 @lr_forin') {
      Write-Host "FAIL  $($file.BaseName) missing canonical ipairs fallback"
      $failures++
    }
    if ($file.BaseName -eq "ipairs_fastpath51" -and $irText -notmatch 'sitofp i64') {
      Write-Host "FAIL  $($file.BaseName) missing Lua 5.1 float keys"
      $failures++
    }
  }

  if ($file.BaseName -eq "field_rmw_fastpath" -or $file.BaseName -eq "field_rmw_fastpath51") {
    $irText = $ir -join "`n"
    if ($irText -notmatch 'call i32 @memcmp') {
      Write-Host "FAIL  $($file.BaseName) missing fused field probe"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_index') {
      Write-Host "FAIL  $($file.BaseName) missing canonical index fallback"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_setindex') {
      Write-Host "FAIL  $($file.BaseName) missing canonical setindex fallback"
      $failures++
    }
  }

  if ($file.BaseName -eq "field_call_scalars" -or $file.BaseName -eq "field_call_scalars51") {
    $irText = $ir -join "`n"
    $directScalarStore = 'getelementptr inbounds %V, ptr %a\d+, i64 \d+\r?\n' +
      '\s+%t\d+ = getelementptr inbounds %V, ptr %t\d+, i32 0, i32 0\r?\n' +
      '\s+store i64 [23], ptr %t\d+'
    if (-not [regex]::IsMatch($irText, $directScalarStore)) {
      Write-Host "FAIL  $($file.BaseName) missing scalar field-call argument stores"
      $failures++
    }
    if ($irText -notmatch 'call i32 @lr_call_ext') {
      Write-Host "FAIL  $($file.BaseName) missing multi-return fallback"
      $failures++
    }
    if ($irText -notmatch 'call void @lr_index') {
      Write-Host "FAIL  $($file.BaseName) missing canonical index fallback"
      $failures++
    }
  }
}

if ($failures -eq 0) { Write-Host "all emitted IR has unique function definitions" }
else { Write-Host "$failures IR definition check(s) failed" }
exit $(if ($failures -eq 0) { 0 } else { 1 })
