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

## Wiz MCP (clear with `wiz_mcp_capture.py inventory` and sample reads)

| Item | Current assumption | Used in |
| --- | --- | --- |
| Endpoint | `https://mcp.app.wiz.io`, same for all tenants | `mcp/*`, installer `--url` default, wiz-core section 1 |
| Service-account header names | unknown; none written | `mcp/codex.config.toml` comments, `mcp/README.md` |
| Tool names | hints from prior art (list_issues, list_vulnerability_findings, ...) | `wiz-core/references/tool-map.md` |
| Read-only annotations (`readOnlyHint`, `destructiveHint`) | present and reliable | wiz-core section 3, `check_trace.py` T2 |
| Write tools exposed | unknown; none named | Codex `enabled_tools`, Claude Code `permissions.deny` (not written yet) |
| `discover` / `execute` pair | may exist | wiz-core sections 2 and 4, `check_trace.py` T4 |
| Paging style | unknown | tool-map.md |
| Toolsets (`?toolset=devops`) | may exist | quirks.md |
| Console link format | unknown | wiz-core section 7 (says so instead of building one) |
| OAuth token lifetime (~15 min) | field report | wiz-core section 6 |
| Findings default-branch only | field report | wiz-fix-findings, quirks.md |

## wizcli (clear with `wizcli_capture.sh`)

| Item | Current handling | Used in |
| --- | --- | --- |
| Syntax: `wizcli scan dir <path>` vs `wizcli dir scan --path` | detected from help text | `wizcli-scan.sh`, `.ps1` |
| JSON output flag (`--json-output-file`, `-o file,json`, `--format json`) | first one the help lists | same |
| No-publish option (`--no-publish`) | added if help lists it | same |
| Exit codes (findings above policy vs error) | JSON present = scan ran | same |
| Whether SAST and secrets need their own scan types | default `--types dir` | same |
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
| `discover`/`execute` is the main interface | Revisit T4, the cache fingerprint and core-8 |
| Service-account headers named | Add commented `env_http_headers` with real names; extend the installer's secret rules |
| Regional or gov endpoints differ | Document `--url` per region |
| wizcli syntax and flags | Narrow the scan scripts to the confirmed form; keep detection for older versions only if needed; replace the guessed help text in `tests/fixtures/wizcli/forms/` with captured help |
| wizcli exit codes | Map them in the scan scripts instead of relying on "JSON present" |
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
- `tests/wizcli-scan.sh` runs here (105 checks) against help-text fixtures
  written from what the scan scripts look for, not from real wizcli. A
  pass shows the script handles the forms it was written for, not that
  real wizcli prints them (verify with `wizcli_capture.sh`).
- `evals/make-demo-repo.sh` on macOS (bash 3.2, BSD sed and awk): written to
  avoid GNU-only flags, not run there. The demo services' `npm test` ran
  here on Node 22 only.
- `install.sh` on macOS (bash 3.2, BSD tools) and on Python 3.8-3.10 (no
  `tomllib`, so the TOML text fallback).
- Any live agent or tenant run.
