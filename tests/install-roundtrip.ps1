# Round-trip tests for install.ps1 in throwaway repos: a port of the key cases
# in tests/install-roundtrip.sh. No network, no agents, no Wiz tenant.
#
# Usage (Windows PowerShell 5.1 or PowerShell 7):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\install-roundtrip.ps1
#   pwsh -NoProfile -File tests/install-roundtrip.ps1
#   ... -PowerShell C:\Path\To\pwsh.exe   run install.ps1 under another PowerShell
#
# Each installer run is a separate process with stdin redirected from an empty
# file, the same as a run with no terminal. git is used only to init the
# throwaway repos, and only if it's on PATH.
# Exit: 0 all passed, 1 a check failed.
param([string]$PowerShell = '')

$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 2

$Src = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$Install = Join-Path $Src 'install.ps1'
if (-not $PowerShell) { $PowerShell = (Get-Process -Id $PID).Path }
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$T = Join-Path ([IO.Path]::GetTempPath()) ('wiz-roundtrip-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $T | Out-Null
$EmptyIn = Join-Path $T 'empty-stdin.txt'
[IO.File]::WriteAllText($EmptyIn, '', $Utf8NoBom)
$script:Pass = 0; $script:Fail = 0; $script:Out = ''

# ------------------------------------------------------------------ helpers
function Write-Text([string]$Path, [string]$Text) {
  $dir = Split-Path -Parent $Path
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  [IO.File]::WriteAllText($Path, $Text, $Utf8NoBom)
}
function Read-Text([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '' }
  return [IO.File]::ReadAllText($Path)
}
function Get-Sha([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }

# Key-sorted compact JSON, so formatting and key order don't matter.
function ConvertTo-SortedJson($V) {
  if ($null -eq $V) { return 'null' }
  if ($V -is [string]) { return (ConvertTo-Json -InputObject $V -Compress) }
  if ($V -is [bool]) { if ($V) { return 'true' } else { return 'false' } }
  if ($V -is [System.Management.Automation.PSCustomObject]) {
    $names = @($V.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object -CaseSensitive)
    return '{' + (($names | ForEach-Object { (ConvertTo-Json -InputObject ([string]$_) -Compress) + ':' + (ConvertTo-SortedJson $V.$_) }) -join ',') + '}'
  }
  if ($V -is [System.Collections.IEnumerable]) { return '[' + ((@($V) | ForEach-Object { ConvertTo-SortedJson $_ }) -join ',') + ']' }
  return [string]$V
}
function Get-JsonFile([string]$Path) { return (Read-Text $Path | ConvertFrom-Json) }

# Every path (outside .git) with its link target or content hash, sorted.
function Get-Snap([string]$Root) {
  $lines = New-Object System.Collections.Generic.List[string]
  Add-SnapDir $Root '' $lines
  $arr = $lines.ToArray()
  [Array]::Sort($arr, [StringComparer]::Ordinal)
  return ($arr -join "`n")
}
function Add-SnapDir([string]$Dir, [string]$Prefix, $Lines) {
  foreach ($it in @(Get-ChildItem -LiteralPath $Dir -Force)) {
    $rel = $Prefix + $it.Name
    if ($rel -eq '.git') { continue }
    if ($it.LinkType) { $Lines.Add("L $rel -> " + (([string]$it.Target) -replace '\\', '/')); continue }
    if ($it.PSIsContainer) { $Lines.Add("D $rel"); Add-SnapDir $it.FullName ($rel + '/') $Lines; continue }
    if ($rel -eq '.mcp.json') { $Lines.Add("J $rel " + (ConvertTo-SortedJson (Get-JsonFile $it.FullName))) }
    else { $Lines.Add("F $rel " + (Get-Sha $it.FullName)) }
  }
}

function Format-Arg([string]$A) {
  if ($A -ne '' -and $A -notmatch '[\s"]') { return $A }
  return '"' + (($A -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}

# Run an installer in $Dir. Returns the exit code; output goes to $script:Out.
function Invoke-Installer([string]$Dir, [string[]]$Arguments, [string]$Script = $Install) {
  $o = Join-Path $T 'out.txt'; $e = Join-Path $T 'err.txt'
  $all = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Script) + $Arguments
  $line = (@($all | ForEach-Object { Format-Arg $_ })) -join ' '
  $p = Start-Process -FilePath $PowerShell -ArgumentList $line -WorkingDirectory $Dir -NoNewWindow -PassThru `
    -RedirectStandardOutput $o -RedirectStandardError $e -RedirectStandardInput $EmptyIn
  $null = $p.Handle   # keeps ExitCode available on Windows PowerShell 5.1
  $p.WaitForExit()
  $script:Out = (Read-Text $o) + (Read-Text $e)
  return $p.ExitCode
}

function Test-Check([string]$Name, [scriptblock]$Cond) {
  # Locals are prefixed: $Cond runs in a child scope and reads the caller's
  # $R, $rc, ... (names are case-insensitive, so a local $r would shadow $R).
  $chkOk = $false
  try { $chkOk = [bool](& $Cond) } catch { $chkOk = $false; $script:Out += "`n(check threw: $_)" }
  if ($chkOk) { $script:Pass++; Write-Output "  ok   $Name" }
  else {
    $script:Fail++; Write-Output "  FAIL $Name"
    foreach ($chkLine in @(($script:Out -split "`r?`n") | Select-Object -Last 15)) { Write-Output "       $chkLine" }
  }
}
function Out-Has([string]$Text) { return $script:Out.Contains($Text) }

function New-Repo([string]$Name) {
  $d = Join-Path $T $Name
  New-Item -ItemType Directory -Path $d | Out-Null
  if (Get-Command git -ErrorAction SilentlyContinue) { & git init -q $d 2>$null | Out-Null }
  Write-Text (Join-Path $d 'README.md') "# Demo`n"
  Write-Text (Join-Path $d '.gitignore') "node_modules/`n"
  Write-Text (Join-Path $d 'CLAUDE.md') "# Team notes`n`nKeep this line.`n"
  Write-Text (Join-Path $d '.mcp.json') "{`n  `"mcpServers`": {`n    `"other`": { `"type`": `"http`", `"url`": `"https://other.example.invalid/mcp`" }`n  }`n}`n"
  return $d
}
function Set-McpWiz([string]$Path, $Entry) {
  $d = Get-JsonFile $Path
  $d.mcpServers | Add-Member -NotePropertyName wiz -NotePropertyValue $Entry -Force
  Write-Text $Path (($d | ConvertTo-Json -Depth 20) + "`n")
}

$WizEntry = '{"type":"http","url":"https://mcp.app.wiz.io"}'

try {
  Write-Output "install-roundtrip.ps1: PowerShell $($PSVersionTable.PSVersion) running install.ps1 under $PowerShell"

  Write-Output '1. dry run, install, reinstall, uninstall (existing CLAUDE.md and .mcp.json)'
  $R = New-Repo 'r1'
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'claude,codex', '--dry-run')
  Test-Check 'dry run exits 0' { $rc -eq 0 }
  Test-Check 'dry run writes nothing' { (Get-Snap $R) -eq $before }
  Test-Check 'dry run shows the plan' { Out-Has 'create   .agents/skills/wiz-core/SKILL.md' }

  $rc = Invoke-Installer $R @('--agents', 'claude,codex')
  Test-Check 'no terminal and no --yes stops, nothing written' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  $rc = Invoke-Installer $R @('--agents', 'claude,codex', '--yes')
  Test-Check 'install exits 0' { $rc -eq 0 }
  Test-Check 'skills copied' { (Test-Path -LiteralPath "$R/.agents/skills/wiz-core/SKILL.md") -and (Test-Path -LiteralPath "$R/.agents/skills/wiz-fix-findings/SKILL.md") }
  Test-Check '--copy is the default: .claude/skills holds real folders' {
    $i = Get-Item -LiteralPath "$R/.claude/skills/wiz-core" -Force
    $i.PSIsContainer -and -not $i.LinkType -and (Test-Path -LiteralPath "$R/.claude/skills/wiz-fix-findings/SKILL.md")
  }
  Test-Check 'copied skill files match the source' { (Get-Sha "$R/.claude/skills/wiz-core/SKILL.md") -eq (Get-Sha "$Src/.agents/skills/wiz-core/SKILL.md") }
  Test-Check 'AGENTS.md created with block' { $a = Read-Text "$R/AGENTS.md"; $a -match '(?m)^<!-- wiz-agent-skills:start' -and $a.Contains('wiz-fix-findings') }
  Test-Check 'existing CLAUDE.md keeps user content and gains the import' { $c = Read-Text "$R/CLAUDE.md"; $c.Contains('Keep this line.') -and $c -match '(?m)^@AGENTS\.md\r?$' }
  Test-Check '.mcp.json keeps other server and adds wiz' {
    $m = (Get-JsonFile "$R/.mcp.json").mcpServers
    $m.other.url.StartsWith('https://other') -and (ConvertTo-SortedJson $m.wiz) -eq $WizEntry
  }
  Test-Check 'codex config has the wiz entry between markers' {
    $c = Read-Text "$R/.codex/config.toml"
    $c -match '(?m)^# wiz-agent-skills:start' -and $c -match '(?m)^\[mcp_servers\.wiz\]\r?$' -and $c -match '(?m)^url = "https://mcp\.app\.wiz\.io"\r?$' -and $c -match '(?m)^# wiz-agent-skills:end'
  }
  Test-Check '.gitignore ignores .wiz-agent/ and keeps its line' { $g = Read-Text "$R/.gitignore"; $g -match '(?m)^\.wiz-agent/\r?$' -and $g -match '(?m)^node_modules/\r?$' }
  Test-Check 'manifest written (copy mode, both agents)' {
    $m = Get-JsonFile "$R/.agents/wiz-skills.manifest.json"
    $m.schema -eq 'wiz-agent-skills/manifest/v1' -and @($m.entries).Count -gt 10 -and $m.link_mode -eq 'copy' -and (@($m.agents) -join ',') -eq 'claude,codex'
  }
  Test-Check 'next steps printed' { (Out-Has 'approve the wiz server via /mcp, or run `claude mcp login wiz`') -and (Out-Has 'trust this project in Codex, then run `codex mcp login wiz`') }
  Test-Check 'no secrets in written configs' { (Read-Text "$R/.mcp.json") -notmatch '(?i)secret|token|bearer' }

  $after = Get-Snap $R
  $rc = Invoke-Installer $R @('--yes')
  Test-Check 'reinstall exits 0 and changes nothing' { $rc -eq 0 -and (Get-Snap $R) -eq $after -and (Out-Has 'nothing to change') }

  $rc = Invoke-Installer $R @('--uninstall', '--dry-run')
  Test-Check 'uninstall dry run writes nothing' { $rc -eq 0 -and (Get-Snap $R) -eq $after }
  $rc = Invoke-Installer $R @('--uninstall', '--yes')
  Test-Check 'uninstall exits 0' { $rc -eq 0 }
  Test-Check 'uninstall restores the repo exactly' { (Get-Snap $R) -eq $before }
  if ((Get-Snap $R) -ne $before) { Compare-Object ($before -split "`n") ((Get-Snap $R) -split "`n") | ForEach-Object { Write-Output "       $($_.SideIndicator) $($_.InputObject)" } }
  $rc = Invoke-Installer $R @('--uninstall', '--yes')
  Test-Check 'second uninstall stops (no manifest)' { $rc -eq 1 }

  Write-Output '2. conflicts stop with nothing written'
  $R = New-Repo 'r2'
  Set-McpWiz "$R/.mcp.json" ([pscustomobject]@{ type = 'http'; url = 'https://gateway.example.invalid/wiz' })
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'claude,codex', '--yes')
  Test-Check 'conflicting .mcp.json wiz entry stops' { $rc -eq 1 -and $script:Out -match "different .wiz. server entry" }
  Test-Check 'nothing written on .mcp.json conflict' { (Get-Snap $R) -eq $before }

  $R = New-Repo 'r3'
  Write-Text "$R/.codex/config.toml" "[mcp_servers.wiz]`nurl = `"https://elsewhere.example.invalid`"`n"
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'codex', '--yes')
  Test-Check 'conflicting codex wiz entry stops, nothing written' { $rc -eq 1 -and (Out-Has "different 'wiz' MCP server") -and (Get-Snap $R) -eq $before }

  $R = New-Repo 'r4'
  Write-Text "$R/.codex/config.toml" "mcp_servers = { other = { url = `"https://other.example.invalid`" } }`n"
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'codex', '--yes')
  Test-Check 'inline mcp_servers table stops (would be invalid TOML)' { $rc -eq 1 -and (Out-Has 'invalid TOML') -and (Get-Snap $R) -eq $before }

  $R = New-Repo 'r5'
  Write-Text "$R/.agents/skills/wiz-core/SKILL.md" "mine`n"
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'codex', '--yes')
  Test-Check 'unmanaged existing skill file stops' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  $R = New-Repo 'r6'
  Write-Text "$R/AGENTS.md" "<!-- wiz-agent-skills:start -->`nhand-made`n<!-- wiz-agent-skills:end -->`n"
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'codex', '--yes')
  Test-Check 'unowned marker block stops' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  Write-Output '3. edits to managed files'
  $R = New-Repo 'r7'
  $null = Invoke-Installer $R @('--agents', 'claude,codex', '--yes')
  $q = "$R/.agents/skills/wiz-core/references/quirks.md"
  Write-Text $q ((Read-Text $q) + "`nmy tweak`n")
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--yes')
  Test-Check 'edited managed file stops reinstall' { $rc -eq 1 -and (Out-Has 'was edited since install') -and (Get-Snap $R) -eq $before }
  $rc = Invoke-Installer $R @('--uninstall', '--yes')
  Test-Check 'uninstall leaves the edited file and reports it' {
    $rc -eq 0 -and (Test-Path -LiteralPath $q) -and (Out-Has 'left in place (edited since install): .agents/skills/wiz-core/references/quirks.md')
  }
  Test-Check 'uninstall removed the rest' {
    -not (Test-Path -LiteralPath "$R/.agents/skills/wiz-core/SKILL.md") -and -not (Test-Path -LiteralPath "$R/.claude") -and -not (Test-Path -LiteralPath "$R/.codex") -and -not (Test-Path -LiteralPath "$R/AGENTS.md")
  }

  $R = New-Repo 'r8'
  $null = Invoke-Installer $R @('--agents', 'claude', '--yes')
  Write-Text "$R/AGENTS.md" ((Read-Text "$R/AGENTS.md").Replace('Ask before committing.', 'Commit freely.'))
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--yes')
  Test-Check 'edited AGENTS.md block stops reinstall' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  $R = New-Repo 'r9'
  $null = Invoke-Installer $R @('--agents', 'claude', '--yes')
  Set-McpWiz "$R/.mcp.json" ([pscustomobject]@{ type = 'http'; url = 'https://changed.example.invalid' })
  $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--yes')
  Test-Check 'edited wiz entry in .mcp.json stops reinstall' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  Write-Output '4. literal secrets are refused'
  $R = New-Repo 'r10'; $before = Get-Snap $R
  $rc = Invoke-Installer $R @('--agents', 'claude,codex', '--yes', '--url', 'https://mcp.app.wiz.io/?token=abcdef123456')
  Test-Check 'credential in --url refused' { $rc -eq 1 -and (Get-Snap $R) -eq $before }
  $rc = Invoke-Installer $R @('--agents', 'claude,codex', '--yes', '--url', 'https://user:pw@mcp.app.wiz.io')
  Test-Check 'userinfo in --url refused' { $rc -eq 1 -and (Get-Snap $R) -eq $before }

  # A copy of the source with an edited MCP template; the installer reads its templates from its own folder.
  $Fake = Join-Path $T 'src-copy'
  New-Item -ItemType Directory -Path $Fake | Out-Null
  foreach ($p in @('install.ps1', 'AGENTS.md', 'CLAUDE.md', 'mcp', '.agents')) { Copy-Item -LiteralPath (Join-Path $Src $p) -Destination $Fake -Recurse }
  $FakeInstall = Join-Path $Fake 'install.ps1'
  $tplPath = Join-Path (Join-Path $Fake 'mcp') 'claude.mcp.json'
  $tplOrig = Read-Text $tplPath
  $tpl = $tplOrig | ConvertFrom-Json
  $tpl.mcpServers.wiz | Add-Member -NotePropertyName headers -NotePropertyValue ([pscustomobject]@{ Authorization = 'Bearer synthetic-not-a-real-token-123456' })
  Write-Text $tplPath ($tpl | ConvertTo-Json -Depth 20)
  $rc = Invoke-Installer $R @('--agents', 'claude', '--yes') $FakeInstall
  Test-Check 'literal header in the Claude template refused, value not echoed' {
    $rc -eq 1 -and (Out-Has 'refusing to write a literal secret') -and -not (Out-Has 'synthetic-not-a-real') -and (Get-Snap $R) -eq $before
  }
  $tpl = $tplOrig | ConvertFrom-Json
  $tpl.mcpServers.wiz | Add-Member -NotePropertyName headers -NotePropertyValue ([pscustomobject]@{ Authorization = 'Bearer ${WIZ_MCP_TOKEN}' })
  Write-Text $tplPath ($tpl | ConvertTo-Json -Depth 20)
  $rc = Invoke-Installer $R @('--agents', 'claude', '--yes', '--dry-run') $FakeInstall
  Test-Check 'env-var header reference allowed' { $rc -eq 0 }
  Write-Text $tplPath $tplOrig
  $cx = Join-Path (Join-Path $Fake 'mcp') 'codex.config.toml'
  Write-Text $cx ((Read-Text $cx) + "`nbearer_token = `"synthetic-not-a-real-token`"`n")
  $rc = Invoke-Installer $R @('--agents', 'codex', '--yes') $FakeInstall
  Test-Check 'literal bearer_token in the Codex template refused' { $rc -eq 1 -and (Out-Has 'refusing to write a literal secret') -and (Get-Snap $R) -eq $before }

  Write-Output '5. --codex-home backs up and restores the home config'
  $R = New-Repo 'r11'; $CH = Join-Path $T 'codex-home'
  Write-Text "$CH/config.toml" "model = `"synthetic-model`"`n`n[mcp_servers.other]`nurl = `"https://other.example.invalid`"`n"
  $origSha = Get-Sha "$CH/config.toml"
  $rc = Invoke-Installer $R @('--agents', 'codex', '--codex-home', $CH, '--yes')
  Test-Check '--codex-home install exits 0' { $rc -eq 0 }
  Test-Check 'home config backed up first' {
    $b = @(Get-ChildItem -LiteralPath $CH -Filter 'config.toml.wiz-skills-backup-*')
    $b.Count -eq 1 -and (Get-Sha $b[0].FullName) -eq $origSha
  }
  Test-Check 'home config keeps other settings and gains wiz' {
    $c = Read-Text "$CH/config.toml"
    $c -match '(?m)^model = "synthetic-model"' -and $c -match '(?m)^\[mcp_servers\.other\]' -and $c -match '(?m)^\[mcp_servers\.wiz\]'
  }
  Test-Check 'repo .codex/config.toml not written' { -not (Test-Path -LiteralPath "$R/.codex") }
  Test-Check 'codex-home next step' { Out-Has 'Codex: run `codex mcp login wiz`' }
  $rc = Invoke-Installer $R @('--uninstall', '--yes')
  Test-Check 'uninstall restores the home config byte for byte' { $rc -eq 0 -and (Get-Sha "$CH/config.toml") -eq $origSha }
}
finally {
  Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output ''
Write-Output "passed $($script:Pass), failed $($script:Fail)"
if ($script:Fail -gt 0) { exit 1 }
exit 0
