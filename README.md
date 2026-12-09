# wiz-agent-skills

Agent skills and config that connect a coding agent to the Remote Wiz MCP
Server, installed into your own repo so your team and CI agents share one setup.

**Status: Phase 1 internal alpha.** Two skills, two agents, not for customers
yet. Anything marked "verify" in this repo (Wiz tool names, wizcli flags, Wiz
header names, endpoint details, correlation fields) hasn't been checked against
a live tenant. The design is in [docs/SPEC.md](docs/SPEC.md); spike results are
in [spike/FINDINGS.md](spike/FINDINGS.md).

## Quick Start

Prerequisites:

- Claude Code or Codex installed.
- The Wiz MCP server enabled by a tenant admin (Settings > Tenant > AI Features),
  and a Wiz user with read-only access to the projects you care about.
- `wizcli` installed and authenticated, for `wiz-fix-findings`.
- `bash` and `python3` (3.8 or later) for `install.sh`, or PowerShell 5.1+
  for `install.ps1` (Windows; copies skills instead of linking them). The JSON
  validator needs Python 3.8+ on every platform.

```bash
git clone <this repo> wiz-agent-skills
cd /path/to/your-repo
/path/to/wiz-agent-skills/install.sh --dry-run          # show every change
/path/to/wiz-agent-skills/install.sh --agents claude,codex
```

Then approve and sign in to the `wiz` MCP server once per agent:

| Agent | Step |
| --- | --- |
| Claude Code | Approve the `wiz` server via `/mcp`, or run `claude mcp login wiz` |
| Codex | Trust this project in Codex, then run `codex mcp login wiz` |

Test prompt: "Use wiz-fix-findings to show the Wiz findings in this repo, ranked."

Installer options: `--project <dir>` (default: current directory),
`--agents claude,codex`, `--dry-run`, `--yes`, `--uninstall`, `--link` or
`--copy` (Claude Code skill folder; symlinks by default on macOS and Linux),
`--codex-home <dir>` (write the Codex MCP entry to `<dir>/config.toml` instead
of the repo, backing the file up first), `--url <endpoint>`.

## What Gets Installed

| Path | What | Agents |
| --- | --- | --- |
| `AGENTS.md` | Wiz rules between `wiz-agent-skills` markers; file created if missing | both |
| `CLAUDE.md` | `@AGENTS.md` import between markers; the rest untouched | Claude Code |
| `.agents/skills/wiz-core/`, `.agents/skills/wiz-fix-findings/` | Skills | both (Codex reads this folder) |
| `.claude/skills/wiz-*` | Symlinks (or copies) of the skills | Claude Code |
| `.mcp.json` | `mcpServers.wiz`, merged | Claude Code |
| `.codex/config.toml` | `[mcp_servers.wiz]` between markers, merged | Codex |
| `.gitignore` | `.wiz-agent/` (runtime state) | both |
| `.agents/wiz-skills.manifest.json` | Every file, block and key the installer owns | both |

`--uninstall` removes only what the manifest lists. `.mcp.json` keeps its
content but is rewritten with 2-space indentation. The installer stops, and
writes nothing, if it finds a `wiz` MCP entry it doesn't own that differs from
its own, a managed file you've edited, or a literal secret in a config it's
about to write.

## Agent Support (Phase 1)

| Agent | Tier | Entry file | MCP config | Skills | Status |
| --- | --- | --- | --- | --- | --- |
| Claude Code | 1 | `CLAUDE.md` imports `AGENTS.md` | `.mcp.json`, `type: http` | `.claude/skills/` linked to `.agents/skills/` | Loading confirmed live (2.1.340); Wiz sign-in not yet tested |
| Codex CLI | 1 | `AGENTS.md` (native) | `.codex/config.toml` (trusted projects only) | `.agents/skills/` | From Codex docs; verify live |

Tier 2 agents (Antigravity, Copilot, Cursor) come in a later phase.

Claude Code reads `AGENTS.md` on its own only when there is no `CLAUDE.md`. The
installer still adds the import, so it works on every version and alongside an
existing `CLAUDE.md`. If you've set project instructions to
`claude-md-and-agents-md`, `AGENTS.md` may load twice; that costs context but
nothing else.

## Skills

| Skill | Use it for |
| --- | --- |
| `wiz-core` | The MCP reference the other skill and the `AGENTS.md` rules point to: tool discovery, read-only checks, paging, correlation rules, JSON output and its validator |
| `wiz-fix-findings` | "Fix the Wiz findings in this repo": scan with wizcli, rank by proven Wiz context, fix in order, confirm with a rescan |

The skills are read-only in Wiz. They never call a Wiz write tool, and there is
no override. A clean local rescan is a local result, not a fix in Wiz.

## Data Handling

- MCP responses, scanner output and your code go to the model provider your
  agent uses, under your terms with that provider. Use only providers your
  organization has approved for this data.
- Customer-controlled fields (resource names, tags, descriptions) can reveal
  names, topology and identifiers. Treat transcripts, scanner output, shell
  logs, `.wiz-agent/` state, CI artifacts and PR bodies as sensitive.
- `.wiz-agent/` is gitignored, but CI can still upload it as an artifact. Keep
  retention short.
- `wizcli` normally reports each scan to your Wiz tenant. That's wizcli's own
  behaviour, not an MCP write.
- No file this repo writes holds a secret. Credentials come from the agent's
  own OAuth store or from environment variables. Secret findings are reported
  by type and location only.
- If your agent logs raw MCP data before a skill sees it, the skill can't
  redact it.

## Enforcement

Skills and `AGENTS.md` are guidance for the agent. The boundaries that matter
are enforced elsewhere: a read-only Wiz role, branch protection, and
least-privilege repo tokens. Where an agent can't enforce something, treat it
as best-effort.

## Repo Layout

```text
AGENTS.md, CLAUDE.md       templates for the managed blocks
install.sh, install.ps1    project installer
.agents/skills/            wiz-core, wiz-fix-findings
mcp/                       MCP config templates (Claude Code, Codex)
evals/                     prompts, deterministic assertions, run-evals.sh
tests/                     installer round-trip tests
scripts/spike/             Phase 1 feasibility spike helpers
```

## License

MIT
