# Installer Reference

`install.sh` (macOS, Linux) and `install.ps1` (Windows) install the Phase 1
skills and config into a repo. Both use the same options, conflict rules and
manifest format.

## How a Run Works

1. **Read** the manifest (`.agents/wiz-skills.manifest.json`) if there is one.
2. **Plan** every change: files to create, update or remove, marker blocks,
   MCP entries, links. All conflict and secret checks happen here.
3. **Stop** on the first problem, before anything is written.
4. **Show** the plan. `--dry-run` also shows a diff for every edited file, and
   ends here.
5. **Ask** before writing, unless `--yes`. Without a terminal and without
   `--yes`, it stops.
6. **Apply**: removals, then backups, then writes, then links, then the
   manifest.
7. **Print** each agent's approval and sign-in step.

A reinstall with nothing to change writes nothing, not even the manifest
timestamp.

## Options

| Option | Default | Notes |
| --- | --- | --- |
| `--project DIR` | current directory | Refuses to install into this source repo |
| `--agents LIST` | manifest's agents, else agents on PATH, else ask | `claude`, `codex` or both |
| `--dry-run` | off | Writes nothing |
| `--yes` | off | Needed for non-interactive runs |
| `--uninstall` | off | Needs a manifest |
| `--link` / `--copy` | `link` (sh), `copy` (ps1) | Only affects `.claude/skills/` |
| `--codex-home [DIR]` | off; `DIR` defaults to `$CODEX_HOME` or `~/.codex` | Writes the Codex entry outside the repo; backs the file up first |
| `--url URL` | `https://mcp.app.wiz.io` | Must be `https://`, with no credentials or credential-like query parameters. `?mode=explicit` and `/tenant/<ID>` are allowed |
| `--auth MODE` | manifest's, else `oauth` | `oauth` or `service-account`. Service account writes headers that reference `WIZ_MCP_CLIENT_ID`, `WIZ_MCP_CLIENT_SECRET`, `WIZ_MCP_DATA_CENTER` (`${VAR}` in `.mcp.json`, `env_http_headers` in Codex); recorded in the manifest as `auth` |

`--global` and `--update` from the spec are not part of Phase 1.

## What It Owns

| Item | How it's tracked | Edit detection |
| --- | --- | --- |
| Skill files | `file` entries with SHA-256 | File hash differs from the manifest |
| `.claude/skills/<skill>` links | `link` entries with the link target | Link points elsewhere |
| `AGENTS.md`, `CLAUDE.md` blocks | `block` entries (marker `wiz-agent-skills`) | Hash of the block, markers included |
| `.gitignore` block | `block` entry | Same |
| `.codex/config.toml` (or home config) block | `block` entry; absolute path when outside the repo | Same |
| `.mcp.json` `mcpServers.wiz` | `json_key` entry with the hash of the canonical JSON value | Value hash differs |

Everything outside the markers, and every other key in `.mcp.json`, belongs to
you and is never changed. `.mcp.json` keeps its content but is rewritten with
2-space indentation.

### Marker Blocks

```markdown
<!-- wiz-agent-skills:start (managed by install.sh; edit outside this block) -->
...
<!-- wiz-agent-skills:end -->
```

```toml
# wiz-agent-skills:start (managed by install.sh; edit outside this block)
[mcp_servers.wiz]
url = "https://mcp.app.wiz.io"
# wiz-agent-skills:end
```

A block is appended at the end of an existing file, after a blank line if the
file doesn't already end with one. Uninstall removes the block and that blank
line. A file the installer created is deleted when only whitespace is left.

## Conflict Rules

| Situation | Install | Uninstall |
| --- | --- | --- |
| Managed item unchanged | Updated if the source changed | Removed |
| Managed item edited since install | **Stop** | Left in place, reported |
| File exists, not in the manifest, identical to source | Adopted, reported | (now managed) |
| File exists, not in the manifest, different | **Stop** | n/a |
| Marker block exists without a manifest entry, identical | Adopted, reported | (now managed) |
| Marker block exists without a manifest entry, different | **Stop** | n/a |
| Broken or repeated markers | **Stop** | Left in place, reported |
| `wiz` MCP entry not ours, identical to ours | Left in place, reported, not managed | Left in place |
| `wiz` MCP entry not ours, different | **Stop** | n/a |
| `.mcp.json` not valid JSON | **Stop** | Left in place |
| Codex config not valid TOML, or `mcp_servers` is an inline table | **Stop** | n/a |
| `.wiz-agent/` already in `.gitignore` | No block added | n/a |
| Item no longer needed (agent dropped, link mode changed) | Removed if unchanged, else reported | n/a |

`install.sh` validates TOML with Python's `tomllib` (3.11+); on older Python
it falls back to text rules. `install.ps1` always uses text rules.

## Secret Refusal

Before writing any MCP config, the installer checks the entry it's about to
write and refuses:

- any `headers` value in `.mcp.json` that isn't an env var reference
  (`${VAR}` or `Bearer ${VAR}`);
- `bearer_token` or `http_headers` in the Codex block (use
  `bearer_token_env_var` or `env_http_headers`, which name env vars), or an
  `env_http_headers` value that isn't an env var name;
- a URL with user info or a credential-like query parameter;
- anything that looks like a JWT, bearer token, cloud access key, private key
  or `secret = "..."` style value.

The message names the rule, never the value.

## Manifest Format

```json
{
  "schema": "wiz-agent-skills/manifest/v1",
  "version": "0.1.0-alpha.1",
  "source_commit": "<git commit of this repo, or unknown>",
  "installed_at": "2026-12-09T05:00:00Z",
  "agents": ["claude", "codex"],
  "link_mode": "link",
  "url": "https://mcp.app.wiz.io",
  "entries": [
    { "kind": "file", "path": ".agents/skills/wiz-core/SKILL.md", "sha256": "..." },
    { "kind": "link", "path": ".claude/skills/wiz-core", "target": "../../.agents/skills/wiz-core" },
    { "kind": "block", "path": "AGENTS.md", "marker": "wiz-agent-skills", "sha256": "...", "created_file": true, "separator_added": false },
    { "kind": "json_key", "path": ".mcp.json", "key": "mcpServers.wiz", "sha256": "...", "created_file": false }
  ]
}
```

Paths are relative to the repo, except a Codex config outside it
(`--codex-home`), which is absolute. Hashes are SHA-256 of the exact bytes
(blocks: the block's lines, markers included; JSON keys: the value serialized
with sorted keys and no spaces).

## Exit Codes

| Code | Meaning |
| --- | --- |
| 0 | Done, nothing to do, dry run, or you declined at the prompt |
| 1 | Stopped by a conflict, a check, or a missing manifest on uninstall |
| 2 | Usage error |

## Tested

`tests/install-roundtrip.sh` runs 53 checks in throwaway repos: dry run
writes nothing; install, reinstall (no change) and uninstall (repo restored);
existing `CLAUDE.md` and `AGENTS.md` content kept; conflicting `.mcp.json`
and Codex entries; inline TOML tables; unmanaged skill files and marker
blocks; edited files, blocks and entries; secrets in `--url` and templates;
identical pre-existing entries; `--copy`/`--link` switches; dropping an
agent; `--codex-home` with backup and restore.

`tests/install-roundtrip.ps1` ports the key cases to `install.ps1` for
Windows PowerShell 5.1 and pwsh 7: dry run, install, reinstall, uninstall,
existing `CLAUDE.md`, conflicting `.mcp.json` and Codex entries, edited
files, blocks and entries, literal secrets, `--codex-home` and the `--copy`
default. It hasn't been run yet.

`install.ps1` has not been run yet (no PowerShell in the build environment).
It needs the same round trip on Windows before the alpha gate.
