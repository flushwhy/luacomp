# Standalone checks for the opt-in memory advisor. These use fixtures only;
# no sanitizer run, build, or compiler change is required.
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$entry = Join-Path $root 'tools/memory-advisor/memory-advisor.py'
$wrapper = Join-Path $root 'tools/memory-advisor/memory-advisor.ps1'
$fixtures = Join-Path $PSScriptRoot 'memory-advisor/fixtures'
$ir_dir = Join-Path $fixtures 'ir'
$evidence_dir = Join-Path $fixtures 'evidence'
$tmp = Join-Path $env:TEMP 'luacomp-memory-advisor-tests'
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force $tmp | Out-Null

$python = Get-Command python -ErrorAction SilentlyContinue
$launcher = $null
if (-not $python) { $launcher = Get-Command py -ErrorAction SilentlyContinue }
if (-not $python -and -not $launcher) { Write-Host 'Python 3 is required'; exit 1 }
$python_exe = if ($python) { $python.Source } else { $launcher.Source }
$python_prefix = @()
if (-not $python) { $python_prefix = @('-3') }

$failures = 0
function Check([bool]$Ok, [string]$Label) {
  if ($Ok) { Write-Host "ok    $Label" }
  else { Write-Host "FAIL  $Label"; $script:failures++ }
}

function Invoke-Advisor([string[]]$Arguments, [string]$Mode = 'rank') {
  $env:LUACOMP_MEMORY_ADVISOR = $Mode
  $output = & $python_exe @python_prefix $entry @Arguments 2>&1
  $exit_code = $LASTEXITCODE
  Remove-Item Env:\LUACOMP_MEMORY_ADVISOR -ErrorAction SilentlyContinue
  return [pscustomobject]@{ Code = $exit_code; Output = ($output -join "`n") }
}

function New-Evidence {
  param(
    [string]$Template,
    [string]$Workload,
    [string]$IrPath,
    [string]$SiteJson = 'null',
    [string]$Digest = ''
  )
  $raw = Get-Content (Join-Path $evidence_dir $Template) -Raw
  $actual_digest = if ($Digest) {
    $Digest
  } else {
    (Get-FileHash -Algorithm SHA256 $IrPath).Hash.ToLowerInvariant()
  }
  $stamp = (Get-Date).ToUniversalTime().ToString('o')
  $name = ($Template -replace '[^A-Za-z0-9]', '-') + '-' + $Workload + '.json'
  $destination = Join-Path $tmp $name
  $raw = $raw.Replace('__WORKLOAD__', $Workload)
  $raw = $raw.Replace('__IR_DIGEST__', $actual_digest)
  $raw = $raw.Replace('__GENERATED_AT__', $stamp)
  $raw = $raw.Replace('__SITE_JSON__', $SiteJson)
  Set-Content -Encoding ascii -Value $raw -Path $destination
  return $destination
}

function Read-Report([string]$Path) {
  return Get-Content $Path -Raw | ConvertFrom-Json
}

function Get-Check($Report, [string]$Name) {
  return @($Report.checks | Where-Object { $_.name -eq $Name } | Select-Object -First 1)
}

$clean_ir = Join-Path $ir_dir 'clean.ll'
$leaky_ir = Join-Path $ir_dir 'leaky.ll'
$malformed = Join-Path $tmp 'evidence-malformed.json'
Copy-Item (Join-Path $evidence_dir 'evidence-malformed.json') $malformed

# off is a complete no-op, including the wrapper and an unset environment.
$off_report = Join-Path $tmp 'off.json'
Remove-Item Env:\LUACOMP_MEMORY_ADVISOR -ErrorAction SilentlyContinue
$off_text = (& $wrapper analyze --ir $clean_ir --out $off_report 2>&1) -join "`n"
Check ($LASTEXITCODE -eq 0) 'off mode exits zero'
Check (-not (Test-Path $off_report)) 'off mode writes no report'
Check ($off_text.Trim().Length -eq 0) 'off mode produces no output'

$default_report = Join-Path $tmp 'default.json'
$default_text = (& $wrapper analyze --ir $clean_ir --out $default_report 2>&1) -join "`n"
Check ($LASTEXITCODE -eq 0) 'unset mode exits zero'
Check (-not (Test-Path $default_report)) 'unset mode defaults to off'
Check ($default_text.Trim().Length -eq 0) 'unset mode produces no output'

$luacomp = Join-Path $root 'luacomp.exe'
$source = Join-Path $fixtures 'source/default.lua'
if (Test-Path $luacomp) {
  try {
    Remove-Item Env:\LUACOMP_MEMORY_ADVISOR -ErrorAction SilentlyContinue
    $baseline_ir = (& $luacomp emit-ir $source 2>&1) -join "`n"
    $env:LUACOMP_MEMORY_ADVISOR = 'off'
    $off_ir = (& $luacomp emit-ir $source 2>&1) -join "`n"
    Remove-Item Env:\LUACOMP_MEMORY_ADVISOR -ErrorAction SilentlyContinue
    if ($baseline_ir.Trim().Length -eq 0) {
      Write-Host 'skip  emitted IR comparison (compiler output unavailable)'
    } else {
      Check ($baseline_ir -eq $off_ir) 'off mode leaves emitted IR unchanged'
    }
  } catch {
    Write-Host 'skip  emitted IR comparison (compiler unavailable during concurrent work)'
  }
} else {
  Write-Host 'skip  emitted IR comparison (luacomp.exe not built)'
}

# rank writes a schema-complete report and never gates CI.
$clean_evidence = New-Evidence 'evidence-clean.json.template' 'clean' $clean_ir
$leaky_evidence = New-Evidence 'evidence-clean.json.template' 'leaky' $leaky_ir
$rank_report = Join-Path $tmp 'rank.json'
$rank_result = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--ir', $leaky_ir, '--workload', 'leaky',
  '--evidence', $clean_evidence, '--evidence', $leaky_evidence,
  '--out', $rank_report
) -Mode 'rank'
Check ($rank_result.Code -eq 0) 'rank mode exits zero'
Check (Test-Path $rank_report) 'rank mode writes a report'

$report = Read-Report $rank_report
Check ($report.schema -eq 'luacomp.memory-advisor.report/v1') 'report has the v1 schema'
Check ($report.version -eq '1.0') 'report has a version'
Check ($report.mode -eq 'rank') 'report records the mode'
Check ($report.status -eq 'report_written') 'rank status is report-only'
Check ($report.model.learned -eq $false -and $report.model.kind -eq 'fixed-weight') 'model is labeled fixed-weight'
Check ($report.digests.features -match '^[0-9a-f]{64}$') 'report has a feature digest'
$digest_names = @($report.digests.ir.PSObject.Properties.Name)
Check ($digest_names -contains 'clean' -and $digest_names -contains 'leaky') 'report has per-workload IR digests'
Check (@($report.sites).Count -ge 2) 'report has ranked sites'
Check (@($report.follow_ups).Count -ge 1) 'report chooses a deterministic follow-up'

$sites_ok = $true
foreach ($site in $report.sites) {
  if ($null -eq $site.rank -or $null -eq $site.score -or $null -eq $site.band) { $sites_ok = $false }
  if ($site.score -lt 0 -or $site.score -gt 1) { $sites_ok = $false }
  if (@($site.reasons).Count -eq 0) { $sites_ok = $false }
  if (@($site.features.PSObject.Properties).Count -lt 20) { $sites_ok = $false }
  if (@($site.next_check).Length -eq 0) { $sites_ok = $false }
  if ($site.disposition -notin @('ranked for review', 'needs deterministic follow-up')) {
    $sites_ok = $false
  }
}
Check $sites_ok 'sites carry ranks, scores, features, reasons, and dispositions'

$ranks = @($report.sites | ForEach-Object { [int]$_.rank })
$expected_ranks = @()
for ($position = 1; $position -le $ranks.Count; $position++) { $expected_ranks += $position }
Check (($ranks -join ',') -eq ($expected_ranks -join ',')) 'ranks are sequential'

$clean_scores = @($report.sites | Where-Object { $_.workload -eq 'clean' } | ForEach-Object { [double]$_.score })
$leaky_scores = @($report.sites | Where-Object { $_.workload -eq 'leaky' } | ForEach-Object { [double]$_.score })
$clean_max = ($clean_scores | Measure-Object -Maximum).Maximum
$leaky_max = ($leaky_scores | Measure-Object -Maximum).Maximum
Check ($leaky_max -gt $clean_max) 'seeded leak workload ranks above clean workload'

$raw_report = Get-Content $rank_report -Raw
$language_ok = $true
foreach ($word in @('safe', 'safety', 'approve', 'approved', 'approval', 'guaranteed')) {
  if ($raw_report -match "(?i)\b$word\b") { $language_ok = $false }
}
Check $language_ok 'no score produces a safety or approval claim'
Check ($raw_report -match 'ranked for review') 'report uses ranked-for-review language'

$no_gate_report = Join-Path $tmp 'rank-malformed.json'
$no_gate = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $malformed, '--out', $no_gate_report
) -Mode 'rank'
Check ($no_gate.Code -eq 0) 'rank mode never gates CI on malformed evidence'
Check (Test-Path $no_gate_report) 'rank mode still writes a report with bad evidence'
$no_gate_data = Read-Report $no_gate_report
Check (@($no_gate_data.warnings | Where-Object { $_ -match 'malformed' }).Count -gt 0) 'rank report warns about bad evidence'

# strict validates evidence and runs the extra deterministic checks.
$strict_report = Join-Path $tmp 'strict.json'
$strict = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--ir', $leaky_ir, '--workload', 'leaky',
  '--evidence', $clean_evidence, '--evidence', $leaky_evidence,
  '--out', $strict_report
) -Mode 'strict'
Check ($strict.Code -eq 0) 'strict mode accepts fresh, consistent evidence'
$strict_data = Read-Report $strict_report
Check ($strict_data.status -eq 'strict_checks_completed') 'strict status records completed checks'
$all_checks_ok = @($strict_data.checks | Where-Object { $_.ok -eq $false }).Count -eq 0
Check $all_checks_ok 'all strict checks pass with valid evidence'

$stale_evidence = New-Evidence 'evidence-stale.json.template' 'clean' $clean_ir
$stale_report = Join-Path $tmp 'stale.json'
$stale = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $stale_evidence, '--out', $stale_report
) -Mode 'strict'
Check ($stale.Code -eq 1) 'strict fails closed on stale evidence'
Check ((Read-Report $stale_report).status -eq 'strict_checks_failed') 'stale evidence fails the strict status'
Check ((Get-Check (Read-Report $stale_report) 'evidence_fresh').ok -eq $false) 'stale evidence fails the freshness check'

$bad_report = Join-Path $tmp 'malformed.json'
$bad = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $malformed, '--out', $bad_report
) -Mode 'strict'
Check ($bad.Code -eq 1) 'strict fails closed on malformed evidence'
Check ((Get-Check (Read-Report $bad_report) 'evidence_schema').ok -eq $false) 'malformed evidence fails the schema check'

$zeros = '0' * 64
$mismatch_evidence = New-Evidence 'evidence-clean.json.template' 'clean' $clean_ir -Digest $zeros
$mismatch_report = Join-Path $tmp 'mismatch.json'
$mismatch = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $mismatch_evidence, '--out', $mismatch_report
) -Mode 'strict'
Check ($mismatch.Code -eq 1) 'strict fails closed on an IR digest mismatch'
Check ((Get-Check (Read-Report $mismatch_report) 'evidence_fresh').ok -eq $false) 'digest mismatch fails freshness'
Check ((Get-Check (Read-Report $mismatch_report) 'evidence_fresh').detail -match 'mismatch') 'digest mismatch is explained'

$abnormal_evidence = New-Evidence 'evidence-abnormal.json.template' 'clean' $clean_ir
$abnormal_report = Join-Path $tmp 'abnormal.json'
$abnormal = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $abnormal_evidence, '--out', $abnormal_report
) -Mode 'strict'
Check ($abnormal.Code -eq 1) 'strict fails closed on an abnormal run'
Check ((Get-Check (Read-Report $abnormal_report) 'run_normal').ok -eq $false) 'abnormal run fails the run check'

$unknown_evidence = New-Evidence 'evidence-unknown-source.json.template' 'clean' $clean_ir
$unknown_report = Join-Path $tmp 'unknown.json'
$unknown = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $unknown_evidence, '--out', $unknown_report
) -Mode 'strict'
Check ($unknown.Code -eq 1) 'strict fails closed on an unknown ground-truth source'
Check ((Get-Check (Read-Report $unknown_report) 'evidence_schema').ok -eq $false) 'unknown source fails the schema check'

# Deterministic findings fail regardless of the advisory score.
$finding_evidence = New-Evidence 'evidence-finding.json.template' 'leaky' $leaky_ir -SiteJson '"s1"'
$finding_report = Join-Path $tmp 'finding.json'
$finding = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $leaky_ir, '--workload', 'leaky',
  '--evidence', $finding_evidence, '--out', $finding_report
) -Mode 'strict'
Check ($finding.Code -eq 1) 'strict fails on a deterministic finding despite a high score'
$finding_data = Read-Report $finding_report
Check ((Get-Check $finding_data 'deterministic_findings_absent').ok -eq $false) 'finding fails the deterministic check'
Check (@($finding_data.sites | Where-Object { $_.disposition -eq 'needs deterministic follow-up' }).Count -gt 0) 'finding forces follow-up language'

$low_finding = New-Evidence 'evidence-finding.json.template' 'clean' $clean_ir -SiteJson 'null'
$low_report = Join-Path $tmp 'low-finding.json'
$low = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $clean_ir, '--workload', 'clean',
  '--evidence', $low_finding, '--out', $low_report
) -Mode 'strict'
Check ($low.Code -eq 1) 'strict fails on a workload finding despite a low score'
$low_data = Read-Report $low_report
Check (@($low_data.sites | Where-Object { $_.disposition -eq 'needs deterministic follow-up' }).Count -gt 0) 'low-score sites still get follow-up language'
Check ((Get-Content $low_report -Raw) -notmatch '(?i)\b(safe|approved|approval|guaranteed)\b') 'follow-up report has no approval language'

# Out-of-range features fail closed in strict mode.
$range_ir = Join-Path $tmp 'range.ll'
$range_lines = @(
  'define i32 @range_only() {',
  'entry:',
  '  br label %Lbody',
  'Lbody:',
  '  store ptr @s1, ptr @lr_site'
)
for ($position = 0; $position -lt 1001; $position++) {
  $range_lines += "  %a$position = call ptr @lr_box_new()"
}
$range_lines += @('  br label %Lstep', 'Lstep:', '  br label %Lbody', '}')
$range_lines | Set-Content -Encoding ascii $range_ir
$range_evidence = New-Evidence 'evidence-clean.json.template' 'range' $range_ir
$range_report = Join-Path $tmp 'range.json'
$range = Invoke-Advisor -Arguments @(
  'analyze', '--ir', $range_ir, '--workload', 'range',
  '--evidence', $range_evidence, '--out', $range_report
) -Mode 'strict'
Check ($range.Code -eq 1) 'strict fails closed on out-of-range features'
$range_check = Get-Check (Read-Report $range_report) 'features_in_range'
Check ($range_check.ok -eq $false -and $range_check.detail -match 'alloc_in_loop') 'range failure names the feature'

$validation = Invoke-Advisor -Arguments @('validate-model') -Mode 'rank'
Check ($validation.Code -eq 0) 'model artifact validates'
Check ($validation.Output -match 'artifact_valid' -and $validation.Output -match '"learned": false') 'validation reports a non-learned artifact'

if ($failures -eq 0) { Write-Host 'all memory advisor checks passed' }
else { Write-Host "$failures memory advisor check(s) failed" }
exit $(if ($failures -eq 0) { 0 } else { 1 })
