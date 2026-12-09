# Validate a wiz-agent-skills JSON output file. Works offline.
#
# Depends on: Python 3.8+ (standard library only; no pip packages), found as
# `py -3`, `python3` or `python`. The validator is validate_output.py next to
# this script, the same one validate-output.sh runs, so both give the same
# result.
#
# Usage: validate-output.ps1 <file> [--run-id ID] [--not-before RFC3339]
#                            [--max-age-minutes N] [--schema FILE] [--quiet]
# Exit: 0 valid, 1 invalid, 2 usage or unreadable input, 3 Python missing.
$ErrorActionPreference = 'Stop'
$validator = Join-Path $PSScriptRoot 'validate_output.py'

$candidates = @(
  @{ Exe = 'py';      Pre = @('-3') },
  @{ Exe = 'python3'; Pre = @() },
  @{ Exe = 'python';  Pre = @() }
)
$py = $null
foreach ($c in $candidates) {
  if (Get-Command $c.Exe -ErrorAction SilentlyContinue) {
    $probe = @($c.Pre) + @('-c', 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)')
    & $c.Exe @probe 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { $py = $c; break }
  }
}
if (-not $py) {
  [Console]::Error.WriteLine('validate-output: Python 3.8+ not found. The output is NOT validated.')
  exit 3
}
$argv = @($py.Pre) + @('-I', $validator) + @($args)
& $py.Exe @argv
exit $LASTEXITCODE
