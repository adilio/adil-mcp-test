# wiz-agent-skills project installer for Windows (Phase 1: Claude Code and Codex).
# Mirrors install.sh: same options, same manifest format, same conflict rules.
# Copies skills into .claude/skills by default (symlinks on Windows need
# Developer Mode or admin rights); pass --link to use symlinks.
#
# Usage: install.ps1 [--project DIR] [--agents claude,codex] [--dry-run] [--yes]
#                    [--uninstall] [--link | --copy] [--codex-home [DIR]] [--url URL]
#                    [--auth oauth|service-account]
# --auth service-account reads headers from WIZ_MCP_CLIENT_ID,
# WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER; no secret is written.
# Needs Windows PowerShell 5.1 or PowerShell 7. No Python needed for install.
# TOML is checked with text rules (no TOML parser): a conflicting
# [mcp_servers.wiz] or an inline `mcp_servers = { ... }` table stops the install.
# Exit: 0 done (or nothing to do), 1 stopped by a conflict or check, 2 usage.
$ErrorActionPreference = 'Continue'
Set-StrictMode -Version 2

$Version = '0.1.0-alpha.1'
$Skills = @('wiz-core', 'wiz-fix-findings')
$DefaultUrl = 'https://mcp.app.wiz.io'  # docs.wiz.io; Wiz MCP is not offered on Wiz for Gov
$ManifestRel = '.agents/wiz-skills.manifest.json'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$Src = (Resolve-Path -LiteralPath $PSScriptRoot).Path

function Show-Usage { Get-Content -LiteralPath $PSCommandPath -TotalCount 15 | ForEach-Object { $_ -replace '^# ?', '' } }
function Stop-Install([string]$Msg) { [Console]::Error.WriteLine("install: $Msg"); exit 1 }
function Stop-Usage([string]$Msg) { [Console]::Error.WriteLine("install: $Msg"); Show-Usage | ForEach-Object { [Console]::Error.WriteLine($_) }; exit 2 }

# ------------------------------------------------------------------ arguments
$TargetArg = '.'; $Agents = ''; $Dry = $false; $Yes = $false; $Uninstall = $false
$LinkMode = ''; $CodexHome = ''; $Url = ''; $Auth = ''
$i = 0
while ($i -lt $args.Count) {
  $a = [string]$args[$i]
  $next = if ($i + 1 -lt $args.Count) { [string]$args[$i + 1] } else { $null }
  switch ($a) {
    '--project' { if ($null -eq $next) { Stop-Usage '--project needs a directory' }; $TargetArg = $next; $i += 2; continue }
    '--agents' { if ($null -eq $next) { Stop-Usage '--agents needs a list' }; $Agents = $next; $i += 2; continue }
    '--dry-run' { $Dry = $true; $i++; continue }
    { $_ -in @('--yes', '-y') } { $Yes = $true; $i++; continue }
    '--uninstall' { $Uninstall = $true; $i++; continue }
    '--link' { $LinkMode = 'link'; $i++; continue }
    '--copy' { $LinkMode = 'copy'; $i++; continue }
    '--codex-home' {
      if ($null -ne $next -and -not $next.StartsWith('-')) { $CodexHome = $next; $i += 2 }
      else {
        $CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
        $i++
      }
      continue
    }
    '--url' { if ($null -eq $next) { Stop-Usage '--url needs a value' }; $Url = $next; $i += 2; continue }
    '--auth' { if ($null -eq $next) { Stop-Usage '--auth needs oauth or service-account' }; $Auth = $next; $i += 2; continue }
    { $_ -in @('--global', '--update') } { Stop-Usage "$a is not part of the Phase 1 installer" }
    { $_ -in @('-h', '--help') } { Show-Usage; exit 0 }
    default { Stop-Usage "unknown option: $a" }
  }
}

if (-not (Test-Path -LiteralPath $TargetArg -PathType Container)) { Stop-Install "no such directory: $TargetArg" }
$Target = (Resolve-Path -LiteralPath $TargetArg).Path.TrimEnd('\', '/')
if ($Target -eq $Src.TrimEnd('\', '/')) { Stop-Install 'run the installer from your own repo (or pass --project); this is the source repo.' }
$Manifest = Join-Path $Target $ManifestRel
$Stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')

# ------------------------------------------------------------------ helpers
function Get-Abs([string]$P) { if ([IO.Path]::IsPathRooted($P)) { return $P } return (Join-Path $Target $P) }
function Get-Disp([string]$P) {
  $t = $Target + [IO.Path]::DirectorySeparatorChar
  if ($P.StartsWith($t)) { return $P.Substring($t.Length).Replace('\', '/') }
  return $P
}
function Get-Sha([byte[]]$Bytes) {
  $h = [Security.Cryptography.SHA256]::Create()
  return (($h.ComputeHash($Bytes) | ForEach-Object { $_.ToString('x2') }) -join '')
}
function Get-FileSha([string]$P) { return Get-Sha ([IO.File]::ReadAllBytes($P)) }
function Get-TextSha([string]$T) { return Get-Sha ($Utf8NoBom.GetBytes($T)) }
function Read-Text([string]$P) { return [IO.File]::ReadAllText($P) }
function Read-Lines([string]$P) { return @((Read-Text $P) -split "`r?`n") }
function Join-Lines([string[]]$L) {
  # Lines split from a file ending in a newline end with one empty element.
  $arr = @($L)
  if ($arr.Count -gt 0 -and $arr[-1] -eq '') { $arr = $arr[0..($arr.Count - 2)] }
  if ($arr.Count -eq 0) { return '' }
  return (($arr -join "`n") + "`n")
}

# Canonical JSON, byte-compatible with Python json.dumps(sort_keys=True, separators=(",", ":")) for ASCII input.
function ConvertTo-CanonJson($V) {
  if ($null -eq $V) { return 'null' }
  if ($V -is [bool]) { if ($V) { return 'true' } else { return 'false' } }
  if ($V -is [string]) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $V.ToCharArray()) {
      $c = [int]$ch
      if ($ch -eq '"') { [void]$sb.Append('\"') }
      elseif ($ch -eq '\') { [void]$sb.Append('\\') }
      elseif ($c -eq 10) { [void]$sb.Append('\n') }
      elseif ($c -eq 13) { [void]$sb.Append('\r') }
      elseif ($c -eq 9) { [void]$sb.Append('\t') }
      elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append(('\u{0:x4}' -f $c)) }
      else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
  }
  if ($V -is [int] -or $V -is [long] -or $V -is [double] -or $V -is [decimal]) { return [string]$V }
  if ($V -is [System.Collections.IDictionary]) {
    $keys = @($V.Keys | Sort-Object -CaseSensitive)
    return '{' + (($keys | ForEach-Object { (ConvertTo-CanonJson ([string]$_)) + ':' + (ConvertTo-CanonJson $V[$_]) }) -join ',') + '}'
  }
  if ($V -is [System.Management.Automation.PSCustomObject]) {
    $names = @($V.PSObject.Properties | ForEach-Object { $_.Name } | Sort-Object -CaseSensitive)
    return '{' + (($names | ForEach-Object { (ConvertTo-CanonJson $_) + ':' + (ConvertTo-CanonJson $V.$_) }) -join ',') + '}'
  }
  if ($V -is [System.Collections.IEnumerable]) {
    return '[' + ((@($V) | ForEach-Object { ConvertTo-CanonJson $_ }) -join ',') + ']'
  }
  return (ConvertTo-CanonJson ([string]$V))
}

$SecretPatterns = @(
  @('eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}', 'a JWT'),
  @('(?i)bearer\s+(?!\$\{)[A-Za-z0-9._~+/=-]{12,}', 'a bearer token'),
  @('AKIA[0-9A-Z]{16}', 'an AWS access key'),
  @('(?i)(secret|token|passw(or)?d|api[_-]?key|client[_-]?secret|authorization)["'']?\s*[:=]\s*["''](?!\$\{)[^"''\s]{8,}', 'a credential-like value'),
  @('-----BEGIN [A-Z ]*PRIVATE KEY-----', 'a private key')
)
function Find-Secret([string]$Text) {
  foreach ($p in $SecretPatterns) { if ($Text -match $p[0]) { return $p[1] } }
  return $null
}
function Test-UrlProblem([string]$U) {
  if ($U -match '[\s"\\|<>`]') { return "the MCP URL has characters that aren't allowed" }
  if ($U -notmatch '^https://[^\s/]+') { return 'the MCP URL must start with https://' }
  if ($U -match '^https://[^/]*@') { return 'the MCP URL contains credentials' }
  if ($U -match '(?i)[?&](token|key|secret|password|passwd|auth|sig|signature|code|access_token|client_secret)=') { return 'the MCP URL carries a credential-like query parameter' }
  return $null
}
function Test-JsonEntrySecret($Entry) {
  foreach ($p in $Entry.PSObject.Properties) {
    if ($p.Name -eq 'headers') {
      foreach ($h in $p.Value.PSObject.Properties) {
        if (-not ($h.Value -is [string]) -or $h.Value -notmatch '^(Bearer )?\$\{[A-Za-z_][A-Za-z0-9_]*(:-[^}]*)?\}$') {
          return 'a header holds a literal value; use ${ENV_VAR} references only'
        }
      }
    } elseif ($p.Name -eq 'url') {
      $u = Test-UrlProblem ([string]$p.Value); if ($u) { return $u }
    } elseif ($p.Name -ne 'type') { return "unexpected key in the wiz entry: $($p.Name)" }
  }
  return Find-Secret (ConvertTo-CanonJson $Entry)
}
function Test-TomlSecret([string]$Text) {
  foreach ($line in ($Text -split "`r?`n")) {
    $s = $line.Trim()
    if (-not $s -or $s.StartsWith('#')) { continue }
    if ($s -match '^bearer_token\s*=') { return 'a literal bearer_token; use bearer_token_env_var' }
    if ($s -match '^http_headers\s*=' -or $s -match '^\[mcp_servers\.wiz\.http_headers\]') { return 'literal http_headers; use env_http_headers (env var names only)' }
    if ($s -match '^url\s*=\s*"([^"]*)"') { $u = Test-UrlProblem $Matches[1]; if ($u) { return $u } }
    if ($s -match '^env_http_headers\s*=') {
      $pairs = [regex]::Matches($s, '"([^"]*)"\s*=\s*"([^"]*)"')
      if ($pairs.Count -eq 0) { return 'env_http_headers must map each header to an env var NAME' }
      foreach ($m in $pairs) { if ($m.Groups[2].Value -cnotmatch '^[A-Z_][A-Z0-9_]*$') { return 'env_http_headers must map each header to an env var NAME' } }
      continue
    }
    $f = Find-Secret $s; if ($f) { return $f }
  }
  return $null
}

$MdStart = '^<!-- wiz-agent-skills:start'; $MdEnd = '^<!-- wiz-agent-skills:end -->\s*$'
$HashStart = '^# wiz-agent-skills:start'; $HashEnd = '^# wiz-agent-skills:end\s*$'
function Get-Markers([string]$Path) { if ($Path -like '*.md') { return @($MdStart, $MdEnd) } return @($HashStart, $HashEnd) }

# Returns @{Start; End} line indexes, or $null. Throws on broken markers.
function Find-Block([string[]]$Lines, [string]$S, [string]$E) {
  $starts = @(); $ends = @()
  for ($k = 0; $k -lt $Lines.Count; $k++) {
    if ($Lines[$k] -match $S) { $starts += $k }
    if ($Lines[$k] -match $E) { $ends += $k }
  }
  if ($starts.Count -eq 0 -and $ends.Count -eq 0) { return $null }
  if ($starts.Count -ne 1 -or $ends.Count -ne 1 -or $ends[0] -lt $starts[0]) { return 'broken' }
  return @{ Start = $starts[0]; End = $ends[0] }
}
function Get-BlockText([string[]]$Lines, $B) { return Join-Lines ($Lines[$B.Start..$B.End] + @('')) }
function Remove-BlockLines([string[]]$Lines, $B, [bool]$DropSep) {
  $from = $B.Start
  if ($DropSep -and $from -gt 0 -and $Lines[$from - 1] -match '^\s*$') { $from-- }
  $out = @()
  for ($k = 0; $k -lt $Lines.Count; $k++) { if ($k -lt $from -or $k -gt $B.End) { $out += $Lines[$k] } }
  return , $out
}

# ------------------------------------------------------------------ plan state
$Old = @()        # old manifest entries
$OldMeta = @{}
$New = New-Object System.Collections.ArrayList   # new manifest entries
$PlanRm = New-Object System.Collections.ArrayList
$PlanWr = New-Object System.Collections.ArrayList
$PlanLn = New-Object System.Collections.ArrayList
$Report = New-Object System.Collections.ArrayList

function Get-OldEntry([string]$Kind, [string]$Path) {
  foreach ($e in $Old) { if ($e.kind -eq $Kind -and $e.path -eq $Path) { return $e } }
  return $null
}
function Test-NewEntry([string]$Kind, [string]$Path) {
  foreach ($e in $New) { if ($e.kind -eq $Kind -and $e.path -eq $Path) { return $true } }
  return $false
}
function Add-Write([string]$Op, [string]$Dest, [string]$Text, [string]$CopyFrom) {
  [void]$PlanWr.Add([pscustomobject]@{ Op = $Op; Dest = $Dest; Text = $Text; CopyFrom = $CopyFrom })
}

if (Test-Path -LiteralPath $Manifest -PathType Leaf) {
  try { $m = Read-Text $Manifest | ConvertFrom-Json } catch { Stop-Install "can't read $ManifestRel (damaged). Nothing changed." }
  if ($m.schema -ne 'wiz-agent-skills/manifest/v1') { Stop-Install "can't read $ManifestRel (unsupported schema). Nothing changed." }
  $Old = @($m.entries)
  $OldMeta = @{ agents = (@($m.agents) -join ','); link_mode = $m.link_mode; url = $m.url; auth = $(if ($m.PSObject.Properties['auth']) { $m.auth } else { '' }) }
} elseif ($Uninstall) {
  Stop-Install "no $ManifestRel in $Target, so there is nothing this installer owns. Nothing changed."
}

# ------------------------------------------------------------------ removal planning
function Add-RemovePlan($E) {
  $dest = Get-Abs $E.path
  switch ($E.kind) {
    'file' {
      if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { return }
      if ((Get-FileSha $dest) -eq $E.sha256) { [void]$PlanRm.Add([pscustomobject]@{ Op = 'rm'; Dest = $dest }) }
      else { [void]$Report.Add("left in place (edited since install): $(Get-Disp $dest)") }
    }
    'link' {
      foreach ($p in $PlanRm) { if ($p.Op -eq 'rmlink' -and $p.Dest -eq $dest) { return } }
      $item = Get-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
      if ($item -and $item.LinkType -and ([string]$item.Target -replace '\\', '/') -eq $E.target) {
        [void]$PlanRm.Add([pscustomobject]@{ Op = 'rmlink'; Dest = $dest })
      } elseif ($item) { [void]$Report.Add("left in place (changed since install): $(Get-Disp $dest)") }
    }
    'block' {
      if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { return }
      $mk = Get-Markers $E.path
      $lines = Read-Lines $dest
      $b = Find-Block $lines $mk[0] $mk[1]
      if ($null -eq $b -or $b -eq 'broken') { [void]$Report.Add("left in place (marker block missing or duplicated): $(Get-Disp $dest)"); return }
      if ((Get-TextSha (Get-BlockText $lines $b)) -ne $E.sha256) { [void]$Report.Add("left in place (block edited since install): $(Get-Disp $dest)"); return }
      $rest = Join-Lines (Remove-BlockLines $lines $b ([bool]$E.separator_added))
      if ($E.created_file -and $rest.Trim() -eq '') { [void]$PlanRm.Add([pscustomobject]@{ Op = 'rm'; Dest = $dest }) }
      else {
        if ([IO.Path]::IsPathRooted($E.path)) { [void]$PlanWr.Add([pscustomobject]@{ Op = 'backup'; Dest = $dest; Text = "$dest.wiz-skills-backup-$Stamp"; CopyFrom = '' }) }
        Add-Write 'update' $dest $rest ''
      }
    }
    'json_key' {
      if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { return }
      try { $data = Read-Text $dest | ConvertFrom-Json } catch { [void]$Report.Add("left in place (couldn't parse): $(Get-Disp $dest)"); return }
      if (-not $data.PSObject.Properties['mcpServers'] -or -not $data.mcpServers.PSObject.Properties['wiz']) { return }
      if ((Get-TextSha (ConvertTo-CanonJson $data.mcpServers.wiz)) -ne $E.sha256) { [void]$Report.Add("left in place (wiz entry edited since install): $(Get-Disp $dest)"); return }
      $data.mcpServers.PSObject.Properties.Remove('wiz')
      $only = @($data.PSObject.Properties).Count -eq 1 -and @($data.mcpServers.PSObject.Properties).Count -eq 0
      if ($E.created_file -and $only) { [void]$PlanRm.Add([pscustomobject]@{ Op = 'rm'; Dest = $dest }) }
      else { Add-Write 'update' $dest (($data | ConvertTo-Json -Depth 20) + "`n") '' }
    }
  }
}

function Add-StalePlans {
  foreach ($e in $Old) {
    if ($Uninstall -or -not (Test-NewEntry $e.kind $e.path)) { Add-RemovePlan $e }
  }
}

# ------------------------------------------------------------------ install planning
function Add-FilePlan([string]$SrcFile, [string]$Rel, [bool]$Fresh) {
  $dest = Join-Path $Target $Rel
  $newSha = Get-FileSha $SrcFile
  $op = 'create'
  if (-not $Fresh -and (Test-Path -LiteralPath $dest)) {
    $item = Get-Item -LiteralPath $dest -Force
    if ($item.LinkType) { Stop-Install "$Rel is a symlink the installer doesn't manage. Move it and rerun. Nothing changed." }
    if ($item.PSIsContainer) { Stop-Install "$Rel exists and isn't a file. Nothing changed." }
    $cur = Get-FileSha $dest
    $old = Get-OldEntry 'file' $Rel
    if ($old) {
      if ($cur -ne $old.sha256) { Stop-Install "$Rel was edited since install. Move your changes elsewhere (or delete the file) and rerun. Nothing changed." }
    } elseif ($cur -ne $newSha) {
      Stop-Install "$Rel already exists and isn't managed by this installer. Move it and rerun. Nothing changed."
    } else { [void]$Report.Add("adopted identical existing file: $Rel") }
    $op = if ($cur -eq $newSha) { 'keep' } else { 'update' }
  }
  if ($op -ne 'keep') { Add-Write $op $dest '' $SrcFile }
  [void]$New.Add([ordered]@{ kind = 'file'; path = $Rel; sha256 = $newSha })
}

function Get-SkillFiles([string]$Skill) {
  $root = Join-Path (Join-Path (Join-Path $Src '.agents') 'skills') $Skill
  return @(Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Name -notlike '*.pyc' -and $_.FullName -notmatch '[\\/]__pycache__[\\/]' } |
      ForEach-Object { $_.FullName.Substring($root.Length + 1).Replace('\', '/') } | Sort-Object -CaseSensitive)
}

function Add-SkillPlans {
  foreach ($s in $Skills) {
    $root = Join-Path (Join-Path (Join-Path $Src '.agents') 'skills') $s
    if (-not (Test-Path -LiteralPath (Join-Path $root 'SKILL.md'))) { Stop-Install "source skill missing: $s" }
    foreach ($f in (Get-SkillFiles $s)) { Add-FilePlan (Join-Path $root $f) ".agents/skills/$s/$f" $false }
  }
}

function Add-ClaudeSkillPlans {
  foreach ($s in $Skills) {
    $rel = ".claude/skills/$s"; $dest = Join-Path $Target $rel; $target = "../../.agents/skills/$s"
    $item = Get-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
    $oldLink = Get-OldEntry 'link' $rel
    if ($LinkMode -eq 'link') {
      if ($item -and $item.LinkType) {
        $cur = ([string]$item.Target) -replace '\\', '/'
        if ($cur -eq $target) { if (-not $oldLink) { [void]$Report.Add("adopted existing link: $rel") } }
        elseif ($oldLink -and $oldLink.target -eq $cur) {
          [void]$PlanRm.Add([pscustomobject]@{ Op = 'rmlink'; Dest = $dest })
          [void]$PlanLn.Add([pscustomobject]@{ Dest = $dest; Target = $target })
        } else { Stop-Install "$rel is a symlink to somewhere else. Move it and rerun. Nothing changed." }
      } elseif ($item) {
        if (-not $item.PSIsContainer) { Stop-Install "$rel exists and isn't a folder. Nothing changed." }
        foreach ($f in @(Get-ChildItem -LiteralPath $dest -Recurse -File)) {
          $fr = "$rel/" + $f.FullName.Substring($dest.Length + 1).Replace('\', '/')
          $o = Get-OldEntry 'file' $fr
          if (-not $o) { Stop-Install "$rel holds files the installer doesn't manage ($fr). Move them and rerun. Nothing changed." }
          if ((Get-FileSha $f.FullName) -ne $o.sha256) { Stop-Install "$fr was edited since install. Nothing changed." }
        }
        [void]$PlanLn.Add([pscustomobject]@{ Dest = $dest; Target = $target })
      } else { [void]$PlanLn.Add([pscustomobject]@{ Dest = $dest; Target = $target }) }
      [void]$New.Add([ordered]@{ kind = 'link'; path = $rel; target = $target })
    } else {
      $fresh = $false
      if ($item -and $item.LinkType) {
        if (-not $oldLink -or $oldLink.target -ne (([string]$item.Target) -replace '\\', '/')) { Stop-Install "$rel is a symlink the installer doesn't manage. Nothing changed." }
        [void]$PlanRm.Add([pscustomobject]@{ Op = 'rmlink'; Dest = $dest }); $fresh = $true
      }
      $root = Join-Path (Join-Path (Join-Path $Src '.agents') 'skills') $s
      foreach ($f in (Get-SkillFiles $s)) { Add-FilePlan (Join-Path $root $f) "$rel/$f" $fresh }
    }
  }
}

# Returns the planned full file text (or $null when the file is unchanged).
function Add-BlockPlan([string]$Path, [string]$Block) {
  $dest = Get-Abs $Path
  $mk = Get-Markers $Path
  $newSha = Get-TextSha $Block
  $created = $true; $sep = $false; $result = $null
  if (Test-Path -LiteralPath $dest -PathType Leaf) {
    $created = $false
    $lines = Read-Lines $dest
    $b = Find-Block $lines $mk[0] $mk[1]
    if ($b -eq 'broken') { Stop-Install "$(Get-Disp $dest) has broken or repeated wiz-agent-skills markers. Fix them and rerun. Nothing changed." }
    if ($b) {
      $curSha = Get-TextSha (Get-BlockText $lines $b)
      $old = Get-OldEntry 'block' $Path
      if ($old) {
        if ($curSha -ne $old.sha256) { Stop-Install "the wiz-agent-skills block in $(Get-Disp $dest) was edited since install. Move your edits outside the markers and rerun. Nothing changed." }
        $created = [bool]$old.created_file; $sep = [bool]$old.separator_added
      } elseif ($curSha -eq $newSha) { [void]$Report.Add("adopted identical existing block: $(Get-Disp $dest)") }
      else { Stop-Install "$(Get-Disp $dest) already has a wiz-agent-skills block the installer doesn't own. Remove it and rerun. Nothing changed." }
      if ($curSha -ne $newSha) {
        $before = if ($b.Start -gt 0) { $lines[0..($b.Start - 1)] } else { @() }
        $after = if ($b.End + 1 -lt $lines.Count) { $lines[($b.End + 1)..($lines.Count - 1)] } else { @() }
        $result = (Join-Lines (@($before) + @(''))) + $Block + (Join-Lines @($after))
        Add-Write 'update' $dest $result ''
      } else { $result = Read-Text $dest }
    } else {
      $text = Read-Text $dest
      if ($text.Length -gt 0) {
        if (-not $text.EndsWith("`n")) { $text += "`n" }
        $lastLine = @($text.TrimEnd("`r", "`n") -split "`r?`n")[-1]
        if ($lastLine.Trim() -ne '') { $text += "`n"; $sep = $true }
      }
      $result = $text + $Block
      Add-Write 'update' $dest $result ''
    }
  } else {
    $result = $Block
    Add-Write 'create' $dest $result ''
  }
  [void]$New.Add([ordered]@{ kind = 'block'; path = $Path; marker = 'wiz-agent-skills'; sha256 = $newSha; created_file = $created; separator_added = $sep })
  return $result
}

function Get-SourceBlock([string]$File) {
  $lines = Read-Lines (Join-Path $Src $File)
  $b = Find-Block $lines $MdStart $MdEnd
  if ($null -eq $b -or $b -eq 'broken') { Stop-Install "source $File has no marker block" }
  return Get-BlockText $lines $b
}

function Add-GitignorePlan {
  $gi = Join-Path $Target '.gitignore'
  if (Test-Path -LiteralPath $gi -PathType Leaf) {
    $lines = Read-Lines $gi
    $b = Find-Block $lines $HashStart $HashEnd
    $rest = if ($b -and $b -ne 'broken') { Remove-BlockLines $lines $b $false } else { $lines }
    $ignored = (@($rest | Where-Object { $_ -match '^\s*/?\.wiz-agent/?(\*\*?)?\s*$' }).Count -gt 0) -and (@($rest | Where-Object { $_ -match '^\s*/?\.env\.wiz\s*$' }).Count -gt 0)
    if ($ignored -and -not (Get-OldEntry 'block' '.gitignore')) { [void]$Report.Add('.gitignore already ignores .wiz-agent/ and .env.wiz; left as is'); return }
  }
  [void](Add-BlockPlan '.gitignore' "# wiz-agent-skills:start`n.wiz-agent/`n.env.wiz`n# wiz-agent-skills:end`n")
}

function Add-McpJsonPlan {
  $dest = Join-Path $Target '.mcp.json'
  $tplName = if ($Auth -eq 'service-account') { 'claude.mcp.service-account.json' } else { 'claude.mcp.json' }
  $entry = (Read-Text (Join-Path (Join-Path $Src 'mcp') $tplName) | ConvertFrom-Json).mcpServers.wiz
  $entry.url = $Url
  $problem = Test-JsonEntrySecret $entry
  if ($problem) { Stop-Install "refusing to write a literal secret into .mcp.json ($problem). Credentials come from env vars or the agent's OAuth store. Nothing changed." }
  $old = Get-OldEntry 'json_key' '.mcp.json'
  $exists = Test-Path -LiteralPath $dest -PathType Leaf
  $created = if ($old) { [bool]$old.created_file } else { -not $exists }
  if ($exists) {
    try { $data = Read-Text $dest | ConvertFrom-Json } catch { Stop-Install '.mcp.json isn''t valid JSON. Fix it and rerun. Nothing changed.' }
    if (-not ($data -is [System.Management.Automation.PSCustomObject])) { Stop-Install '.mcp.json isn''t a JSON object. Nothing changed.' }
  } else { $data = [pscustomobject]@{} }
  if (-not $data.PSObject.Properties['mcpServers']) { $data | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{}) }
  if (-not ($data.mcpServers -is [System.Management.Automation.PSCustomObject])) { Stop-Install '.mcp.json mcpServers isn''t an object. Nothing changed.' }
  $newCanon = ConvertTo-CanonJson $entry
  if ($data.mcpServers.PSObject.Properties['wiz']) {
    $curCanon = ConvertTo-CanonJson $data.mcpServers.wiz
    if ($old) {
      if ((Get-TextSha $curCanon) -ne $old.sha256) { Stop-Install 'the ''wiz'' entry in .mcp.json was edited since install. Undo the edit or remove the entry and rerun. Nothing changed.' }
      if ($curCanon -eq $newCanon) { [void]$New.Add([ordered]@{ kind = 'json_key'; path = '.mcp.json'; key = 'mcpServers.wiz'; sha256 = (Get-TextSha $newCanon); created_file = $created }); return }
    } elseif ($curCanon -eq $newCanon) {
      [void]$Report.Add('.mcp.json already has an identical wiz entry the installer doesn''t own; left in place (not removed on uninstall)'); return
    } else { Stop-Install '.mcp.json already has a different ''wiz'' server entry the installer doesn''t own. Rename or remove it and rerun. Nothing changed.' }
  }
  $data.mcpServers | Add-Member -NotePropertyName wiz -NotePropertyValue $entry -Force
  Add-Write $(if ($exists) { 'update' } else { 'create' }) $dest (($data | ConvertTo-Json -Depth 20) + "`n") ''
  [void]$New.Add([ordered]@{ kind = 'json_key'; path = '.mcp.json'; key = 'mcpServers.wiz'; sha256 = (Get-TextSha $newCanon); created_file = $created })
}

function Add-CodexPlan {
  if ($CodexHome) {
    $ch = $CodexHome
    if (-not [IO.Path]::IsPathRooted($ch)) { $ch = Join-Path (Get-Location).Path $ch }
    $script:CodexHome = [IO.Path]::GetFullPath($ch)
    $path = Join-Path $script:CodexHome 'config.toml'
  } else { $path = '.codex/config.toml' }
  $dest = Get-Abs $path
  $tplName = if ($Auth -eq 'service-account') { 'codex.service-account.config.toml' } else { 'codex.config.toml' }
  $tpl = Read-Text (Join-Path (Join-Path $Src 'mcp') $tplName)
  $tpl = [regex]::Replace($tpl, '(?m)^url = ".*"', ('url = "' + $Url + '"'))
  $tplLines = @($tpl -split "`r?`n")
  if ($tplLines.Count -gt 0 -and $tplLines[-1] -eq '') { $tplLines = $tplLines[0..($tplLines.Count - 2)] }
  # Same bytes as install.sh builds, so the manifest hash matches across both.
  $block = Join-Lines (@('# wiz-agent-skills:start (managed by install.sh; edit outside this block)') + $tplLines + @('# wiz-agent-skills:end', ''))
  $problem = Test-TomlSecret $block
  if ($problem) { Stop-Install "refusing to write a literal secret into $(Get-Disp $dest) ($problem). Credentials come from env vars or 'codex mcp login'. Nothing changed." }
  if (Test-Path -LiteralPath $dest -PathType Leaf) {
    $lines = Read-Lines $dest
    $b = Find-Block $lines $HashStart $HashEnd
    $restLines = if ($b -and $b -ne 'broken') { Remove-BlockLines $lines $b $false } else { $lines }
    $rest = @($restLines) -join "`n"
    if ($rest -match '(?m)^\s*mcp_servers\s*=') { Stop-Install "adding [mcp_servers.wiz] would make $(Get-Disp $dest) invalid TOML (mcp_servers is an inline table). Nothing changed." }
    if ($rest -match '(?m)^\s*\[\s*mcp_servers\s*\.\s*"?wiz"?\s*[\].]' -or $rest -match '(?m)^\s*mcp_servers\s*\.\s*"?wiz"?\s*[.=]') {
      $only = [regex]::Match($rest, '(?ms)^\s*\[\s*mcp_servers\s*\.\s*"?wiz"?\s*\]\s*\r?\n(.*?)(?=^\s*\[|\z)')
      $body = if ($only.Success) { @($only.Groups[1].Value -split "`r?`n" | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') }) } else { @() }
      $want = @($tplLines | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') -and $_.Trim() -ne '[mcp_servers.wiz]' } | ForEach-Object { $_.Trim() })
      if ((@($body | ForEach-Object { $_.Trim() }) -join "`n") -eq ($want -join "`n")) {
        [void]$Report.Add("$(Get-Disp $dest) already has an identical [mcp_servers.wiz] the installer doesn't own; left in place"); return
      }
      Stop-Install "$(Get-Disp $dest) already defines a different 'wiz' MCP server the installer doesn't own. Rename or remove it and rerun. Nothing changed."
    }
  }
  $before = $PlanWr.Count
  [void](Add-BlockPlan $path $block)
  if ($CodexHome -and (Test-Path -LiteralPath $dest -PathType Leaf) -and $PlanWr.Count -gt $before) {
    [void]$PlanWr.Insert($before, [pscustomobject]@{ Op = 'backup'; Dest = $dest; Text = "$dest.wiz-skills-backup-$Stamp"; CopyFrom = '' })
  }
}

# ------------------------------------------------------------------ decide and plan
function Test-Agent([string]$A) { return ",$Agents," -like "*,$A,*" }
if (-not $Uninstall) {
  if (-not $Agents -and $OldMeta['agents']) { $Agents = $OldMeta['agents'] }
  if (-not $Agents) {
    $det = @()
    if (Get-Command claude -ErrorAction SilentlyContinue) { $det += 'claude' }
    if (Get-Command codex -ErrorAction SilentlyContinue) { $det += 'codex' }
    $detected = $det -join ','
    if (-not $Yes -and -not $Dry -and -not [Console]::IsInputRedirected) {
      $def = if ($detected) { $detected } else { 'claude,codex' }
      $ans = Read-Host "Configure which agents? [$def]"
      $Agents = if ($ans) { $ans } else { $def }
    } else { $Agents = $detected }
    if (-not $Agents) { Stop-Install 'no agent found on PATH. Pass --agents claude,codex.' }
  }
  $Agents = $Agents -replace '\s', ''
  foreach ($a in ($Agents -split ',')) { if ($a -notin @('claude', 'codex')) { Stop-Usage "unknown agent '$a' (Phase 1 supports claude and codex)" } }
  if (-not $LinkMode) { $LinkMode = if ($OldMeta['link_mode']) { $OldMeta['link_mode'] } else { 'copy' } }
  if (-not $Url) { $Url = if ($OldMeta['url']) { $OldMeta['url'] } else { $DefaultUrl } }
  $up = Test-UrlProblem $Url; if ($up) { Stop-Install "refusing --url: $up. Nothing changed." }
  if (-not $Auth) { $Auth = if ($OldMeta -and $OldMeta['auth']) { $OldMeta['auth'] } else { 'oauth' } }
  if ($Auth -notin @('oauth', 'service-account')) { Stop-Usage '--auth takes oauth or service-account' }

  Add-SkillPlans
  [void](Add-BlockPlan 'AGENTS.md' (Get-SourceBlock 'AGENTS.md'))
  Add-GitignorePlan
  if (Test-Agent 'claude') {
    [void](Add-BlockPlan 'CLAUDE.md' (Get-SourceBlock 'CLAUDE.md'))
    Add-ClaudeSkillPlans
    Add-McpJsonPlan
  }
  if (Test-Agent 'codex') { Add-CodexPlan }
}
Add-StalePlans

# ------------------------------------------------------------------ manifest
$ManifestState = 'unchanged'; $ManifestText = ''
if ($Uninstall) { $ManifestState = 'remove' }
else {
  $srcCommit = 'unknown'
  if (Get-Command git -ErrorAction SilentlyContinue) { $c = & git -C $Src rev-parse HEAD 2>$null; if ($LASTEXITCODE -eq 0) { $srcCommit = [string]$c } }
  $mNew = [ordered]@{
    schema = 'wiz-agent-skills/manifest/v1'; version = $Version; source_commit = $srcCommit
    installed_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    agents = @($Agents -split ','); link_mode = $LinkMode; url = $Url; auth = $Auth; entries = @($New)
  }
  $ManifestText = ($mNew | ConvertTo-Json -Depth 20) + "`n"
  $ManifestState = 'write'
  if (Test-Path -LiteralPath $Manifest -PathType Leaf) {
    $oldM = Read-Text $Manifest | ConvertFrom-Json
    $oldM.PSObject.Properties.Remove('installed_at')
    $cmp = [ordered]@{}; foreach ($k in $mNew.Keys) { if ($k -ne 'installed_at') { $cmp[$k] = $mNew[$k] } }
    if ((ConvertTo-CanonJson $oldM) -eq (ConvertTo-CanonJson ($cmp | ConvertTo-Json -Depth 20 | ConvertFrom-Json))) { $ManifestState = 'unchanged' }
  }
}

# ------------------------------------------------------------------ show plan
$changes = $PlanRm.Count + $PlanWr.Count + $PlanLn.Count
if ($Uninstall) { Write-Output "Uninstall from $Target" } else { Write-Output "Install wiz-agent-skills $Version into $Target (agents: $Agents)" }
foreach ($p in $PlanRm) { Write-Output ('  {0,-8} {1}' -f $p.Op, (Get-Disp $p.Dest)) }
foreach ($p in $PlanWr) {
  if ($p.Op -eq 'backup') { Write-Output ('  {0,-8} {1} -> {2}' -f 'backup', (Get-Disp $p.Dest), (Get-Disp $p.Text)) }
  else { Write-Output ('  {0,-8} {1}' -f $p.Op, (Get-Disp $p.Dest)) }
}
foreach ($p in $PlanLn) { Write-Output ('  {0,-8} {1} -> {2}' -f 'link', (Get-Disp $p.Dest), $p.Target) }
if ($ManifestState -eq 'write') { Write-Output ('  {0,-8} {1}' -f $(if (Test-Path -LiteralPath $Manifest) { 'update' } else { 'create' }), $ManifestRel) }
if ($ManifestState -eq 'remove') { Write-Output ('  {0,-8} {1}' -f 'rm', $ManifestRel) }
if ($changes -eq 0 -and $ManifestState -eq 'unchanged') { Write-Output '  nothing to change' }
if ($Report.Count -gt 0) { Write-Output 'Notes:'; foreach ($r in $Report) { Write-Output "  $r" } }

if ($Dry) { Write-Output 'Dry run: nothing written.'; exit 0 }
if ($changes -eq 0 -and $ManifestState -eq 'unchanged') { exit 0 }
if (-not $Yes) {
  if ([Console]::IsInputRedirected) { Stop-Install 'not interactive; rerun with --yes to apply, or --dry-run to preview.' }
  $ans = Read-Host 'Apply these changes? [y/N]'
  if ($ans -notin @('y', 'Y', 'yes')) { Write-Output 'Stopped. Nothing written.'; exit 0 }
}

# ------------------------------------------------------------------ apply
function Remove-EmptyParents([string]$Dir) {
  while ($Dir -and $Dir -ne $Target -and $Dir.StartsWith($Target + [IO.Path]::DirectorySeparatorChar)) {
    if (-not (Test-Path -LiteralPath $Dir)) { $Dir = Split-Path -Parent $Dir; continue }
    if (@(Get-ChildItem -LiteralPath $Dir -Force).Count -gt 0) { break }
    Remove-Item -LiteralPath $Dir -Force
    $Dir = Split-Path -Parent $Dir
  }
}
foreach ($p in $PlanRm) {
  if ($p.Op -eq 'rmlink') { (Get-Item -LiteralPath $p.Dest -Force).Delete() }
  else { Remove-Item -LiteralPath $p.Dest -Force }
  Remove-EmptyParents (Split-Path -Parent $p.Dest)
}
foreach ($p in $PlanWr) { if ($p.Op -eq 'backup') { Copy-Item -LiteralPath $p.Dest -Destination $p.Text -Force } }
foreach ($p in $PlanWr) {
  if ($p.Op -notin @('create', 'update')) { continue }
  $dir = Split-Path -Parent $p.Dest
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  if ($p.CopyFrom) { [IO.File]::WriteAllBytes($p.Dest, [IO.File]::ReadAllBytes($p.CopyFrom)) }
  else { [IO.File]::WriteAllText($p.Dest, $p.Text, $Utf8NoBom) }
}
foreach ($p in $PlanLn) {
  $dir = Split-Path -Parent $p.Dest
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  if (Test-Path -LiteralPath $p.Dest) {
    if (@(Get-ChildItem -LiteralPath $p.Dest -Recurse -File -Force).Count -gt 0) { Stop-Install "$(Get-Disp $p.Dest) still holds files; can't replace it with a link." }
    Remove-Item -LiteralPath $p.Dest -Recurse -Force
  }
  try { New-Item -ItemType SymbolicLink -Path $p.Dest -Value ($p.Target -replace '/', '\') -ErrorAction Stop | Out-Null }
  catch { Stop-Install "couldn't create a symlink at $(Get-Disp $p.Dest) (Windows needs Developer Mode or admin rights). Rerun with --copy." }
}
if ($ManifestState -eq 'write') {
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Manifest) | Out-Null
  [IO.File]::WriteAllText($Manifest, $ManifestText, $Utf8NoBom)
}
if ($ManifestState -eq 'remove') { Remove-Item -LiteralPath $Manifest -Force; Remove-EmptyParents (Split-Path -Parent $Manifest) }

if ($Uninstall) { Write-Output 'Uninstalled.'; exit 0 }
Write-Output 'Installed.'
Write-Output ''
Write-Output 'Next steps:'
Write-Output '  Tenant admin: turn on Wiz MCP at Settings > AI Features & Tokens.'
if ($Auth -eq 'service-account') {
  Write-Output '  Service account: create a Wiz MCP Integration (Settings > Integrations), grant read scopes only,'
  Write-Output '  then set WIZ_MCP_CLIENT_ID, WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER before starting the agent.'
  Write-Output '  Check them: .agents/skills/wiz-core/scripts/check-mcp-auth.ps1 --auth service-account'
  Write-Output '  (If any header is missing or wrong, Wiz silently falls back to OAuth.)'
  if ((Test-Agent 'codex') -and -not $CodexHome) { Write-Output '  Codex: trust this project in Codex.' }
} else {
  if (Test-Agent 'claude') { Write-Output '  Claude Code: approve the wiz server via /mcp, or run `claude mcp login wiz`.' }
  if (Test-Agent 'codex') {
    if ($CodexHome) { Write-Output '  Codex: run `codex mcp login wiz`.' }
    else { Write-Output '  Codex: trust this project in Codex, then run `codex mcp login wiz`.' }
  }
}
Write-Output '  Test prompt: "Use wiz-fix-findings to show the Wiz findings in this repo, ranked."'
