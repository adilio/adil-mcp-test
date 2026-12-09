# Offline tests for .agents/skills/wiz-fix-findings/scripts/wizcli-scan.ps1:
# the same cases as tests/wizcli-scan.sh, against the SYNTHETIC fake wizcli
# (tests/fixtures/wizcli/fake-wizcli.cmd, a batch file, so it runs like a
# native exe). No network, no real wizcli, no Wiz tenant. The help-text
# fixtures are guesses; real help text comes from the spike.
#
# Usage (Windows PowerShell 5.1 or PowerShell 7):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\wizcli-scan.ps1
#   pwsh -NoProfile -File tests/wizcli-scan.ps1
#   ... -PowerShell C:\Path\To\pwsh.exe   run wizcli-scan.ps1 under another PowerShell
#
# Each scan runs as a separate process, stdin redirected from an empty file,
# with PATH = the fake's folder plus the Windows system folders (and git's
# folder, if git is installed). The exit-3 case drops the fake's folder, and
# any folder holding something called wizcli, so no wizcli is found.
# Exit: 0 all passed, 1 a check failed.
param([string]$PowerShell = '')

$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 2

$Src = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Scan = Join-Path $Src '.agents\skills\wiz-fix-findings\scripts\wizcli-scan.ps1'
$Fx = Join-Path $Src 'tests\fixtures\wizcli'
if (-not $PowerShell) { $PowerShell = (Get-Process -Id $PID).Path }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$T = Join-Path ([IO.Path]::GetTempPath()) ('wiz-scan-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $T | Out-Null
$EmptyIn = Join-Path $T 'empty-stdin.txt'
[IO.File]::WriteAllText($EmptyIn, '', $Utf8NoBom)
$Log = Join-Path $T 'argv.log'
$script:Pass = 0; $script:Fail = 0; $script:Out = ''

# ------------------------------------------------------------------ helpers
function Read-Text([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
  return [IO.File]::ReadAllText($Path)
}
function Get-LogLines {
  if (-not (Test-Path -LiteralPath $Log -PathType Leaf)) { return @() }
  return @([IO.File]::ReadAllLines($Log) | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ -ne '' })
}

function Format-Arg([string]$A) {
  if ($A -ne '' -and $A -notmatch '[\s"]') { return $A }
  return '"' + (($A -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

function Test-Check([string]$Name, [scriptblock]$Cond) {
  # Locals are prefixed: $Cond runs in a child scope and reads the caller's
  # $O, $rc, ... (names are case-insensitive, so a local $o would shadow $O).
  $chkOk = $false
  try { $chkOk = [bool](& $Cond) } catch { $chkOk = $false; $script:Out += "`n(check threw: $_)" }
  if ($chkOk) { $script:Pass++; Write-Output "  ok   $Name" }
  else {
    $script:Fail++; Write-Output "  FAIL $Name"
    foreach ($chkLine in @(($script:Out -split "`r?`n") | Select-Object -Last 15)) { Write-Output "       $chkLine" }
  }
}
function Out-Has([string]$Text) { return $script:Out.Contains($Text) }
function Get-Val([string]$Key) {
  $m = [regex]::Match($script:Out, '(?m)^' + [regex]::Escape($Key) + '=(.*?)\r?$')
  if ($m.Success) { return $m.Groups[1].Value } else { return $null }
}

# Folders with nothing called wizcli in them.
function Get-CleanDirs([string[]]$Dirs) {
  $clean = @()
  foreach ($d in $Dirs) {
    if (-not $d -or -not (Test-Path -LiteralPath $d -PathType Container)) { continue }
    if (@(Get-ChildItem -LiteralPath $d -Filter 'wizcli*' -Force -ErrorAction SilentlyContinue).Count -gt 0) {
      Write-Output "  note: leaving $d off PATH: it holds something called wizcli" | Out-Host
      continue
    }
    if ($clean -notcontains $d) { $clean += $d }
  }
  return $clean
}

# Run wizcli-scan.ps1 in the test repo. Returns the exit code; output goes to
# $script:Out. $Vars sets FAKE_WIZCLI_* for this run only; $PathDirs is PATH.
function Invoke-Scan([string]$Form, [string[]]$Arguments, [hashtable]$Vars = @{}, [string[]]$PathDirs = $RunPath) {
  $o = Join-Path $T 'out.txt'; $e = Join-Path $T 'err.txt'
  [IO.File]::WriteAllText($Log, '', $Utf8NoBom)
  $names = @('FAKE_WIZCLI_FORM', 'FAKE_WIZCLI_LOG', 'FAKE_WIZCLI_SCAN_EXIT', 'FAKE_WIZCLI_NO_JSON', 'PATH')
  $saved = @{}
  foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n, 'Process') }
  try {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $null, 'Process') }
    [Environment]::SetEnvironmentVariable('FAKE_WIZCLI_FORM', (Join-Path (Join-Path $Fx 'forms') $Form), 'Process')
    [Environment]::SetEnvironmentVariable('FAKE_WIZCLI_LOG', $Log, 'Process')
    foreach ($k in $Vars.Keys) { [Environment]::SetEnvironmentVariable($k, [string]$Vars[$k], 'Process') }
    [Environment]::SetEnvironmentVariable('PATH', ($PathDirs -join ';'), 'Process')
    $all = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Scan) + $Arguments
    $line = (@($all | ForEach-Object { Format-Arg $_ })) -join ' '
    $p = Start-Process -FilePath $PowerShell -ArgumentList $line -WorkingDirectory $Repo -NoNewWindow -PassThru `
      -RedirectStandardOutput $o -RedirectStandardError $e -RedirectStandardInput $EmptyIn
    $null = $p.Handle   # keeps ExitCode available on Windows PowerShell 5.1
    $p.WaitForExit()
  }
  finally {
    foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n], 'Process') }
  }
  $script:Out = (Read-Text $o) + (Read-Text $e)
  return $p.ExitCode
}

# The three help probes, in order, and nothing else.
function Test-HelpCallsOnly {
  $l = @(Get-LogLines)
  return ($l.Count -eq 3 -and $l[0] -eq 'scan dir --help' -and $l[1] -eq 'dir scan --help' -and $l[2] -eq '--help')
}
# The recorded command equals what the fake got (quotes dropped from both:
# the script quotes words with spaces, and cmd shows the quotes PowerShell added).
function Test-RecordedMatchesRun([string]$CommandFile) {
  $l = @(Get-LogLines)
  if ($l.Count -ne 4) { return $false }
  $rec = ((Read-Text $CommandFile).Trim()) -replace '"', ''
  return ($rec -ceq ('wizcli ' + ($l[3] -replace '"', '')))
}
# The recorded command with quotes dropped and a trailing space, for flag matching.
function Get-Cmd([string]$CommandFile) { return (((Read-Text $CommandFile).Trim()) -replace '"', '') + ' ' }

try {
  Write-Output "wizcli-scan.ps1 test: PowerShell $($PSVersionTable.PSVersion) running wizcli-scan.ps1 under $PowerShell"

  # The fake as wizcli.cmd, with CRLF line endings (cmd's labels need them).
  $FakeBin = Join-Path $T 'bin'
  New-Item -ItemType Directory -Path $FakeBin | Out-Null
  $fakeText = [IO.File]::ReadAllText((Join-Path $Fx 'fake-wizcli.cmd')) -replace "`r?`n", "`r`n"
  [IO.File]::WriteAllText((Join-Path $FakeBin 'wizcli.cmd'), $fakeText, (New-Object System.Text.ASCIIEncoding))

  $sysDirs = @((Join-Path $env:SystemRoot 'System32'), $env:SystemRoot, (Join-Path $env:SystemRoot 'System32\Wbem'))
  $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($git) { $sysDirs += (Split-Path -Parent $git.Source) }
  else { Write-Output '  note: git not found; the scans run outside a git repo' }
  $SysPath = @(Get-CleanDirs $sysDirs)
  $RunPath = @($FakeBin) + $SysPath

  $Repo = Join-Path $T 'repo'
  New-Item -ItemType Directory -Path (Join-Path $Repo 'src') | Out-Null
  [IO.File]::WriteAllText((Join-Path $Repo 'src\app.txt'), "SYNTHETIC`n", $Utf8NoBom)
  if ($git) {
    & $git.Source init -q $Repo 2>$null | Out-Null
    & $git.Source -C $Repo add src/app.txt 2>$null | Out-Null
    & $git.Source -C $Repo -c user.name=synthetic -c user.email=synthetic@example.invalid commit -qm synthetic 2>$null | Out-Null
  }
  # The script resolves --path the same way.
  $RepoPath = (Resolve-Path -LiteralPath $Repo).Path

  Write-Output '1. each help-text form: syntax, JSON flag, --no-publish'
  # Form, syntax, JSON flag (json-output-file, o, format, none), --no-publish, exit
  $forms = @(
    @('scan-first-json-output-file', 'scan-first', 'json-output-file', $true, 0),
    @('scan-first-json-output-file-publishes', 'scan-first', 'json-output-file', $false, 0),
    @('scan-first-format', 'scan-first', 'format', $true, 0),
    @('scan-first-o-only', 'scan-first', 'none', $true, 5),
    @('type-first-json-output-file', 'type-first', 'json-output-file', $true, 0),
    @('type-first-o', 'type-first', 'o', $true, 0),
    @('type-first-o-publishes', 'type-first', 'o', $false, 0),
    @('type-first-format', 'type-first', 'format', $true, 0),
    @('type-first-all-flags', 'type-first', 'json-output-file', $true, 0),
    @('both-forms', 'scan-first', 'json-output-file', $true, 0)
  )
  foreach ($f in $forms) {
    $form = $f[0]; $syntax = $f[1]; $flag = $f[2]; $nopub = $f[3]; $want = $f[4]
    $O = Join-Path $T "o-$form"
    $J = Join-Path $O 'dir.json'
    $rc = Invoke-Scan $form @('--path', $Repo, '--out', $O)
    $cmd = Get-Cmd (Join-Path $O 'dir.command.txt')
    Test-Check "${form}: exit $want" { $rc -eq $want }
    Test-Check "${form}: syntax=$syntax" {
      (Get-Val 'syntax') -eq $syntax -and ((Read-Text (Join-Path $O 'meta.json')) | ConvertFrom-Json).syntax -eq $syntax
    }
    if ($syntax -eq 'scan-first') { $prefix = "wizcli scan dir $RepoPath " } else { $prefix = "wizcli dir scan --path $RepoPath " }
    Test-Check "${form}: command form" { $cmd.StartsWith($prefix, [StringComparison]::Ordinal) }
    switch ($flag) {
      'json-output-file' { Test-Check "${form}: --json-output-file" { $cmd.Contains(" --json-output-file $J ") -and -not $cmd.Contains(' -o ') -and -not $cmd.Contains(' --format ') } }
      'o' { Test-Check "${form}: -o FILE,json" { $cmd.Contains(" -o $J,json ") -and -not $cmd.Contains(' --json-output-file ') -and -not $cmd.Contains(' --format ') } }
      'format' { Test-Check "${form}: --format json (JSON from stdout)" { $cmd.Contains(' --format json ') -and -not $cmd.Contains(' -o ') -and -not $cmd.Contains(' --json-output-file ') } }
      'none' { Test-Check "${form}: no JSON flag" { -not $cmd.Contains(' -o ') -and -not $cmd.Contains(' --format ') -and -not $cmd.Contains(' --json-output-file ') } }
    }
    if ($nopub) { Test-Check "${form}: --no-publish added" { $cmd.Contains(' --no-publish ') } }
    else { Test-Check "${form}: --no-publish not added" { -not $cmd.Contains('--no-publish') } }
    Test-Check "${form}: help probes, then one scan, as recorded" {
      $l = @(Get-LogLines)
      $l.Count -eq 4 -and $l[0] -eq 'scan dir --help' -and $l[1] -eq 'dir scan --help' -and $l[2] -eq '--help' -and (Test-RecordedMatchesRun (Join-Path $O 'dir.command.txt'))
    }
    if ($want -eq 0) {
      Test-Check "${form}: result JSON saved, status ok" {
        (Get-Val 'result.dir.json') -eq $J -and (Get-Val 'result.dir.status') -eq 'ok' -and ((Read-Text $J) | ConvertFrom-Json).synthetic -eq $true
      }
    }
    else {
      Test-Check "${form}: status no_json" { (Get-Val 'result.dir.status') -eq 'no_json' -and (Read-Text $J) -eq '' }
    }
    Test-Check "${form}: help text and console output saved" {
      (Test-Path -LiteralPath (Join-Path $O 'help\scan-dir.txt')) -and (Test-Path -LiteralPath (Join-Path $O 'help\dir-scan.txt')) -and
      (Test-Path -LiteralPath (Join-Path $O 'help\root.txt')) -and (Test-Path -LiteralPath (Join-Path $O 'dir.console.txt'))
    }
  }

  Write-Output '2. wizcli exits non-zero but writes JSON: read it, exit 0'
  $O = Join-Path $T 'o-exit1'
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--path', $Repo, '--out', $O) @{ FAKE_WIZCLI_SCAN_EXIT = '1' }
  Test-Check 'exit 0' { $rc -eq 0 }
  Test-Check 'wizcli_exit=1, status ok' { (Get-Val 'result.dir.wizcli_exit') -eq '1' -and (Get-Val 'result.dir.status') -eq 'ok' }

  Write-Output "3. exit 5: one type gives no JSON; an old result file doesn't count"
  $O = Join-Path $T 'o-nojson'
  New-Item -ItemType Directory -Path $O | Out-Null
  [IO.File]::WriteAllText((Join-Path $O 'iac.json'), "{`"stale`": true}`n", $Utf8NoBom)
  $rc = Invoke-Scan 'type-first-json-output-file' @('--path', $Repo, '--out', $O, '--types', 'dir,iac') @{ FAKE_WIZCLI_NO_JSON = 'iac' }
  Test-Check 'exit 5' { $rc -eq 5 }
  Test-Check 'dir ok, iac no_json' { (Get-Val 'result.dir.status') -eq 'ok' -and (Get-Val 'result.iac.status') -eq 'no_json' }
  Test-Check 'old iac.json removed, not passed off as this scan' { -not (Test-Path -LiteralPath (Join-Path $O 'iac.json')) }
  Test-Check 'one command file per type' {
    (Test-Path -LiteralPath (Join-Path $O 'dir.command.txt')) -and (Get-Cmd (Join-Path $O 'iac.command.txt')).StartsWith('wizcli iac scan --path ', [StringComparison]::Ordinal)
  }

  Write-Output '4. exit 4: help text not recognized'
  $O = Join-Path $T 'o-unrec'
  $rc = Invoke-Scan 'unrecognized' @('--path', $Repo, '--out', $O)
  Test-Check 'exit 4' { $rc -eq 4 }
  Test-Check 'syntax=unknown and out_dir printed' { (Get-Val 'syntax') -eq 'unknown' -and (Get-Val 'out_dir') -eq $O }
  Test-Check 'help text saved for the bug report' {
    (Read-Text (Join-Path $O 'help\scan-dir.txt')) -ne '' -and (Read-Text (Join-Path $O 'help\dir-scan.txt')) -ne '' -and (Read-Text (Join-Path $O 'help\root.txt')) -ne ''
  }
  Test-Check 'no scan run, no command recorded' { (Test-HelpCallsOnly) -and @(Get-ChildItem -LiteralPath $O -Filter '*.command.txt').Count -eq 0 }

  Write-Output '5. exit 3: no wizcli on PATH'
  $O = Join-Path $T 'o-nowiz'
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--path', $Repo, '--out', $O) @{} $SysPath
  Test-Check 'exit 3' { $rc -eq 3 }
  Test-Check 'says wizcli is missing; nothing written' { (Out-Has 'wizcli not found') -and -not (Test-Path -LiteralPath $O) -and @(Get-LogLines).Count -eq 0 }

  Write-Output '6. exit 2: usage errors, wizcli not run'
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--bogus')
  Test-Check 'unknown option: exit 2, no wizcli call' { $rc -eq 2 -and @(Get-LogLines).Count -eq 0 }
  # Same as wizcli-scan.sh. Expected to FAIL against the current
  # wizcli-scan.ps1: its '-notmatch' ignores case, so 'DIR' passes the check.
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--types', 'DIR')
  Test-Check '--types not lowercase: exit 2, no wizcli call' { $rc -eq 2 -and @(Get-LogLines).Count -eq 0 }
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--out')
  Test-Check '--out without a value: exit 2' { $rc -eq 2 -and @(Get-LogLines).Count -eq 0 }
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--path', (Join-Path $T 'no-such-dir'))
  Test-Check 'missing --path folder: exit 2, no wizcli call' { $rc -eq 2 -and @(Get-LogLines).Count -eq 0 -and (Out-Has 'no such directory') }

  Write-Output '7. --print-command runs nothing'
  $O = Join-Path $T 'o-print'
  $J = Join-Path $O 'dir.json'
  $rc = Invoke-Scan 'type-first-o' @('--path', $Repo, '--out', $O, '--print-command')
  Test-Check 'exit 0' { $rc -eq 0 }
  Test-Check 'prints the recorded command' {
    (Get-Val 'command.dir') -eq (Read-Text (Join-Path $O 'dir.command.txt')).Trim() -and
    (Get-Cmd (Join-Path $O 'dir.command.txt')) -ceq "wizcli dir scan --path $RepoPath -o $J,json --no-publish "
  }
  Test-Check 'only the help probes ran' { Test-HelpCallsOnly }
  Test-Check 'no result, no JSON, no console file' {
    -not ($script:Out -match '(?m)^result\.') -and -not (Test-Path -LiteralPath $J) -and -not (Test-Path -LiteralPath (Join-Path $O 'dir.console.txt'))
  }

  Write-Output '8. default output folder: under the repo root, not the scanned folder'
  $rc = Invoke-Scan 'scan-first-json-output-file' @('--path', (Join-Path $Repo 'src'))
  $O = Get-Val 'out_dir'
  # Without git the script can't find the repo root and uses the scanned folder.
  if ($git) { $ScansDir = Join-Path $Repo '.wiz-agent\scans' } else { $ScansDir = Join-Path $Repo 'src\.wiz-agent\scans' }
  Test-Check 'exit 0' { $rc -eq 0 }
  # Compared by folder name: git may spell the root differently (forward slashes, long names).
  Test-Check 'out_dir is .wiz-agent\scans\<stamp>.<random> at the repo root' {
    $kids = @(Get-ChildItem -LiteralPath $ScansDir -Directory -ErrorAction SilentlyContinue)
    $O -and $kids.Count -eq 1 -and $kids[0].Name -eq (Split-Path -Leaf $O) -and $kids[0].Name -match '^\d{8}T\d{6}Z\..+$'
  }
  Test-Check 'results, command, help and meta land there' {
    $d = @(Get-ChildItem -LiteralPath $ScansDir -Directory)[0].FullName
    (Get-Val 'result.dir.json') -eq (Join-Path $O 'dir.json') -and (Read-Text (Join-Path $d 'dir.json')) -ne '' -and
    (Test-Path -LiteralPath (Join-Path $d 'dir.command.txt')) -and (Test-Path -LiteralPath (Join-Path $d 'help\root.txt')) -and (Test-Path -LiteralPath (Join-Path $d 'meta.json'))
  }
  Test-Check 'scanned the --path folder' { @(Get-LogLines)[3].Replace('"', '').StartsWith("scan dir $(Join-Path $RepoPath 'src') --json-output-file ", [StringComparison]::Ordinal) }
  Test-Check "meta.json is valid JSON and says it's not a Wiz result" {
    $d = @(Get-ChildItem -LiteralPath $ScansDir -Directory)[0].FullName
    $m = (Read-Text (Join-Path $d 'meta.json')) | ConvertFrom-Json
    $m.syntax -eq 'scan-first' -and $m.note.Contains('Not a Wiz result')
  }
}
finally {
  Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output "passed $($script:Pass), failed $($script:Fail)"
if ($script:Fail -gt 0) { exit 1 }
exit 0
