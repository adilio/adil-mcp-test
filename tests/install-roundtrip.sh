#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # checks are eval'd strings
# Round-trip tests for install.sh in throwaway repos. No network, no agents,
# no Wiz tenant. Usage: tests/install-roundtrip.sh
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
INSTALL="$SRC/install.sh"
# pwd -P: on macOS mktemp gives /var/..., which git reports as /private/var/...
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/       /'; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# Snapshot every path, symlink target, mode and content hash (outside .git).
# .mcp.json is compared by parsed content: the installer re-serializes it with
# 2-space indentation, so byte equality isn't expected.
# Portable (GNU and BSD/macOS) file mode and SHA-256.
fmode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
fsha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
snap() {
  (cd "$1" && find . -path ./.git -prune -o -print | LC_ALL=C sort | while IFS= read -r p; do
    if [ -L "$p" ]; then echo "L $p -> $(readlink "$p")"
    elif [ "$p" = ./.mcp.json ]; then echo "J $p $(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), sort_keys=True))' "$p")"
    elif [ -f "$p" ]; then echo "F $p $(fmode "$p") $(fsha "$p")"
    elif [ -d "$p" ]; then echo "D $p"; fi
  done)
}

new_repo() {
  local d="$T/$1"
  mkdir -p "$d" && git -C "$d" init -q
  printf '# Demo\n' >"$d/README.md"
  printf 'node_modules/\n' >"$d/.gitignore"
  printf '# Team notes\n\nKeep this line.\n' >"$d/CLAUDE.md"
  printf '{\n  "mcpServers": {\n    "other": { "type": "http", "url": "https://other.example.invalid/mcp" }\n  }\n}\n' >"$d/.mcp.json"
  echo "$d"
}

run() { (cd "$1" && shift && "$INSTALL" "$@") >"$T/out.txt" 2>&1; }

echo "1. dry run, install, reinstall, uninstall"
R="$(new_repo r1)"
before="$(snap "$R")"
run "$R" --agents claude,codex --dry-run; rc=$?
check "dry run exits 0" '[ $rc = 0 ]'
check "dry run writes nothing" '[ "$(snap "$R")" = "$before" ]'
check "dry run shows the plan" 'grep -q "create   .agents/skills/wiz-core/SKILL.md" "$T/out.txt"'
check "dry run shows a diff for CLAUDE.md" 'grep -q "+@AGENTS.md" "$T/out.txt"'

run "$R" --agents claude,codex </dev/null; rc=$?
check "no terminal and no --yes stops" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

run "$R" --agents claude,codex --yes; rc=$?
check "install exits 0" '[ $rc = 0 ]' || cat "$T/out.txt"
check "skills copied" '[ -f "$R/.agents/skills/wiz-core/SKILL.md" ] && [ -f "$R/.agents/skills/wiz-fix-findings/SKILL.md" ]'
check "scripts stay executable" '[ -x "$R/.agents/skills/wiz-core/scripts/validate-output.sh" ] && [ -x "$R/.agents/skills/wiz-fix-findings/scripts/wizcli-scan.sh" ]'
check "claude skill symlink" '[ "$(readlink "$R/.claude/skills/wiz-core")" = "../../.agents/skills/wiz-core" ] && [ -f "$R/.claude/skills/wiz-core/SKILL.md" ]'
check "AGENTS.md created with block" 'grep -q "^<!-- wiz-agent-skills:start" "$R/AGENTS.md" && grep -q "wiz-fix-findings" "$R/AGENTS.md"'
check "CLAUDE.md keeps user content" 'grep -q "Keep this line." "$R/CLAUDE.md" && grep -qx "@AGENTS.md" "$R/CLAUDE.md"'
check ".mcp.json keeps other server and adds wiz" 'python3 -c "import json,sys; d=json.load(open(sys.argv[1]))[\"mcpServers\"]; sys.exit(0 if d[\"other\"][\"url\"].startswith(\"https://other\") and d[\"wiz\"]=={\"type\":\"http\",\"url\":\"https://mcp.app.wiz.io\"} else 1)" "$R/.mcp.json"'
check "codex config is valid TOML with wiz" 'python3 -c "import tomllib,sys; d=tomllib.load(open(sys.argv[1],\"rb\")); sys.exit(0 if d[\"mcp_servers\"][\"wiz\"]=={\"url\":\"https://mcp.app.wiz.io\"} else 1)" "$R/.codex/config.toml"'
check ".gitignore ignores .wiz-agent/ and .env.wiz" 'grep -qx ".wiz-agent/" "$R/.gitignore" && grep -qx ".env.wiz" "$R/.gitignore" && grep -qx "node_modules/" "$R/.gitignore"'
check "manifest written" 'python3 -c "import json,sys; m=json.load(open(sys.argv[1])); sys.exit(0 if m[\"schema\"]==\"wiz-agent-skills/manifest/v1\" and len(m[\"entries\"])>10 else 1)" "$R/.agents/wiz-skills.manifest.json"'
check "next steps printed" 'grep -q "approve the wiz server via /mcp, or run \`claude mcp login wiz\`" "$T/out.txt" && grep -q "trust this project in Codex, then run \`codex mcp login wiz\`" "$T/out.txt"'
check "no secrets in written configs" '! grep -qiE "secret|token|bearer" "$R/.mcp.json"'

after="$(snap "$R")"
run "$R" --yes; rc=$?
check "reinstall exits 0 and changes nothing" '[ $rc = 0 ] && [ "$(snap "$R")" = "$after" ] && grep -q "nothing to change" "$T/out.txt"'

run "$R" --uninstall --dry-run; rc=$?
check "uninstall dry run writes nothing" '[ $rc = 0 ] && [ "$(snap "$R")" = "$after" ]'
run "$R" --uninstall --yes; rc=$?
check "uninstall exits 0" '[ $rc = 0 ]'
check "uninstall restores the repo exactly" '[ "$(snap "$R")" = "$before" ]' || diff <(echo "$before") <(snap "$R")
run "$R" --uninstall --yes; rc=$?
check "second uninstall stops (no manifest)" '[ $rc = 1 ]'

echo "2. conflicts stop with nothing written"
R="$(new_repo r2)"
python3 - "$R/.mcp.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["mcpServers"]["wiz"]={"type":"http","url":"https://gateway.example.invalid/wiz"}; json.dump(d,open(sys.argv[1],"w"))
PY
before="$(snap "$R")"
run "$R" --agents claude,codex --yes; rc=$?
check "conflicting .mcp.json wiz entry stops" '[ $rc = 1 ] && grep -q "different .wiz. server entry" "$T/out.txt"'
check "nothing written on conflict" '[ "$(snap "$R")" = "$before" ]'

R="$(new_repo r3)"; mkdir -p "$R/.codex"
printf '[mcp_servers.wiz]\nurl = "https://elsewhere.example.invalid"\n' >"$R/.codex/config.toml"
before="$(snap "$R")"
run "$R" --agents codex --yes; rc=$?
check "conflicting codex wiz entry stops" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

R="$(new_repo r4)"; mkdir -p "$R/.codex"
printf 'mcp_servers = { other = { url = "https://other.example.invalid" } }\n' >"$R/.codex/config.toml"
before="$(snap "$R")"
run "$R" --agents codex --yes; rc=$?
check "inline mcp_servers table stops (would be invalid TOML)" '[ $rc = 1 ] && grep -q "invalid TOML" "$T/out.txt" && [ "$(snap "$R")" = "$before" ]'

R="$(new_repo r5)"; mkdir -p "$R/.agents/skills/wiz-core"; printf 'mine\n' >"$R/.agents/skills/wiz-core/SKILL.md"
before="$(snap "$R")"
run "$R" --agents codex --yes; rc=$?
check "unmanaged existing skill file stops" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

R="$(new_repo r6)"; printf '<!-- wiz-agent-skills:start -->\nhand-made\n<!-- wiz-agent-skills:end -->\n' >"$R/AGENTS.md"
before="$(snap "$R")"
run "$R" --agents codex --yes; rc=$?
check "unowned marker block stops" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

echo "3. edits to managed files"
R="$(new_repo r7)"
run "$R" --agents claude,codex --yes
printf '\nmy tweak\n' >>"$R/.agents/skills/wiz-core/references/quirks.md"
before="$(snap "$R")"
run "$R" --yes; rc=$?
check "edited managed file stops reinstall" '[ $rc = 1 ] && grep -q "was edited since install" "$T/out.txt" && [ "$(snap "$R")" = "$before" ]'
run "$R" --uninstall --yes; rc=$?
check "uninstall leaves the edited file and reports it" '[ $rc = 0 ] && [ -f "$R/.agents/skills/wiz-core/references/quirks.md" ] && grep -q "left in place (edited since install): .agents/skills/wiz-core/references/quirks.md" "$T/out.txt"'
check "uninstall removed the rest" '[ ! -e "$R/.agents/skills/wiz-core/SKILL.md" ] && [ ! -e "$R/.claude" ] && [ ! -e "$R/.codex" ] && [ ! -e "$R/AGENTS.md" ]'

R="$(new_repo r8)"
run "$R" --agents claude --yes
sed 's/Ask before committing./Commit freely./' "$R/AGENTS.md" >"$T/agents.tmp" && cat "$T/agents.tmp" >"$R/AGENTS.md"
before="$(snap "$R")"
run "$R" --yes; rc=$?
check "edited AGENTS.md block stops reinstall" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

R="$(new_repo r9)"
run "$R" --agents claude --yes
python3 - "$R/.mcp.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["mcpServers"]["wiz"]["url"]="https://changed.example.invalid"; json.dump(d,open(sys.argv[1],"w"),indent=2)
PY
before="$(snap "$R")"
run "$R" --yes; rc=$?
check "edited wiz entry stops reinstall" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

echo "4. secrets are refused"
R="$(new_repo r10)"; before="$(snap "$R")"
run "$R" --agents claude,codex --yes --url "https://mcp.app.wiz.io/?token=abcdef123456"; rc=$?
check "credential in --url refused" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'
run "$R" --agents claude,codex --yes --url "https://user:pw@mcp.app.wiz.io"; rc=$?
check "userinfo in --url refused" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'
FAKE="$T/src-copy"; mkdir -p "$FAKE"; cp -a "$SRC/." "$FAKE/"
python3 - "$FAKE/mcp/claude.mcp.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["mcpServers"]["wiz"]["headers"]={"Authorization":"Bearer synthetic-not-a-real-token-123456"}; json.dump(d,open(sys.argv[1],"w"))
PY
(cd "$R" && "$FAKE/install.sh" --agents claude --yes) >"$T/out.txt" 2>&1; rc=$?
check "literal header in claude template refused" '[ $rc = 1 ] && grep -q "refusing to write a literal secret" "$T/out.txt" && ! grep -q "synthetic-not-a-real" "$T/out.txt" && [ "$(snap "$R")" = "$before" ]'
cp "$SRC/mcp/claude.mcp.json" "$FAKE/mcp/claude.mcp.json"
python3 - "$FAKE/mcp/claude.mcp.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["mcpServers"]["wiz"]["headers"]={"Authorization":"Bearer ${WIZ_MCP_TOKEN}"}; json.dump(d,open(sys.argv[1],"w"))
PY
(cd "$R" && "$FAKE/install.sh" --agents claude --yes --dry-run) >"$T/out.txt" 2>&1; rc=$?
check "env-var header reference allowed" '[ $rc = 0 ]'
printf '\nbearer_token = "synthetic-not-a-real-token"\n' >>"$FAKE/mcp/codex.config.toml"
(cd "$R" && "$FAKE/install.sh" --agents codex --yes) >"$T/out.txt" 2>&1; rc=$?
check "literal bearer_token in codex template refused" '[ $rc = 1 ] && [ "$(snap "$R")" = "$before" ]'

echo "5. identical pre-existing entries, link/copy switch, agent change"
R="$(new_repo r11)"
python3 - "$R/.mcp.json" <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["mcpServers"]["wiz"]={"type":"http","url":"https://mcp.app.wiz.io"}; json.dump(d,open(sys.argv[1],"w"),indent=2)
PY
run "$R" --agents claude --yes; rc=$?
check "identical unowned wiz entry left in place" '[ $rc = 0 ] && grep -q "identical wiz entry the installer doesn.t own" "$T/out.txt"'
run "$R" --uninstall --yes
check "uninstall keeps the pre-existing wiz entry" 'grep -q "mcp.app.wiz.io" "$R/.mcp.json"'

R="$(new_repo r12)"; before="$(snap "$R")"
run "$R" --agents claude --copy --yes; rc=$?
check "--copy makes real folders" '[ $rc = 0 ] && [ -d "$R/.claude/skills/wiz-core" ] && [ ! -L "$R/.claude/skills/wiz-core" ] && [ -f "$R/.claude/skills/wiz-core/SKILL.md" ]'
run "$R" --link --yes; rc=$?
check "switch to --link replaces copies with links" '[ $rc = 0 ] && [ -L "$R/.claude/skills/wiz-core" ]' || cat "$T/out.txt"
run "$R" --copy --yes; rc=$?
check "switch back to --copy" '[ $rc = 0 ] && [ ! -L "$R/.claude/skills/wiz-core" ] && [ -f "$R/.claude/skills/wiz-fix-findings/SKILL.md" ]' || cat "$T/out.txt"
run "$R" --agents codex --yes; rc=$?
check "dropping claude removes its parts only" '[ $rc = 0 ] && [ ! -e "$R/.claude" ] && ! grep -q "AGENTS.md" "$R/CLAUDE.md" && grep -q "Keep this line." "$R/CLAUDE.md" && [ -f "$R/.codex/config.toml" ] && ! grep -q "\"wiz\"" "$R/.mcp.json"'
run "$R" --uninstall --yes
check "uninstall after switches restores the repo" '[ "$(snap "$R")" = "$before" ]' || diff <(echo "$before") <(snap "$R")

echo "6. --codex-home"
R="$(new_repo r13)"; CH="$T/codex-home"; mkdir -p "$CH"
printf 'model = "synthetic-model"\n\n[mcp_servers.other]\nurl = "https://other.example.invalid"\n' >"$CH/config.toml"
cp "$CH/config.toml" "$T/codex-orig.toml"
run "$R" --agents codex --codex-home "$CH" --yes; rc=$?
check "--codex-home install exits 0" '[ $rc = 0 ]' || cat "$T/out.txt"
check "home config backed up first" 'ls "$CH"/config.toml.wiz-skills-backup-* >/dev/null 2>&1 && cmp -s "$CH"/config.toml.wiz-skills-backup-* "$T/codex-orig.toml"'
check "home config keeps other settings and gains wiz" 'python3 -c "import tomllib,sys; d=tomllib.load(open(sys.argv[1],\"rb\")); sys.exit(0 if d[\"model\"]==\"synthetic-model\" and \"other\" in d[\"mcp_servers\"] and \"wiz\" in d[\"mcp_servers\"] else 1)" "$CH/config.toml"'
check "repo .codex/config.toml not written" '[ ! -e "$R/.codex" ]'
check "codex-home next step" 'grep -q "Codex: run \`codex mcp login wiz\`" "$T/out.txt"'
run "$R" --uninstall --yes; rc=$?
check "uninstall restores home config" '[ $rc = 0 ] && cmp -s "$CH/config.toml" "$T/codex-orig.toml"'

echo "7. existing AGENTS.md without trailing blank line"
R="$(new_repo r14)"; printf '# Agents\nUse tabs.' >"$R/AGENTS.md"
run "$R" --agents codex --yes; rc=$?
check "block appended after a separator" '[ $rc = 0 ] && [ "$(sed -n 2p "$R/AGENTS.md")" = "Use tabs." ] && [ -z "$(sed -n 3p "$R/AGENTS.md")" ] && grep -q "^<!-- wiz-agent-skills:start" "$R/AGENTS.md"'
run "$R" --uninstall --yes
check "uninstall leaves original text (plus final newline)" '[ "$(cat "$R/AGENTS.md")" = "$(printf "# Agents\nUse tabs.")" ]'

echo "8. --auth service-account"
R="$(new_repo r15)"; before="$(snap "$R")"
run "$R" --agents claude,codex --auth service-account --yes; rc=$?
check "service-account install exits 0" '[ $rc = 0 ]' || cat "$T/out.txt"
check ".mcp.json headers are the three env var references" 'python3 -c "import json,sys; w=json.load(open(sys.argv[1]))[\"mcpServers\"][\"wiz\"]; sys.exit(0 if w[\"headers\"]=={\"Wiz-Client-Id\":\"\${WIZ_MCP_CLIENT_ID}\",\"Wiz-Client-Secret\":\"\${WIZ_MCP_CLIENT_SECRET}\",\"Wiz-DataCenter\":\"\${WIZ_MCP_DATA_CENTER}\"} else 1)" "$R/.mcp.json"'
check "codex env_http_headers names the env vars" 'python3 -c "import tomllib,sys; w=tomllib.load(open(sys.argv[1],\"rb\"))[\"mcp_servers\"][\"wiz\"]; sys.exit(0 if w[\"env_http_headers\"]=={\"Wiz-Client-Id\":\"WIZ_MCP_CLIENT_ID\",\"Wiz-Client-Secret\":\"WIZ_MCP_CLIENT_SECRET\",\"Wiz-DataCenter\":\"WIZ_MCP_DATA_CENTER\"} and \"http_headers\" not in w else 1)" "$R/.codex/config.toml"'
check "manifest records auth" 'python3 -c "import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))[\"auth\"]==\"service-account\" else 1)" "$R/.agents/wiz-skills.manifest.json"'
check "service-account next steps, no login step" 'grep -q "WIZ_MCP_CLIENT_ID, WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER" "$T/out.txt" && grep -q "check-mcp-auth.sh" "$T/out.txt" && ! grep -q "mcp login" "$T/out.txt"'
run "$R" --yes; rc=$?
check "rerun without --auth keeps service-account (no change)" '[ $rc = 0 ] && grep -q "WIZ_MCP_CLIENT_ID" "$R/.mcp.json" && grep -q "env_http_headers" "$R/.codex/config.toml"'
run "$R" --auth oauth --yes; rc=$?
check "switch to oauth drops the headers" '[ $rc = 0 ] && ! grep -q "WIZ_MCP" "$R/.mcp.json" && ! grep -q "^env_http_headers" "$R/.codex/config.toml" && grep -q "mcp login" "$T/out.txt"'
run "$R" --uninstall --yes
check "uninstall restores the repo" '[ "$(snap "$R")" = "$before" ]' || diff <(echo "$before") <(snap "$R")
run "$R" --auth bearer --yes; rc=$?
check "unknown --auth: exit 2, nothing written" '[ $rc = 2 ] && [ "$(snap "$R")" = "$before" ]'

echo
echo "passed $PASS, failed $FAIL"
[ "$FAIL" = 0 ]
