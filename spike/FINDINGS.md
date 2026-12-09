# Phase 1 Feasibility Spike: Findings

Status: **partial.** Agent docs are checked. Claude Code loading is confirmed
live. The Codex live check, the Wiz MCP inventory, wizcli output and
correlation evidence all wait on runs against your machine and demo tenant.

Evidence labels in this file:

- **live**: observed by running the agent or tool.
- **docs**: read in current vendor docs (Dec 9, 2026). Not yet run.
- **verify**: unconfirmed. Don't build on it until it's live.

## Gate Checklist

| Gate item | Status | Evidence |
| --- | --- | --- |
| Claude Code: `@AGENTS.md` import from CLAUDE.md, between HTML comment markers | Confirmed | live, Claude Code 2.1.340 |
| Claude Code: skill loaded through a `.claude/skills/<name>` symlink into `.agents/skills/` | Confirmed | live, 2.1.340 |
| Claude Code: `.mcp.json` `mcpServers.<name>` with `type: http` | Confirmed (server listed, pending approval) | live, 2.1.340 |
| Codex: AGENTS.md read natively | Docs only | docs; run `check_agent_loading.sh` |
| Codex: skills from `.agents/skills/` | Docs only | docs; run `check_agent_loading.sh` |
| Codex: project `.codex/config.toml` MCP entry | Docs only (trusted projects) | docs; run `check_agent_loading.sh` |
| OAuth sign-in to Wiz MCP on both agents | Not started | needs your tenant |
| Live Wiz MCP tool inventory | Not started | `wiz_mcp_capture.py inventory` |
| wizcli syntax and JSON output | Not started | `wizcli_capture.sh` |
| Correlation case 1: same CVE in two services, one deployed | Not started | needs tenant; demo repo: `evals/make-demo-repo.sh` (base) |
| Correlation case 2: branch differs from default branch | Not started | needs tenant; demo repo: `evals/make-demo-repo.sh --scenario branch` |

## 1. Agent Loading

### Claude Code

| Item | Finding | Evidence |
| --- | --- | --- |
| Skill folder | `.claude/skills/<name>/SKILL.md`, also found in parent directories up to the repo root and in nested `.claude/skills/` folders. **Does not read `.agents/skills/`**, so links or copies are required, as the spec says. | docs |
| Symlinked skills | Supported: "Claude Code reads `SKILL.md` from the target and loads the skill once." Confirmed with a relative symlink `.claude/skills/x -> ../../.agents/skills/x`. | docs + live |
| Frontmatter | All fields optional; `description` recommended. `name` defaults to the directory name. `description` + `when_to_use` truncated at 1,536 characters in the listing. Unknown fields ignored; invalid YAML loads the skill with no fields. | docs |
| AGENTS.md import | `@AGENTS.md` in CLAUDE.md. Relative to the importing file. Max depth 4. Not parsed inside code spans or fenced blocks. External imports (outside the working dir) show an approval dialog. Works between `<!-- -->` marker lines. | docs + live |
| Native AGENTS.md | Since v2.1.277 Claude Code reads AGENTS.md natively, but **only when no CLAUDE.md exists** in the working directory or above, unless the user sets project instructions to `claude-md-and-agents-md`. | docs |
| MCP config | `.mcp.json` at the project root, `mcpServers.<name>`, `type: "http"` (alias `streamable-http`), `url`, `headers`. A `url` without `type` is an error. | docs + live |
| Env expansion | `${VAR}` and `${VAR:-default}` in `url` and `headers`. An unset var loads with a warning and the literal text. | docs |
| Project server approval | Interactive approval required before using `.mcp.json` servers ("Pending approval" seen live). `enabledMcpjsonServers` in a committed `.claude/settings.json` is ignored in an untrusted folder. | docs + live |
| OAuth | `/mcp` in a session; `claude mcp login <name>` before non-interactive runs. | docs |
| Tool deny rules | `permissions.deny` takes `mcp__<server>__<tool>` or `mcp__<server>__*`. Deny wins over allow from any scope. `mcp__` rules with parentheses are skipped. | docs |

### Codex CLI

Docs at developers.openai.com/codex now redirect to learn.chatgpt.com/docs.
Some pages were read from partial text, so every Codex row stays **verify**
until `check_agent_loading.sh` runs on your machine.

| Item | Finding | Evidence |
| --- | --- | --- |
| Skill folder | `.agents/skills/` in every directory from cwd up to the repo root; user level `~/.agents/skills` (not `~/.codex/skills`); admin `/etc/codex/skills`. | docs (verify) |
| Symlinked skills | Supported; Codex follows the target. | docs (verify) |
| Frontmatter | `name` and `description` required. No length limit documented, but descriptions may be shortened and the initial skill list is capped at 2% of context (8,000 chars if unknown). | docs (verify) |
| AGENTS.md | Walks from the project root down to cwd; per directory `AGENTS.override.md`, then `AGENTS.md`, then `project_doc_fallback_filenames`. Combined cap `project_doc_max_bytes`, 32 KiB by default (the reference page states no default). | docs (verify) |
| MCP config | `~/.codex/config.toml`, **or project `.codex/config.toml` in trusted projects only**. `[mcp_servers.<name>]` with `url`, `bearer_token_env_var`, `http_headers`, `env_http_headers`, `enabled_tools`, `disabled_tools` (applied after enabled), `startup_timeout_sec` (10), `tool_timeout_sec` (60), `enabled`. | docs (verify) |
| OAuth | `codex mcp login <name>`, `--no-browser` for headless. No experimental flag mentioned. | docs (verify) |

## 2. Differences From the Spec's Agent Matrix

1. **Codex project MCP config exists.** The spec puts Codex's MCP entry in
   `~/.codex/config.toml` with project-level config marked verify, and install
   step 7 touches the home folder. Docs say a project `.codex/config.toml`
   works in trusted projects. Proposal: a project install writes
   `.codex/config.toml` in the repo (merged and in the manifest) and tells the
   user to trust the project. It touches `~/.codex/config.toml` only on
   explicit request. **Decided:** a project install writes `.codex/config.toml`
   and prints the trust and login step; `~/.codex/config.toml` only with
   `--codex-home`, backed up first. Built in `install.sh` and `install.ps1`.
2. **Codex skill folder confirmed in docs as `.agents/skills/`.** This clears
   the spec's "verify" once it's confirmed live. The user-level path for a
   future `--global` is `~/.agents/skills`, not `~/.codex/skills`.
3. **Claude Code reads AGENTS.md natively, but only without a CLAUDE.md.** The
   `@AGENTS.md` import still matters: it works on every version and when a
   CLAUDE.md exists. If a user sets `claude-md-and-agents-md` and also has
   the import, AGENTS.md may load twice. That costs context but doesn't break
   anything. Note it in the README.
4. **Project MCP servers need approval in both agents.** Claude Code prompts
   per project; Codex needs a trusted project. This affects the
   "under 10 minutes" goal and headless runs. The install output should print
   the approval and login step per agent (`/mcp` or `claude mcp login wiz`;
   `codex mcp login wiz`).
5. **Enforcement hooks exist in both agents.** Codex `enabled_tools` is an
   allow-list; Claude Code `permissions.deny` blocks named MCP tools. Both
   can back the "No Wiz writes" row of the guidance and enforcement table
   once the live inventory gives real write-tool names. Claude Code has no
   deny-all-then-allow (deny always wins), so it needs an explicit list of
   write tools.
6. **Frontmatter:** keep both `name` and `description` (Codex requires both)
   and keep descriptions well under 1,536 characters, since Codex shortens
   long ones.
7. **AGENTS.md size:** Codex stops at 32 KiB combined, so the Wiz section must
   stay small. The spec's section is about 1.5 KB.
8. **Service-account headers:** both agents can supply headers from env vars
   (Claude Code `${VAR}` in `headers`; Codex `env_http_headers` or
   `bearer_token_env_var`). The Wiz header names are still unknown (verify).

## 3. Wiz Remote MCP Server

Pending `wiz_mcp_capture.py inventory`. From docs.wiz.io (captured
2026-12-09), still to confirm live:

- Endpoint `https://mcp.app.wiz.io`; member tenants `/tenant/<TENANT_ID>`.
  Not offered on Wiz for Gov.
- Enabled per tenant with the Wiz MCP toggle at Settings > AI Features &
  Tokens.
- OAuth endpoints `/oauth2/authorize` and `/oauth2/token`, scopes
  `read:all offline_access`, PKCE (from the Gemini Enterprise setup).
- Service-account headers `Wiz-Client-Id`, `Wiz-Client-Secret`,
  `Wiz-DataCenter`; a missing or invalid one silently falls back to OAuth.
- Gateway mode by default (`discover`, `execute`); `?mode=explicit` lists
  every tool. Toolset `?toolset=threat_intel`.
- Tool catalog: 210 tools across 23 domains, each with `read:*` scopes.

To fill in from the capture:

- [ ] Tool count and names in explicit mode; what `discover` returns and the
      `execute` input shape in gateway mode
- [ ] Which tools carry `readOnlyHint` / `destructiveHint` annotations
- [ ] Any write operations reachable (names only), including through skills
- [ ] Paging style (MCP cursor vs. tool-level `first`/`after`)
- [ ] Server `instructions` text
- [ ] Codex behaviour when an `env_http_headers` variable is unset

## 4. wizcli

Pending `wizcli_capture.sh`. Unknown until captured (verify):

Docs (2026-12-09) answer most of these; confirm against real help text:

- [x] Subcommand order: v1 `wizcli scan dir`; v0 `wizcli dir scan` is end of support (docs)
- [x] JSON output flag: `--json-output-file` (docs)
- [x] No-publish option: `--no-publish` (docs)
- [x] Exit codes: 0 passed, 1 error, 2 invalid command, 3 auth, 4 policy failure (docs)
- [x] SAST and secrets: part of `scan dir` (docs); SAST needs `git` and Wiz Code (Full)
- [ ] Whether `--by-policy-hits` also filters the `--json-output-file` content

## 5. Correlation Evidence

Fill from `analyze_captures.py` output, then confirm each row by reading the
capture. Spec: Finding Identity and Correlation.

| Finding type | Candidate field | In wizcli output | In Wiz MCP output | Usable for an exact match? |
| --- | --- | --- | --- | --- |
| SCA | repo | | | |
| SCA | manifest or lockfile path | | | |
| SCA | ecosystem | | | |
| SCA | package, version | | | |
| SCA | dependency path | | | |
| SCA | vulnerability ID | | | |
| SCA | deployed artifact provenance | | | |
| SAST | repo, revision | | | |
| SAST | rule, path | | | |
| SAST | scanner fingerprint | | | |
| IaC | repo, revision | | | |
| IaC | resource address, module path | | | |
| IaC | cloud resource mapping | | | |
| Secrets | repo, revision, location, type | | | |
| Container | image digest | | | |
| Container | package, version | | | |
| Container | workload identity, observed deployment | | | |
| Rank | internet facing, toxic combination, KEV, exploit, first seen | | | |

### Case results

- **Same CVE in two services, one deployed:** _pending_
- **Branch differs from default branch:** _pending_

If the MCP can't supply the evidence for an exact match, `wiz-fix-findings`
ships with severity ranking and clearly labeled enrichment (spec, Phase 1).

## Sources

- Claude Code: code.claude.com/docs/en/skills, /memory, /mcp, /permissions
- Codex: learn.chatgpt.com/docs/build-skills, /docs/extend/mcp,
  /docs/config-file/config-reference, /docs/agent-configuration/agents-md
- Wiz MCP (third-party): docs.aembit.io (Wiz MCP server page),
  aws.github.io/tools-for-devops-agent/connectors/wiz
