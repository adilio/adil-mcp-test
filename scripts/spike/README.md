# Phase 1 Spike Helpers

These scripts collect the evidence for the feasibility gate in `docs/SPEC.md`.
Everything they capture goes to `spike/captures/` (gitignored, mode 0700).
Captures hold tenant data. Don't commit them, and don't paste raw captures
into issues or chat.

None of these scripts calls a Wiz write tool. `wiz_mcp_capture.py call` runs a
tool only if it is in the live inventory, its `readOnlyHint` annotation is
true, it isn't marked destructive, and its name contains no write verb. The
generic `execute` dispatcher is always refused in the spike.

## 0. Setup

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r scripts/spike/requirements.txt
```

## 1. Agent loading (no tenant needed)

Checks the `@AGENTS.md` import, skill loading from `.agents/skills/` and a
`.claude/skills/` symlink, and project MCP config, with canary tokens in a
throwaway repo. It uses your own Claude and OpenAI logins for one short prompt
each.

```bash
scripts/spike/check_agent_loading.sh --agents claude,codex
```

Codex reads project `.codex/config.toml` only in trusted projects. If the
Codex MCP check fails, rerun with `--keep`, trust the printed work dir in
Codex, and run `codex mcp list` there.

## 2. Wiz MCP inventory (demo tenant)

```bash
# OAuth in the browser (default). Tokens stay in memory.
python3 scripts/spike/wiz_mcp_capture.py inventory

# Or a bearer token from an env var (never on the command line)
WIZ_MCP_TOKEN=... python3 scripts/spike/wiz_mcp_capture.py --auth bearer inventory
```

Endpoint defaults to `https://mcp.app.wiz.io` (verify: the path, and whether
regional or gov tenants differ). Override with `--url` or `WIZ_MCP_URL`.

## 3. Sample reads (demo tenant)

Write a plan file after reading `inventory.json`, using real tool names and
argument names from the schemas:

```json
[
  { "label": "vuln-findings-repo", "tool": "<tool from inventory>", "args": { } },
  { "label": "issues-critical",    "tool": "<tool from inventory>", "args": { } }
]
```

```bash
python3 scripts/spike/wiz_mcp_capture.py call plan.json --dry-run   # see allow/refuse
python3 scripts/spike/wiz_mcp_capture.py call plan.json
```

Aim the reads at the two correlation cases: the same CVE in two services with
one deployed, and a branch that differs from the default branch.

## 4. wizcli samples (demo repo)

```bash
scripts/spike/wizcli_capture.sh --help-only                       # help text only, no scan
evals/make-demo-repo.sh ../wiz-agent-skills-demo                  # SYNTHETIC demo repo, if not built yet
scripts/spike/wizcli_capture.sh --path ../wiz-agent-skills-demo --types dir,iac
```

wizcli normally reports scan results to the tenant, so use the demo tenant.

## 5. Analyze

```bash
python3 scripts/spike/analyze_captures.py spike/captures/<stamp>-calls spike/captures/<stamp>-wizcli
```

This prints key paths only, never values. Matches are found by keyword, so
read each one against the capture before copying it into `spike/FINDINGS.md`.
