# Scan the working tree with wizcli and save JSON results for wiz-fix-findings.
# PowerShell twin of wizcli-scan.sh; same options, output and exit codes.
#
# wizcli syntax (docs.wiz.io, 2026-12-09; verify against live help):
#   scan-first:  wizcli scan dir <path> ...        (v1, current)
#   type-first:  wizcli dir scan --path <path> ... (v0, end of support)
# In v1 IaC is part of `scan dir`; with scan-first an `iac` type is folded in.
# JSON flag: --json-output-file (v1); -o <file>,json and --format json are
# fallbacks. Adds --by-policy-hits DISABLED (all findings, not only BLOCK
# policy hits; output only) and --no-publish when help lists them.
# Auth is wizcli's own (WIZ_CLIENT_ID/WIZ_CLIENT_SECRET from a Wiz CLI
# Deployment, or device code). This script never reads, prints or stores credentials.
#
# Usage: wizcli-scan.ps1 [--path DIR] [--types dir] [--out DIR] [--print-command]
# Exit: 0 every type produced JSON; 2 usage; 3 wizcli not installed;
#       4 syntax not recognized; 5 at least one type produced no JSON.
# 'Continue', not 'Stop': in Windows PowerShell 5.1 a native command writing to
# stderr would otherwise abort the script. Errors are checked explicitly.
$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 2
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$ScanPath = '.'
$Types = 'dir'
$Out = ''
$PrintOnly = $false

$i = 0
while ($i -lt $args.Count) {
  $a = [string]$args[$i]
  switch ($a) {
    '--path' { if ($i + 1 -ge $args.Count) { exit 2 }; $ScanPath = [string]$args[$i + 1]; $i += 2; continue }
    '--types' { if ($i + 1 -ge $args.Count) { exit 2 }; $Types = [string]$args[$i + 1]; $i += 2; continue }
    '--out' { if ($i + 1 -ge $args.Count) { exit 2 }; $Out = [string]$args[$i + 1]; $i += 2; continue }
    '--print-command' { $PrintOnly = $true; $i += 1; continue }
    { $_ -in @('-h', '--help') } { Get-Content $PSCommandPath -TotalCount 17 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }
    default { [Console]::Error.WriteLine("wizcli-scan: unknown option: $a"); exit 2 }
  }
}

if ($Types -notmatch '^[a-z,]+$') {
  [Console]::Error.WriteLine('wizcli-scan: --types takes lowercase names separated by commas'); exit 2
}
$wizcli = Get-Command wizcli -ErrorAction SilentlyContinue
if (-not $wizcli) {
  [Console]::Error.WriteLine("wizcli-scan: wizcli not found on PATH. Use the operating mode for 'wizcli unavailable'.")
  exit 3
}
if (-not (Test-Path -LiteralPath $ScanPath -PathType Container)) {
  [Console]::Error.WriteLine("wizcli-scan: no such directory: $ScanPath"); exit 2
}
$ScanPath = (Resolve-Path -LiteralPath $ScanPath).Path

function Invoke-Git([string[]]$GitArgs) {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
  $o = & git -C $ScanPath @GitArgs 2>$null
  if ($LASTEXITCODE -ne 0) { return $null }
  return ($o -join "`n")
}

$Root = Invoke-Git @('rev-parse', '--show-toplevel')
if (-not $Root) { $Root = $ScanPath }
$Stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
if (-not $Out) {
  $Out = Join-Path (Join-Path (Join-Path $Root '.wiz-agent') 'scans') ("$Stamp." + [guid]::NewGuid().ToString('N').Substring(0, 6))
}
$HelpDir = Join-Path $Out 'help'
New-Item -ItemType Directory -Force -Path $HelpDir | Out-Null

function Get-HelpRc([string]$Name, [string[]]$CliArgs) {
  $file = Join-Path $HelpDir "$Name.txt"
  $text = & $wizcli.Source @CliArgs 2>&1 | Out-String
  $rc = $LASTEXITCODE
  Set-Content -LiteralPath $file -Value $text -Encoding UTF8
  return $rc
}

$rcScanDir = Get-HelpRc 'scan-dir' @('scan', 'dir', '--help')
$rcDirScan = Get-HelpRc 'dir-scan' @('dir', 'scan', '--help')
[void](Get-HelpRc 'root' @('--help'))

function Test-MentionsScan([string]$Name) {
  return [bool](Select-String -LiteralPath (Join-Path $HelpDir "$Name.txt") -Pattern 'path|director' -Quiet)
}
$Syntax = 'unknown'
if ($rcScanDir -eq 0 -and (Test-MentionsScan 'scan-dir')) { $Syntax = 'scan-first' }
elseif ($rcDirScan -eq 0 -and (Test-MentionsScan 'dir-scan')) { $Syntax = 'type-first' }

if ($Syntax -eq 'unknown') {
  Write-Output 'syntax=unknown'
  Write-Output "out_dir=$Out"
  [Console]::Error.WriteLine("wizcli-scan: couldn't recognize wizcli's scan syntax; help text saved in $HelpDir")
  exit 4
}

$HelpAll = (Get-ChildItem -LiteralPath $HelpDir -Filter '*.txt' | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
function Test-Flag([string]$Flag) {
  return $HelpAll -match ('(^|[^A-Za-z0-9-])' + [regex]::Escape($Flag) + '([^A-Za-z0-9-]|$)')
}

Write-Output "syntax=$Syntax"
Write-Output "out_dir=$Out"
if ($Syntax -eq 'type-first') {
  [Console]::Error.WriteLine('wizcli-scan: this wizcli uses the v0 syntax. v0 is end of support; upgrade to v1 (needs a new service account).')
}
function Get-ExitMeaning([int]$Code) {
  switch ($Code) { 0 { 'passed' } 1 { 'error' } 2 { 'invalid_command' } 3 { 'auth_error' } 4 { 'policy_failure' } default { 'unknown' } }
}

$head = Invoke-Git @('rev-parse', 'HEAD'); if (-not $head) { $head = 'unknown' }
$branch = Invoke-Git @('rev-parse', '--abbrev-ref', 'HEAD')
$dirty = [bool](Invoke-Git @('status', '--porcelain'))
[ordered]@{
  scanned_at         = $Stamp
  syntax             = $Syntax
  git_head           = $head
  git_branch_present = [bool]$branch
  working_tree_dirty = $dirty
  note               = 'Local scan of the working tree, including uncommitted changes. Not a Wiz result.'
} | ConvertTo-Json | ForEach-Object { [IO.File]::WriteAllText((Join-Path $Out 'meta.json'), $_, $Utf8NoBom) }

$failed = $false
foreach ($t in ($Types -split ',')) {
  if (-not $t) { continue }
  if ($Syntax -eq 'scan-first' -and $t -eq 'iac') { Write-Output "result.$t.status=folded_into_dir"; continue }
  $json = Join-Path $Out "$t.json"
  if ($Syntax -eq 'scan-first') { $cmd = @('scan', $t, $ScanPath) } else { $cmd = @($t, 'scan', '--path', $ScanPath) }
  $toStdout = $false
  if (Test-Flag '--json-output-file') { $cmd += @('--json-output-file', $json) }
  elseif ($Syntax -eq 'type-first' -and (Test-Flag '-o')) { $cmd += @('-o', "$json,json") }
  elseif (Test-Flag '--format') { $cmd += @('--format', 'json'); $toStdout = $true }
  if (Test-Flag '--by-policy-hits') { $cmd += @('--by-policy-hits', 'DISABLED') }
  if (Test-Flag '--no-publish') { $cmd += '--no-publish' }

  $cmdText = 'wizcli ' + (($cmd | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
  Set-Content -LiteralPath (Join-Path $Out "$t.command.txt") -Value $cmdText -Encoding UTF8
  if ($PrintOnly) { Write-Output "command.$t=$cmdText"; continue }

  # Never let a result file from an earlier scan pass as this one's.
  Remove-Item -LiteralPath $json -Force -ErrorAction SilentlyContinue
  $console = Join-Path $Out "$t.console.txt"
  if ($toStdout) {
    $stdout = & $wizcli.Source @cmd 2> $console
    [IO.File]::WriteAllText($json, (($stdout | ForEach-Object { [string]$_ }) -join "`n"), $Utf8NoBom)
  } else {
    & $wizcli.Source @cmd *> $console
  }
  $rc = $LASTEXITCODE

  $status = 'no_json'
  if ((Test-Path -LiteralPath $json) -and (Get-Item -LiteralPath $json).Length -gt 0) {
    try { Get-Content -LiteralPath $json -Raw | ConvertFrom-Json | Out-Null; $status = 'ok' } catch { $status = 'no_json' }
  }
  if ($status -ne 'ok') { $failed = $true }
  # Exit 4 (policy failure) with JSON is a normal result. Exit 3 is an auth
  # error: record gap "auth". Read any JSON either way.
  Write-Output "result.$t.json=$json"
  Write-Output "result.$t.wizcli_exit=$rc"
  Write-Output "result.$t.wizcli_meaning=$(Get-ExitMeaning $rc)"
  Write-Output "result.$t.status=$status"
}

if ($failed) { exit 5 }
exit 0
