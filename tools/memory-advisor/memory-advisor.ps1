# Opt-in wrapper for the offline memory-risk advisor.
# `off` is a no-op: no Python process, no report, and no luacomp behavior change.
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

$mode = 'off'
if ($env:LUACOMP_MEMORY_ADVISOR) {
  $mode = $env:LUACOMP_MEMORY_ADVISOR.Trim().ToLowerInvariant()
}
if ($mode -eq 'off') { exit 0 }

$entry = Join-Path $PSScriptRoot 'memory-advisor.py'
if (-not (Test-Path $entry)) { Write-Error "memory-advisor.py not found"; exit 2 }

$python = Get-Command python -ErrorAction SilentlyContinue
if ($python) {
  & $python.Source $entry @Arguments
} else {
  $launcher = Get-Command py -ErrorAction SilentlyContinue
  if (-not $launcher) { Write-Error "Python 3 is required for the memory advisor"; exit 2 }
  & $launcher.Source -3 $entry @Arguments
}
exit $LASTEXITCODE
