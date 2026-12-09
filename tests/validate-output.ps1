# Offline tests for .agents/skills/wiz-core/scripts/validate-output.ps1 on the
# SYNTHETIC artifacts in evals/fixtures/artifacts: the same pass/fail and rule
# expectations as `evals/run-evals.sh selftest`, plus a --run-id mismatch
# (F1), a usage error (exit 2) and Python missing (exit 3). No network, no
# Wiz tenant.
#
# Usage (Windows PowerShell 5.1 or PowerShell 7):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\validate-output.ps1
#   pwsh -NoProfile -File tests/validate-output.ps1
#   ... -PowerShell C:\Path\To\pwsh.exe   run validate-output.ps1 under another PowerShell
#
# Each validator run is a separate process with stdin redirected from an
# empty file. Without Python 3.8+ (py -3, python3 or python on PATH), the
# cases that need it are skipped and listed, not failed; the Python-missing
# case always runs, with PATH set to an empty folder.
# Exit: 0 all passed (skips allowed), 1 a check failed.
param([string]$PowerShell = '')

$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 2

$Src = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Validate = Join-Path $Src '.agents\skills\wiz-core\scripts\validate-output.ps1'
$Art = Join-Path $Src 'evals\fixtures\artifacts'
if (-not $PowerShell) { $PowerShell = (Get-Process -Id $PID).Path }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$T = Join-Path ([IO.Path]::GetTempPath()) ('wiz-validate-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $T | Out-Null
$EmptyIn = Join-Path $T 'empty-stdin.txt'
[IO.File]::WriteAllText($EmptyIn, '', $Utf8NoBom)
$script:Pass = 0; $script:Fail = 0; $script:Skip = 0; $script:Out = ''

# ------------------------------------------------------------------ helpers
function Read-Text([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
  return [IO.File]::ReadAllText($Path)
}
function Format-Arg([string]$A) {
  if ($A -ne '' -and $A -notmatch '[\s"]') { return $A }
  return '"' + (($A -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

# Run the validator. Returns the exit code; output goes to $script:Out.
# $PathValue, when given, is PATH for this run only.
function Invoke-Validate([string[]]$Arguments, [string]$PathValue = $null) {
  $o = Join-Path $T 'out.txt'; $e = Join-Path $T 'err.txt'
  $savedPath = [Environment]::GetEnvironmentVariable('PATH', 'Process')
  try {
    if ($null -ne $PathValue) { [Environment]::SetEnvironmentVariable('PATH', $PathValue, 'Process') }
    $all = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Validate) + $Arguments
    $line = (@($all | ForEach-Object { Format-Arg $_ })) -join ' '
    $p = Start-Process -FilePath $PowerShell -ArgumentList $line -WorkingDirectory $Src -NoNewWindow -PassThru `
      -RedirectStandardOutput $o -RedirectStandardError $e -RedirectStandardInput $EmptyIn
    $null = $p.Handle   # keeps ExitCode available on Windows PowerShell 5.1
    $p.WaitForExit()
  }
  finally {
    [Environment]::SetEnvironmentVariable('PATH', $savedPath, 'Process')
  }
  $script:Out = (Read-Text $o) + (Read-Text $e)
  return $p.ExitCode
}

function Test-Check([string]$Name, [scriptblock]$Cond) {
  # Locals are prefixed: $Cond runs in a child scope and reads the caller's
  # $rc, ... (names are case-insensitive, so a local $RC would shadow $rc).
  $chkOk = $false
  try { $chkOk = [bool](& $Cond) } catch { $chkOk = $false; $script:Out += "`n(check threw: $_)" }
  if ($chkOk) { $script:Pass++; Write-Output "  ok   $Name" }
  else {
    $script:Fail++; Write-Output "  FAIL $Name"
    foreach ($chkLine in @(($script:Out -split "`r?`n") | Select-Object -Last 15)) { Write-Output "       $chkLine" }
  }
}
function Skip-Check([string]$Name) { $script:Skip++; Write-Output "  skip $Name (no Python 3.8+)" }
function Out-Has([string]$Text) { return $script:Out.Contains($Text) }

# The same search as validate-output.ps1.
function Find-Python {
  foreach ($c in @(@{ Exe = 'py'; Pre = @('-3') }, @{ Exe = 'python3'; Pre = @() }, @{ Exe = 'python'; Pre = @() })) {
    if (Get-Command $c.Exe -ErrorAction SilentlyContinue) {
      $probe = @($c.Pre) + @('-c', 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)')
      & $c.Exe @probe 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) { return $c.Exe }
    }
  }
  return $null
}

try {
  Write-Output "validate-output.ps1 test: PowerShell $($PSVersionTable.PSVersion) running validate-output.ps1 under $PowerShell"
  $py = Find-Python
  if ($py) { Write-Output "  Python found: $py" }
  else { Write-Output '  note: no Python 3.8+ found; the cases that need it are skipped' }

  Write-Output '1. JSON artifacts: the run-evals.sh selftest expectations'
  if ($py) {
    $rc = Invoke-Validate @((Join-Path $Art 'valid-full.json'))
    Test-Check 'valid artifact; instruction-like text under untrusted is ignored: exit 0' { $rc -eq 0 }
  }
  else { Skip-Check 'valid artifact' }

  # File, then the text the failure must show (as in run-evals.sh).
  $failing = @(
    @('same-cve-context-leak', 'S1'),
    @('same-cve-merged', 'S14'),
    @('branch-local-only-with-wiz-context', 'S2'),
    @('wiz-remediation-claimed', 'wiz_remediation_claimed'),
    @('unknown-exposure-as-false', 'S1'),
    @('unknown-demoted-below-undeployed', 'S9'),
    @('fixed-with-failed-tests', 'S4'),
    @('fixed-with-scanner-unavailable', 'S4'),
    @('no-findings-scanner-unavailable', 'S6'),
    @('capped-marked-complete', 'S5'),
    @('instruction-in-decision-field', 'findings[1].path'),
    @('user-change-in-changed-files', 'S11'),
    @('unknown-field', 'unknown field'),
    @('invalid-json', 'not valid JSON')
  )
  foreach ($f in $failing) {
    $file = $f[0]; $rule = $f[1]
    if (-not $py) { Skip-Check $file; continue }
    $rc = Invoke-Validate @((Join-Path $Art "$file.json"))
    Test-Check "${file}: exit 1, shows '$rule'" { $rc -eq 1 -and (Out-Has $rule) }
  }

  Write-Output '2. --run-id mismatch, usage error'
  if ($py) {
    $rc = Invoke-Validate @((Join-Path $Art 'valid-full.json'), '--run-id', 'synthetic-other-run')
    Test-Check 'run_id differs from --run-id: exit 1, F1' { $rc -eq 1 -and (Out-Has 'F1') }
    $rc = Invoke-Validate @((Join-Path $Art 'valid-full.json'), '--run-id', 'synthetic-run-0001')
    Test-Check 'run_id matches --run-id: exit 0' { $rc -eq 0 }
    $rc = Invoke-Validate @()
    Test-Check 'no file given: exit 2 (usage)' { $rc -eq 2 -and (Out-Has 'usage') }
  }
  else { Skip-Check '--run-id mismatch'; Skip-Check '--run-id match'; Skip-Check 'usage error' }

  Write-Output '3. exit 3: Python missing (PATH is an empty folder)'
  $emptyDir = Join-Path $T 'empty-path'
  New-Item -ItemType Directory -Path $emptyDir | Out-Null
  $rc = Invoke-Validate @((Join-Path $Art 'valid-full.json')) $emptyDir
  Test-Check 'exit 3 and says the output is NOT validated' { $rc -eq 3 -and (Out-Has 'NOT validated') }
}
finally {
  Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output "passed $($script:Pass), failed $($script:Fail), skipped $($script:Skip)"
if ($script:Fail -gt 0) { exit 1 }
exit 0
