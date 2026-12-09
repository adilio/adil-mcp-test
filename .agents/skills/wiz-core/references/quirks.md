# Known Quirks and Workarounds

"docs" means stated on docs.wiz.io (captured 2026-12-09). "verify" means still
unconfirmed: from field reports or prior art, not yet reproduced live.

| Quirk | Source | Workaround |
| --- | --- | --- |
| Default gateway mode lists only `discover` and `execute`; `?mode=explicit` lists every tool (150+) | docs | Call `discover`, classify what it returns, then `execute`. Use explicit mode when you need per-tool deny lists. |
| Service-account auth needs all three headers (`Wiz-Client-Id`, `Wiz-Client-Secret`, `Wiz-DataCenter`); any missing or invalid one silently falls back to OAuth | docs | Run `scripts/check-mcp-auth.sh` first. A browser prompt in a service-account run means stop as `blocked: auth`. |
| Claude Code sends the literal text `${VAR}` when a header's env var is unset | Claude Code docs (spike) | Same check; it treats unexpanded references as missing. |
| A missing tool usually means the identity lacks the tool's scope | docs | Record `permission_denied` and name the scope from tool-map.md. |
| OAuth sessions use the user's full role; they can't be narrowed | docs | Prefer a service account with `read:*` scopes for automation. |
| OAuth refresh tokens last the tenant Session Lifetime (default 30 days); some clients don't refresh well | docs | On an auth error, re-authenticate (interactive) or stop as `blocked: auth` (headless). An earlier "about 15 minutes" report is unconfirmed. |
| One connection is bound to one tenant; editing an entry's URL can keep the old tenant's authorization | docs | One entry per tenant (`/tenant/<ID>`). Confirm the tenant before the first query and keep it in the cache key. |
| Toolsets via query string: `?toolset=threat_intel` is documented | docs | Use it only for advisory-impact work; fix-findings needs the full set. Other toolset names (e.g. `devops`) are unconfirmed (verify). |
| Wiz MCP is not offered on Wiz for Gov | docs | Gov tenants run `local_only` (wizcli with `WIZ_ENV=fedramp` or `gov`). |
| Requests are rate-limited | docs | Back off on a rate-limit error; prefer grouped and filtered tools over paging everything. |
| Findings come from default or configured branches only; no per-PR or per-branch findings | verify (docs say wizcli diff-based mode baselines on the default branch, IaC only) | Scan the working tree with wizcli. Never say Wiz checked the current branch. |
| Green Agent analysis is per Issue (`get_green_agent_analysis` takes an issue) | docs | For a finding with no Issue, say it's unavailable; continue without it. |
| Parameter names differ between tools for the same concept | verify | Read each tool's schema; don't reuse a parameter name across tools. |
| A tool may reject unknown parameters with a list of allowed ones | verify | Probe with one unknown parameter, only for a read-only tool with no schema. |
| wizcli reports each scan to Code & Build Scans (metadata only, never source) | docs | Tell the user; the scan script adds `--no-publish` when help lists it. |
| wizcli v1 shows only BLOCK-policy failures by default (`--by-policy-hits BLOCK`) | docs | The scan script adds `--by-policy-hits DISABLED`. It changes output, not exit codes. |
| wizcli v0 (`wizcli dir scan`, `wizcli iac scan`) is end of support; v1 is `wizcli scan dir` with IaC folded in | docs | The scan scripts still detect v0 but warn. v1 needs a new service account. |
| wizcli exit codes: 0 passed, 1 error, 2 invalid command, 3 auth error, 4 policy failure | docs | Exit 4 with JSON is a normal result. Exit 3 is gap `auth`. |
| wizcli SAST needs `git` on PATH and a Wiz Code (Full) license; device-code login needs the Wiz Code add-on | docs | Record a gap if SAST results are missing; don't report "no SAST findings". |
| Tool names differ between server generations: Grammarly's 2025 prompts call `wiz_get_issues`, `wiz_search`, `wiz_get_threats`; today's catalog has `list_issues`, `graph_search`, `list_threats` | wiz.io blog, docs | Never hard-code a name; map by purpose from what the server lists or `discover` returns. |
