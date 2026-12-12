## In Copilot Cowork

This copy of wiz-core was packaged for Copilot Cowork by
`cowork/build_plugin.py`. Cowork doesn't read AGENTS.md, so the shared
rules are copied below. Where this file and the rules differ for Cowork,
this section wins.

- The Wiz MCP Server comes from this plugin's `wiz` connector. Each user
  signs in to Wiz with their own account the first time it's used (OAuth).
  Service-account headers, `install.sh`, `.mcp.json`, `.codex/` and
  `check-mcp-auth` don't apply here.
- Cowork can't see a local repo or run wizcli, so there's no local scan and
  no `local_only` mode. If the Wiz tools aren't available, say the connector
  isn't connected or signed in, and stop.
- There's no `.wiz-agent/` folder here. Skip the capabilities cache and
  discover tools at the start of each conversation.
- In the rules, `.agents/skills/wiz-core/` means this skill's own folder.
- Cowork may ask the user to confirm a Wiz tool call. Confirming it doesn't
  make a write tool safe to call: rule 3 still holds.

