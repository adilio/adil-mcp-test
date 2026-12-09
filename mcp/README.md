# MCP Config Templates

Phase 1 ships configs for the two Tier 1 agents, each in two auth modes.
`install.sh` merges the chosen template into the target repo; it never copies
this folder.

| File | Auth | Installs to | Key |
| --- | --- | --- | --- |
| `claude.mcp.json` | OAuth (default) | `<repo>/.mcp.json` | `mcpServers.wiz` |
| `claude.mcp.service-account.json` | `--auth service-account` | `<repo>/.mcp.json` | `mcpServers.wiz` |
| `codex.config.toml` | OAuth (default) | `<repo>/.codex/config.toml` (or `<codex home>/config.toml` with `--codex-home`) | `[mcp_servers.wiz]` |
| `codex.service-account.config.toml` | `--auth service-account` | same | `[mcp_servers.wiz]` |

From docs.wiz.io (captured 2026-12-09):

- Endpoint `https://mcp.app.wiz.io`; member tenants
  `https://mcp.app.wiz.io/tenant/<TENANT_ID>`. Not offered on Wiz for Gov.
- Service-account headers: `Wiz-Client-Id`, `Wiz-Client-Secret`,
  `Wiz-DataCenter`. All three must be present and valid, or the server
  silently falls back to OAuth. The templates read them from
  `WIZ_MCP_CLIENT_ID`, `WIZ_MCP_CLIENT_SECRET` and `WIZ_MCP_DATA_CENTER`
  (Claude Code `${VAR}` in `headers`; Codex `env_http_headers`). Wiz's own
  samples put literal values in `http_headers`; the installer refuses that.
- Gateway mode is the default: the server lists `discover` and `execute`
  only. `?mode=explicit` lists every tool, which is what per-tool allow and
  deny lists (Codex `enabled_tools`, Claude Code `permissions.deny` with
  `mcp__wiz__<tool>`) need.

Still unverified (verify on a live tenant):

- Whether an unset variable in Codex `env_http_headers` drops the header
  (likely, which triggers the OAuth fallback). Claude Code sends the literal
  `${VAR}` text. `.agents/skills/wiz-core/scripts/check-mcp-auth.sh` catches
  both before the agent starts.
- The read-only tool list for `enabled_tools`. The catalog shows only `read:*`
  scopes on tools, but Wiz skills reached through `discover` can write, so
  scope the service account to `read:*` regardless.

JSON has no comments, so the notes for the Claude templates live here.
