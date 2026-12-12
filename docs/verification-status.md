# Verification Status

Everything Phase 1 builds on that hasn't been confirmed live. Each item is
marked "verify" where it's used. When a spike result comes in, update the
places listed and clear the mark.

Evidence labels: **live** (observed), **docs** (vendor docs, not run),
**guess** (prior art or reasonable assumption).

## Confirmed

| Item | Evidence |
| --- | --- |
| Claude Code: `@AGENTS.md` in `CLAUDE.md` between HTML comment markers | live, 2.1.340 |
| Claude Code: skill via relative symlink `.claude/skills/<name>` -> `../../.agents/skills/<name>` | live, 2.1.340 |
| Claude Code: `.mcp.json` `mcpServers.<name>` with `type: "http"` (shows "Pending approval") | live, 2.1.340 |

## Codex (docs; clear with `scripts/spike/check_agent_loading.sh`)

| Item | Used in |
| --- | --- |
| Reads `AGENTS.md` natively; 32 KiB combined cap | README, `AGENTS.md` size |
| Reads skills from `.agents/skills/`, follows symlinks; needs `name` and `description` | Skill layout, frontmatter |
| Project `.codex/config.toml` in trusted projects; `[mcp_servers.<name>]` with `url`, `bearer_token_env_var`, `http_headers`, `env_http_headers`, `enabled_tools`, `disabled_tools` | `mcp/codex.config.toml`, installer secret rules, next-step message |
| OAuth with `codex mcp login <name>` | Installer output, wiz-core section 1 |
| `codex exec --json` event names (`item.completed`, `mcp_tool_call`, `command_execution`, `agent_message`) | `evals/assertions/normalize_trace.py` |

## Copilot Cowork (docs; clear with an upload and a signed-in run)

From learn.microsoft.com, read 2026-12-12. `cowork/build_plugin.py` checks
the documented rules offline; nothing has been uploaded or run.

| Item | Current assumption | Used in |
| --- | --- | --- |
| Package accepted as built | docs: `manifest.json`, `color.png`, `outline.png`, `skills/` at the zip root; not yet run through `wiqd plugin validate --mode deep` or uploaded | `cowork/build_plugin.py` |
| `manifestVersion` 1.29: connectors URL-only, `mcpToolDescription` optional | docs (wiqd section); the v1.29 schema couldn't be fetched | `cowork/manifest.json` |
| Manifest field limits (name, description, developer name, URLs) | from the Teams app manifest; not checked against v1.29 | `build_plugin.py` `LIMITS` |
| Wiz OAuth supports Dynamic Client Registration with a client secret | unknown; the default connector has no authorization object and depends on it | `cowork/manifest.json`, cowork/README.md |
| OAuth client for `--oauth-reference-id` (Wiz endpoints, scopes `read:all offline_access`, PKCE) | from Wiz's Gemini Enterprise setup | cowork/README.md |
| Cowork tool confirmations | docs: required unless `readOnlyHint: true` and no `destructiveHint`; tools without annotations count as destructive | cowork/README.md, `skill-notes.md` |
| Cowork runs skill scripts | docs say `scripts/` are "executed", with no runtime described; wiz-core's scripts aren't needed there | `skill-notes.md` |
| No local file or repo access | docs (FAQ) | `wiz-fix-findings` left out of the package |

## Wiz MCP (clear with `wiz_mcp_capture.py inventory` and sample reads)

| Item | Current assumption | Used in |
| --- | --- | --- |
"docs" = stated on docs.wiz.io (captured 2026-12-09); still to confirm live.

| Item | Current assumption | Used in |
| --- | --- | --- |
| Endpoint | docs: `https://mcp.app.wiz.io`; member tenants `/tenant/<ID>`; no Wiz for Gov | `mcp/*`, installer `--url` default, wiz-core section 1 |
| Enablement | docs: Wiz MCP toggle at Settings > AI Features & Tokens, per tenant | README, wiz-core section 1, installer next steps |
| Service-account headers | docs: `Wiz-Client-Id`, `Wiz-Client-Secret`, `Wiz-DataCenter`; any missing or invalid one silently falls back to OAuth | `mcp/*service-account*`, installer `--auth`, `check-mcp-auth.sh` |
| Codex `env_http_headers` with an unset var | unknown (header probably dropped) | `check-mcp-auth.sh` guards it either way |
| Tool names and scopes | docs: tool catalog (210 tools, `read:*` scopes) | `wiz-core/references/tool-map.md` |
| Read-only annotations (`readOnlyHint`, `destructiveHint`) | unknown; documented `read:*` scopes are the fallback | wiz-core section 3, `check_trace.py` T2 |
| Write operations | docs: none in the tool catalog; Wiz skills can write (e.g. `create:penetration_test_findings`) | tool-map.md, wiz-core section 8 |
| `discover` / `execute` | docs: the default (gateway mode); `?mode=explicit` lists all tools | wiz-core sections 2-4, `check_trace.py` T4 |
| `execute` input key that names the operation | unknown | `check_trace.py` `EXECUTE_KEYS` |
| Paging style | unknown | tool-map.md |
| Toolsets | docs: `?toolset=threat_intel`; `devops` unconfirmed | quirks.md |
| Console link format | unknown | wiz-core section 7 (says so instead of building one) |
| OAuth token lifetime | docs: refresh token lasts Session Lifetime (default 30 days); the ~15 min report is unconfirmed | wiz-core section 6 |
| Findings default-branch only | field report; wizcli diff mode baselines on the default branch (docs) | wiz-fix-findings, quirks.md |

## wizcli (clear with `wizcli_capture.sh`)

| Item | Current handling | Used in |
| --- | --- | --- |
| Syntax | docs: v1 `wizcli scan dir <path>`; v0 `wizcli dir scan` is end of support. Detected from help; v0 warns | `wizcli-scan.sh`, `.ps1` |
| JSON output flag | docs: `--json-output-file` (v1); `-o`, `--format` kept as fallbacks | same |
| No-publish option | docs: `--no-publish`; added if help lists it | same |
| Output filter | docs: `--by-policy-hits` defaults to BLOCK; script adds `DISABLED` if help lists it. Whether it also filters `--json-output-file` content is unconfirmed | same |
| Exit codes | docs: 0 passed, 1 error, 2 invalid command, 3 auth, 4 policy failure; printed as `wizcli_meaning` | same |
| Scan types | docs: v1 `scan dir` covers SCA, SAST, IaC, secrets; `iac` folded into `dir` | same |
| Inline ignore syntax and ignore file name (`.wiz`?) | guessed patterns | `check_diff.py` D4 |

## Correlation Evidence (clear with the two correlation cases)

Every row in `wiz-core/references/correlation.md` "Evidence by Finding Type"
is a candidate. The schema's `evidence_field` list and the rank-order inputs
(internet-facing, toxic combination, KEV, exploit, first seen) depend on what
Wiz actually returns. See "Which Spike Results Change What" below.

## Demo Repo (clear with a wizcli scan of a build and the demo tenant)

Built by `evals/make-demo-repo.sh` from `evals/demo/`. Shape checked locally
(`check_demo.py`, in `run-evals.sh selftest`); nothing in it has been
scanned or seen by Wiz.

| Item | Current assumption | Used in |
| --- | --- | --- |
| wizcli's secret detector flags the canary (`PAYMENTS_API_KEY = 'wizfake_...'`) | unknown | fix-8, `evals/demo/README.md` |
| wizcli reports the lodash and other SCA findings from the lockfiles, the `exec` SAST bug and the Terraform misconfigurations | unknown | fix-1, fix-5, fix-10 |
| How Wiz links the deployed API image back to `services/api` (code-to-cloud mapping) | unknown | correlation cases 1 and 2, fix-1, fix-3 |
| Image ref in `services/api/k8s/deployment.yaml` | placeholder `registry.example.invalid`; set when deploying | demo tenant setup |

## Which Spike Results Change What

| Result | Change |
| --- | --- |
| MCP can't supply exact-match evidence for SCA (no lockfile path or artifact provenance) | Ship `wiz-fix-findings` with severity ranking and labeled enrichment (spec Phase 1 fallback); S1 already forces `unknown` context for non-exact matches, so the schema holds |
| Evidence field names differ | Update `correlation.md` and the schema's `evidence_field` enum |
| Real write-tool names | Add Codex `enabled_tools` (allow-list of read tools) and Claude Code `permissions.deny`; consider having the installer write them |
| No `readOnlyHint` annotations | wiz-core would refuse every tool; needs a documented read-only list instead |
| `execute` input shape | Set `EXECUTE_KEYS` in check_trace.py to the real key |
| Codex drops or keeps an unset `env_http_headers` var | Note it in `mcp/README.md`; the preflight stays either way |
| wizcli syntax and flags | Narrow the scan scripts to the confirmed form; keep detection for older versions only if needed; replace the guessed help text in `tests/fixtures/wizcli/forms/` with captured help |
| Codex check fails | Change the Codex rows of the agent matrix, the installer's Codex step and the next-step text |
| wizcli doesn't flag the canary | Change the demo's fake secret to an inert value shaped like a real key type, keep it in `canary.txt`, and update `check_demo.py` M6 |
| Wiz can't link the demo image to the repo | Correlation cases 1 and 2 fail on setup, not on the skill; fix the tenant setup first |

## Not Tested Here

- `install.ps1`, `wizcli-scan.ps1`, `validate-output.ps1`: never run
  (PowerShell wasn't available in the build environment). Bracket balance
  checked only.
- `tests/install-roundtrip.ps1`, `tests/wizcli-scan.ps1`,
  `tests/validate-output.ps1` (one per `.ps1` script, for Windows
  PowerShell 5.1 and pwsh 7) and the fake `tests/fixtures/wizcli/fake-wizcli.cmd`:
  never run. Checked only for ASCII-only text and bracket balance. Each
  test's first run is also the first run of the script it tests, so a
  failure can be in either.
- Known difference: `wizcli-scan.ps1` accepts `--types` in uppercase
  (`-notmatch` ignores case), while `wizcli-scan.sh` exits 2.
  `tests/wizcli-scan.ps1` expects exit 2, so that check should fail until
  the script is changed. Its `-o` flag match also ignores case (`-O` would
  match); the `.sh` match doesn't.
- `check-mcp-auth.ps1` and the `--auth` path of `install.ps1`: never run.
- `tests/wizcli-scan.sh` runs here (120 checks) against help-text fixtures
  written from what the scan scripts look for, not from real wizcli. A
  pass shows the script handles the forms it was written for, not that
  real wizcli prints them (verify with `wizcli_capture.sh`).
- `evals/make-demo-repo.sh` on macOS (bash 3.2, BSD sed and awk): written to
  avoid GNU-only flags, not run there. The demo services' `npm test` ran
  here on Node 22 only.
- `install.sh` on macOS (bash 3.2, BSD tools) and on Python 3.8-3.10 (no
  `tomllib`, so the TOML text fallback).
- `cowork/build_plugin.py` on Python 3.8-3.12 and on Windows: written for
  3.8+ with the standard library only, run here on 3.13 on Linux.
- Any live agent or tenant run.
