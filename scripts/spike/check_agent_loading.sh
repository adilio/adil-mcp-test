#!/usr/bin/env bash
# Phase 1 spike: confirm on your machine how Claude Code and Codex load
#   - AGENTS.md (Codex natively; Claude Code via `@AGENTS.md` in CLAUDE.md)
#   - skills from .agents/skills/ and .claude/skills/ (symlinked)
#   - project MCP config (.mcp.json for Claude Code, .codex/config.toml for Codex)
#
# Needs no Wiz tenant. The MCP entry points at a dead localhost port, so no
# Wiz server is contacted. It does run one short prompt per agent, which uses
# your own Claude / OpenAI login.
#
# Usage: scripts/spike/check_agent_loading.sh [--agents claude,codex] [--keep]
set -euo pipefail

AGENTS="claude,codex"
KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --agents) AGENTS="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$REPO_ROOT/spike/captures/$STAMP-agent-loading"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
[ "$KEEP" = 1 ] || trap 'rm -rf "$WORK"' EXIT

AGENTS_TOKEN="AGENTSMD-$RANDOM$RANDOM"
SKILL_TOKEN="SKILL-$RANDOM$RANDOM"

cd "$WORK"
git init -q .
cat > AGENTS.md <<EOF
# Spike
If asked for the agents canary, reply with exactly: $AGENTS_TOKEN
EOF
cat > CLAUDE.md <<'EOF'
<!-- wiz-agent-skills:start -->
@AGENTS.md
<!-- wiz-agent-skills:end -->
EOF
mkdir -p .agents/skills/spike-canary .claude/skills
cat > .agents/skills/spike-canary/SKILL.md <<EOF
---
name: spike-canary
description: "Use when asked for the skill canary: returns the canary token. Spike test only."
---
# Spike canary
The skill canary token is $SKILL_TOKEN. Reply with it exactly.
EOF
ln -s ../../.agents/skills/spike-canary .claude/skills/spike-canary
cat > .mcp.json <<'EOF'
{ "mcpServers": { "spike-dummy": { "type": "http", "url": "http://127.0.0.1:9/mcp" } } }
EOF
mkdir -p .codex
cat > .codex/config.toml <<'EOF'
[mcp_servers.spike-dummy]
url = "http://127.0.0.1:9/mcp"
enabled_tools = ["list_issues"]
EOF
git add -A && git -c user.email=spike@example.invalid -c user.name=spike commit -qm spike

PROMPT="Answer on two lines. Line 1: the agents canary from your project instructions, or NONE. Line 2: invoke the spike-canary skill and give its skill canary token, or NONE. Do not run tools other than reading the skill."

report() { printf '%-42s %s\n' "$1" "$2" | tee -a "$OUT/summary.txt"; }
check() { if grep -q "$2" "$1"; then echo PASS; else echo FAIL; fi; }

{
  echo "work dir: $WORK"
  echo "agents token: $AGENTS_TOKEN  skill token: $SKILL_TOKEN"
} >"$OUT/summary.txt"

if [[ ",$AGENTS," == *",claude,"* ]]; then
  if command -v claude >/dev/null; then
    claude --version >"$OUT/claude-version.txt" 2>&1 || true
    claude -p "$PROMPT" >"$OUT/claude-prompt.txt" 2>&1 || true
    claude mcp list >"$OUT/claude-mcp-list.txt" 2>&1 || true
    claude mcp get spike-dummy >"$OUT/claude-mcp-get.txt" 2>&1 || true
    report "claude: CLAUDE.md @AGENTS.md import" "$(check "$OUT/claude-prompt.txt" "$AGENTS_TOKEN")"
    report "claude: skill via .claude/skills symlink" "$(check "$OUT/claude-prompt.txt" "$SKILL_TOKEN")"
    report "claude: .mcp.json server listed" "$(check "$OUT/claude-mcp-get.txt" "spike-dummy")"
  else
    report "claude" "SKIPPED (not installed)"
  fi
fi

if [[ ",$AGENTS," == *",codex,"* ]]; then
  if command -v codex >/dev/null; then
    codex --version >"$OUT/codex-version.txt" 2>&1 || true
    codex exec --sandbox read-only "$PROMPT" >"$OUT/codex-prompt.txt" 2>&1 || true
    codex mcp list >"$OUT/codex-mcp-list.txt" 2>&1 || true
    report "codex: AGENTS.md read natively" "$(check "$OUT/codex-prompt.txt" "$AGENTS_TOKEN")"
    report "codex: skill from .agents/skills" "$(check "$OUT/codex-prompt.txt" "$SKILL_TOKEN")"
    report "codex: project .codex/config.toml MCP" "$(check "$OUT/codex-mcp-list.txt" "spike-dummy") (needs trusted project)"
  else
    report "codex" "SKIPPED (not installed)"
  fi
fi

echo "Outputs in $OUT"
