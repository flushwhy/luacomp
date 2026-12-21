# Check the opt-in profile/advisor plumbing with forced decisions instead of
# relying on timing. Training builds emit counters; advisor builds only read
# decisions and must keep the canonical fallback helpers.
param([string]$Luacomp = "")

$root = Split-Path $PSScriptRoot -Parent
$luacomp = if ($Luacomp) { $Luacomp }
           elseif ($env:LUACOMP) { $env:LUACOMP }
           else { Join-Path $root "luacomp.exe" }
if (-not (Test-Path $luacomp)) { Write-Host "luacomp.exe not found. Run build.ps1 first."; exit 1 }

$tmp = Join-Path $env:TEMP "luacomp-advisor-tests"
New-Item -ItemType Directory -Force $tmp | Out-Null
$program = Join-Path $tmp "probe.lua"
$profile = Join-Path $tmp "probe.prof"
$trainExe = Join-Path $tmp "probe-train.exe"

@'
-- A metatable forces every inline probe to fall back to lr_index, while the
-- canonical helper still returns the value through __index. Repeating the read
-- gives the advisor enough samples to skip that optional shortcut.
local t = setmetatable({}, { __index = { value = 7, alpha = 1, beta = 2, gamma = 3 } })
local total = 0
for i = 1, 200 do
  local v = t.value
  total = total + v
end
print(total)
'@ | Set-Content -Encoding ascii $program

$failures = 0
function Check([bool]$ok, [string]$label) {
  if ($ok) { Write-Host "ok    $label" }
  else { Write-Host "FAIL  $label"; $script:failures++ }
}

# Default emission: no counters, inline probe present.
$lines = @(& $luacomp emit-ir $program)
$defaultIr = $lines -join "`n"
Check (-not ($defaultIr -match 'lr_profile_event')) 'default IR has no counters'
Check ($defaultIr -match 'Lsphit') 'default IR keeps inline string probe'

# Training emission: init plus per-site counters.
$env:LUACOMP_PROFILE = $profile.Replace('\', '/')
$lines = @(& $luacomp emit-ir $program)
$trainIr = $lines -join "`n"
Check ($trainIr -match 'lr_profile_init') 'training IR initializes counters'
Check ($trainIr -match 'lr_profile_event') 'training IR emits counters'

# A training executable writes a versioned, digested profile.
Remove-Item $profile -ErrorAction SilentlyContinue
& $luacomp build $program -o $trainExe | Out-Null
& $trainExe | Out-Null
Remove-Item Env:\LUACOMP_PROFILE
$rows = @(Get-Content $profile -ErrorAction SilentlyContinue)
Check ($rows.Count -ge 3 -and $rows[0] -eq 'luacomp-profile-v1') 'training run writes a valid profile'
$digest = if ($rows.Count -ge 2) { $rows[1] } else { '' }
Check ($digest -match '^[0-9a-f]{32}$') 'profile has a source digest'

# Conservative mode removes the optional probe and keeps the canonical helper.
$env:LUACOMP_ADVISOR = 'conservative'
$lines = @(& $luacomp emit-ir $program)
$consIr = $lines -join "`n"
Check (-not ($consIr -match 'Lsphit')) 'conservative IR skips inline string probe'
Check ($consIr -match 'call void @lr_index') 'conservative IR keeps canonical helper'
Check (-not ($consIr -match 'lr_profile_event')) 'conservative IR emits no counters'
Remove-Item Env:\LUACOMP_ADVISOR

# Valid profile: decision applied, no counters, fallback retained.
$env:LUACOMP_PROFILE = $profile.Replace('\', '/')
$env:LUACOMP_ADVISOR = 'auto'
$lines = @(& $luacomp emit-ir $program)
$autoIr = $lines -join "`n"
Check (-not ($autoIr -match 'lr_profile_event')) 'auto IR emits no counters'
Check (-not ($autoIr -match 'Lsphit')) 'auto IR applies skip decision'
Check ($autoIr -match 'call void @lr_index') 'auto IR keeps canonical helper'
Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR

# Versioned JSON artifact: the offline exporter and compiler share a
# canonical SHA-256 contract, and the compiler only ranks legal keep/skip choices.
$python = Get-Command python -ErrorAction SilentlyContinue
if (-not $python) { $python = Get-Command python3 -ErrorAction SilentlyContinue }
if ($python) {
  $ridge = Join-Path $tmp 'guard-outcome-ridge.json'
  $artifact = Join-Path $tmp 'guard-outcome-model.json'
  @'
{
  "model_type": "ridge_linear",
  "task": "guard_outcome",
  "feature_names": ["hits", "falls", "candidate_keep", "candidate_skip"],
  "weights": [0.0, 0.0, 0.0, 2.0],
  "bias": 0.0,
  "labels": ["keep", "skip"],
  "min_confidence": 0.6
}
'@ | Set-Content -Encoding ascii $ridge
  & $python.Source (Join-Path $root 'tools/advisors/export_artifact.py') $ridge $artifact
  Check ($LASTEXITCODE -eq 0 -and (Test-Path $artifact)) 'ridge_linear exporter writes a versioned artifact'
  $artifactData = Get-Content $artifact -Raw | ConvertFrom-Json
  Check ($artifactData.schema -eq 'luacomp.advisor_model/v1' -and $artifactData.sha256 -match '^[0-9a-f]{64}$') 'artifact carries canonical SHA-256'
  Check (-not ($artifactData.PSObject.Properties.Name -contains 'source_digest')) 'shared model has no source digest'

  foreach ($mode in @('rank', 'strict')) {
    $env:LUACOMP_PROFILE = $profile.Replace('\', '/')
    $env:LUACOMP_ADVISOR_MODEL = $artifact.Replace('\', '/')
    $env:LUACOMP_ADVISOR = $mode
    $lines = @(& $luacomp emit-ir $program 2>&1)
    $modelIr = $lines -join "`n"
    Check (-not ($modelIr -match 'Lsphit')) "$mode mode accepts confident legal skip"
    Check ($modelIr -match 'call void @lr_index') "$mode mode retains canonical fallback"
  }
  Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR, Env:\LUACOMP_ADVISOR_MODEL -ErrorAction SilentlyContinue

  # A bad digest warns once and returns to the deterministic profile decision.
  $artifactData.sha256 = '0' * 64
  $badArtifact = Join-Path $tmp 'bad-model.json'
  $artifactData | ConvertTo-Json -Depth 10 | Set-Content -Encoding ascii $badArtifact
  $env:LUACOMP_PROFILE = $profile.Replace('\', '/')
  $env:LUACOMP_ADVISOR_MODEL = $badArtifact.Replace('\', '/')
  $env:LUACOMP_ADVISOR = 'rank'
  $lines = @(& $luacomp emit-ir $program 2>&1)
  $badModelOut = $lines -join "`n"
  Check ($badModelOut -match 'SHA-256 digest mismatch') 'bad artifact digest warns'
  Check (-not ($badModelOut -match 'Lsphit')) 'bad artifact uses deterministic profile heuristic'
  Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR, Env:\LUACOMP_ADVISOR_MODEL -ErrorAction SilentlyContinue

  # A valid but low-confidence model also falls back without gating compilation.
  $ridgeData = Get-Content $ridge -Raw | ConvertFrom-Json
  $ridgeData.min_confidence = 0.999999
  $ridgeData | ConvertTo-Json -Depth 10 | Set-Content -Encoding ascii $ridge
  & $python.Source (Join-Path $root 'tools/advisors/export_artifact.py') $ridge $artifact
  $env:LUACOMP_PROFILE = $profile.Replace('\', '/')
  $env:LUACOMP_ADVISOR_MODEL = $artifact.Replace('\', '/')
  $env:LUACOMP_ADVISOR = 'rank'
  $lines = @(& $luacomp emit-ir $program 2>&1)
  $lowConfidenceOut = $lines -join "`n"
  Check ($lowConfidenceOut -match 'below min_confidence') 'low-confidence model warns once and falls back'
  Check (-not ($lowConfidenceOut -match 'Lsphit')) 'low-confidence fallback uses deterministic profile heuristic'
  Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR, Env:\LUACOMP_ADVISOR_MODEL -ErrorAction SilentlyContinue
} else {
  Write-Host 'skip  JSON advisor artifact integration (Python unavailable)'
}

# Stale digest warns and restores today's exact emission.
$stale = Join-Path $tmp 'stale.prof'
@('luacomp-profile-v1', '00000000000000000000000000000000') + $rows[2..($rows.Count - 1)] |
  Set-Content -Encoding ascii $stale
$env:LUACOMP_PROFILE = $stale.Replace('\', '/')
$env:LUACOMP_ADVISOR = 'auto'
$lines = @(& $luacomp emit-ir $program 2>&1)
$staleOut = $lines -join "`n"
Check ($staleOut -match 'stale profile') 'stale profile warns'
Check ($staleOut -match 'Lsphit') 'stale profile falls back to current emission'
Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR

# Unknown version also warns and falls back.
$vbad = Join-Path $tmp 'version.prof'
@('luacomp-profile-v9', $digest) + $rows[2..($rows.Count - 1)] |
  Set-Content -Encoding ascii $vbad
$env:LUACOMP_PROFILE = $vbad.Replace('\', '/')
$env:LUACOMP_ADVISOR = 'auto'
$lines = @(& $luacomp emit-ir $program 2>&1)
$vbadOut = $lines -join "`n"
Check ($vbadOut -match 'unsupported profile version') 'unknown profile version warns'
Check ($vbadOut -match 'Lsphit') 'unknown profile version falls back'
Remove-Item Env:\LUACOMP_PROFILE, Env:\LUACOMP_ADVISOR

# Advisor modes still produce correct output through the canonical helper.
foreach ($mode in @('conservative', 'auto')) {
  $env:LUACOMP_ADVISOR = $mode
  if ($mode -eq 'auto') { $env:LUACOMP_PROFILE = $profile.Replace('\', '/') }
  $exe = Join-Path $tmp ("probe-$mode.exe")
  & $luacomp build $program -o $exe | Out-Null
  $out = (& $exe 2>&1) -join "`n"
  Check ($out.TrimEnd() -eq '1400') "$mode output matches default"
  Remove-Item Env:\LUACOMP_ADVISOR, Env:\LUACOMP_PROFILE -ErrorAction SilentlyContinue
}

if ($failures -eq 0) { Write-Host 'all advisor checks passed' }
else { Write-Host "$failures advisor check(s) failed" }
exit $(if ($failures -eq 0) { 0 } else { 1 })
