# PowerShell twin of check-mcp-auth.sh: same options, output and exit codes.
# Checks that WIZ_MCP_CLIENT_ID, WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER
# are set before an agent connects; Wiz MCP silently falls back to OAuth if any
# header is missing or wrong. Never prints their values. Also checks .env.wiz
# (or --env-file) is ignored and untracked by git; file permissions are not
# checked on Windows. Usage: check-mcp-auth.ps1 [--auth MODE] [--env-file FILE]
# Exit: 0 ready; 1 not ready (incomplete, or an unsafe env file); 2 usage.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$Mode = 'auto'
$EnvFile = ''
$i = 0
while ($i -lt $args.Count) {
  switch ([string]$args[$i]) {
    '--auth' { if ($i + 1 -ge $args.Count) { [Console]::Error.WriteLine('check-mcp-auth: --auth needs a value'); exit 2 }; $Mode = [string]$args[$i + 1]; $i += 2; continue }
    '--env-file' { if ($i + 1 -ge $args.Count) { [Console]::Error.WriteLine('check-mcp-auth: --env-file needs a path'); exit 2 }; $EnvFile = [string]$args[$i + 1]; $i += 2; continue }
    { $_ -in @('-h', '--help') } { Get-Content -LiteralPath $PSCommandPath -TotalCount 7 | ForEach-Object { $_ -replace '^# ?', '' }; exit 0 }
    default { [Console]::Error.WriteLine("check-mcp-auth: unknown option: $($args[$i])"); exit 2 }
  }
}
if ($Mode -notin @('oauth', 'service-account', 'auto')) { [Console]::Error.WriteLine('check-mcp-auth: --auth takes oauth, service-account or auto'); exit 2 }

$EnvBad = $false
if (-not $EnvFile) {
  $root = (& git rev-parse --show-toplevel 2>$null); if (-not $root) { $root = (Get-Location).Path }
  $cand = Join-Path $root '.env.wiz'; if (Test-Path -LiteralPath $cand -PathType Leaf) { $EnvFile = $cand }
}
if ($EnvFile) {
  if (-not (Test-Path -LiteralPath $EnvFile -PathType Leaf)) { Write-Output 'env_file=absent' }
  else {
    Write-Output 'env_file=found'
    $full = (Resolve-Path -LiteralPath $EnvFile).Path; $d = Split-Path -Parent $full; $b = Split-Path -Leaf $full
    & git -C $d rev-parse --git-dir *> $null
    if ($LASTEXITCODE -eq 0) {
      & git -C $d ls-files --error-unmatch -- $b *> $null
      if ($LASTEXITCODE -eq 0) { Write-Output "error=$b is tracked by git. Remove it from the index (git rm --cached) and rotate the secrets."; $EnvBad = $true }
      else {
        & git -C $d check-ignore -q -- $b *> $null
        if ($LASTEXITCODE -ne 0) { Write-Output "error=$b is not ignored by git. Add it to .gitignore."; $EnvBad = $true }
      }
    }
  }
}

$Vars = @('WIZ_MCP_CLIENT_ID', 'WIZ_MCP_CLIENT_SECRET', 'WIZ_MCP_DATA_CENTER')
function Get-Var([string]$Name) { [string][Environment]::GetEnvironmentVariable($Name) }
if ($Mode -eq 'auto') {
  $Mode = 'oauth'
  foreach ($v in $Vars) { if (Get-Var $v) { $Mode = 'service-account' } }
}
Write-Output "auth_mode=$Mode"
if ($EnvBad) { Write-Output 'status=not_ready'; exit 1 }
if ($Mode -eq 'oauth') {
  Write-Output 'status=ok'
  Write-Output 'note=OAuth: the agent signs in as the user, with that user''s role and projects. Not for headless runs.'
  exit 0
}

$missing = @()
foreach ($v in $Vars) {
  $val = Get-Var $v
  if (-not $val -or $val -match '\s' -or $val.Contains('${')) { $missing += $v }
}
$dc = Get-Var 'WIZ_MCP_DATA_CENTER'
if ($dc -and $dc -cnotmatch '^[a-z]+[0-9]+$') {
  Write-Output 'warning=WIZ_MCP_DATA_CENTER doesn''t look like a data center ID such as eu3 (Tenant Info > Data Centers and Regions)'
}
$cli = Get-Var 'WIZ_CLIENT_ID'
if ($cli -and $cli -eq (Get-Var 'WIZ_MCP_CLIENT_ID')) {
  Write-Output 'warning=WIZ_MCP_CLIENT_ID equals WIZ_CLIENT_ID (wizcli''s). Wiz MCP needs a Wiz MCP Integration, not the Wiz CLI deployment.'
}
if ($missing.Count -gt 0) {
  Write-Output 'status=not_ready'
  Write-Output ('missing=' + ($missing -join ','))
  [Console]::Error.WriteLine("check-mcp-auth: set $($missing -join ',') before starting the agent, or Wiz silently falls back to OAuth.")
  exit 1
}
Write-Output 'status=ok'
exit 0
