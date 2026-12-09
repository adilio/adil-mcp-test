# MCP Config Templates

Phase 1 ships configs for the two Tier 1 agents only. `install.sh` merges these
into the target repo; it never copies this folder.

| File | Installs to | Key | Status |
| --- | --- | --- | --- |
| `claude.mcp.json` | `<repo>/.mcp.json` | `mcpServers.wiz` | Shape confirmed live on Claude Code 2.1.340 |
| `codex.config.toml` | `<repo>/.codex/config.toml` (or `<codex home>/config.toml` with `--codex-home`) | `[mcp_servers.wiz]` | From Codex docs; verify live |

Still unverified (verify):

- The endpoint `https://mcp.app.wiz.io`: exact path, and whether regional or gov
  tenants use another host. `install.sh --url` overrides it.
- Service-account header names. Neither template sets headers. Claude Code can
  read them from env vars with `${VAR}` in `headers`; Codex with
  `env_http_headers` or `bearer_token_env_var`. Never put a literal value in
  either file: the installer refuses to write one.
- Wiz tool names for allow-lists (Codex `enabled_tools`) and deny rules
  (Claude Code `permissions.deny` with `mcp__wiz__<tool>`). Added once the live
  inventory names the write tools.

JSON has no comments, so the notes for `claude.mcp.json` live here.
