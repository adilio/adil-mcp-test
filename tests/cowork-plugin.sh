#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # checks are eval'd strings
# Tests for cowork/build_plugin.py, the Copilot Cowork plugin packager. No
# network, no Cowork tenant, no Wiz tenant. Checks the package against the
# rules the builder encodes from Microsoft's docs; it can't prove Microsoft's
# own validator accepts it (verify). Usage: tests/cowork-plugin.sh
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
PY="$(command -v python3 || command -v python)"

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; sed 's/^/       /' "$T/out.txt"; fi; }
fsha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

URLS=(--privacy-url https://example.invalid/privacy --terms-url https://example.invalid/terms)
# build ROOT ARGS...: run ROOT's builder from $T/work
build() { local root="$1"; shift; (cd "$T/work" && "$PY" -I "$root/cowork/build_plugin.py" "$@") >"$T/out.txt" 2>&1; }
zlist() { "$PY" -I -c 'import sys, zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "$1"; }
zcat() { "$PY" -I -c 'import sys, zipfile; sys.stdout.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]).decode())' "$1" "$2"; }
mval() { zcat "$1" manifest.json | "$PY" -I -c 'import json, sys; m = json.load(sys.stdin); print(eval(sys.argv[1], {"m": m}))' "$2"; }
# A copy of the parts of the repo the builder reads, to break on purpose.
copy_repo() {
  local d="$T/$1"
  mkdir -p "$d/.agents/skills"
  cp -R "$SRC/cowork" "$d/cowork"
  cp -R "$SRC/.agents/skills/wiz-core" "$d/.agents/skills/wiz-core"
  cp "$SRC/AGENTS.md" "$SRC/install.sh" "$d/"
  echo "$d"
}
mkdir -p "$T/work"
Z="$T/work/wiz-agent-skills-cowork.zip"

echo "1. dry run and build"
build "$SRC" "${URLS[@]}" --dry-run; rc=$?
check "dry run exits 0" '[ $rc = 0 ]'
check "dry run writes nothing" '[ -z "$(ls -A "$T/work")" ]'
check "dry run says the checks passed" 'grep -q "checks passed, nothing written" "$T/out.txt"'

build "$SRC" "${URLS[@]}"; rc=$?
check "build exits 0" '[ $rc = 0 ] && [ -f "$Z" ]'
check "no temp file left" '[ "$(ls -A "$T/work")" = "wiz-agent-skills-cowork.zip" ]'
expected="color.png
manifest.json
outline.png
skills/wiz-core/SKILL.md
skills/wiz-core/references/correlation.md
skills/wiz-core/references/quirks.md
skills/wiz-core/references/tool-map.md
skills/wiz-core/schemas/fix-findings.schema.json
skills/wiz-core/scripts/check-mcp-auth.ps1
skills/wiz-core/scripts/check-mcp-auth.sh
skills/wiz-core/scripts/validate-output.ps1
skills/wiz-core/scripts/validate-output.sh
skills/wiz-core/scripts/validate_output.py"
check "package holds exactly the expected files at its root" '[ "$(zlist "$Z")" = "$expected" ]'
check "wiz-fix-findings is not packaged" '! zlist "$Z" | grep -q fix-findings/'
ver="$(sed -n 's/^VERSION="\([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' "$SRC/install.sh")"
check "version comes from install.sh" '[ "$(mval "$Z" "m[\"version\"]")" = "$ver" ]'
check "manifest version 1.29" '[ "$(mval "$Z" "m[\"manifestVersion\"]")" = "1.29" ]'
check "default MCP URL" '[ "$(mval "$Z" "m[\"agentConnectors\"][0][\"toolSource\"][\"remoteMcpServer\"][\"mcpServerUrl\"]")" = "https://mcp.app.wiz.io" ]'
check "default auth is DCR (no authorization object)" '[ "$(mval "$Z" "\"authorization\" in m[\"agentConnectors\"][0][\"toolSource\"][\"remoteMcpServer\"]")" = False ]'
check "website URL defaults to the privacy URL" '[ "$(mval "$Z" "m[\"developer\"][\"websiteUrl\"]")" = https://example.invalid/privacy ]'
zcat "$Z" skills/wiz-core/SKILL.md >"$T/skill.md"
check "SKILL.md frontmatter is first" '[ "$(head -2 "$T/skill.md")" = "$(head -2 "$SRC/.agents/skills/wiz-core/SKILL.md")" ]'
check "SKILL.md carries the Cowork notes" 'grep -q "^## In Copilot Cowork" "$T/skill.md"'
check "SKILL.md carries all seven shared rules" 'grep -q "^### Shared Rules (from AGENTS.md)" "$T/skill.md" && grep -q "^7\. Write JSON only" "$T/skill.md"'
check "notes come before section 1" '[ "$(grep -n "^## In Copilot Cowork" "$T/skill.md" | cut -d: -f1)" -lt "$(grep -n "^## 1\. " "$T/skill.md" | cut -d: -f1)" ]'
check "the rest of SKILL.md is unchanged" '[ "$(sed -n "/^## 1\. /,\$p" "$T/skill.md")" = "$(sed -n "/^## 1\. /,\$p" "$SRC/.agents/skills/wiz-core/SKILL.md")" ]'
check "companion files copied byte for byte" '[ "$(zcat "$Z" skills/wiz-core/references/quirks.md)" = "$(cat "$SRC/.agents/skills/wiz-core/references/quirks.md")" ]'
check "icon sizes" '"$PY" -I -c "import struct, sys, zipfile; z = zipfile.ZipFile(sys.argv[1]); s = lambda n: struct.unpack(\">II\", z.read(n)[16:24]); sys.exit(0 if s(\"color.png\") == (192, 192) and s(\"outline.png\") == (32, 32) else 1)" "$Z"'

echo "2. same input, same bytes; overwrite needs --force"
first="$(fsha "$Z")"
mv "$Z" "$T/first.zip"
build "$SRC" "${URLS[@]}"
check "a second build is byte-identical" '[ "$(fsha "$Z")" = "$first" ]'
build "$SRC" "${URLS[@]}"; rc=$?
check "existing --out stops with exit 1" '[ $rc = 1 ] && grep -q "pass --force" "$T/out.txt" && [ "$(fsha "$Z")" = "$first" ]'
build "$SRC" "${URLS[@]}" --force --developer-name "Contoso Security"; rc=$?
check "--force overwrites" '[ $rc = 0 ] && [ "$(mval "$Z" "m[\"developer\"][\"name\"]")" = "Contoso Security" ]'

echo "3. options"
build "$SRC" "${URLS[@]}" --force --url https://mcp.app.wiz.io/tenant/abc123 --oauth-reference-id A1bC2dE3; rc=$?
check "member-tenant URL" '[ $rc = 0 ] && [ "$(mval "$Z" "m[\"agentConnectors\"][0][\"toolSource\"][\"remoteMcpServer\"][\"mcpServerUrl\"]")" = https://mcp.app.wiz.io/tenant/abc123 ]'
check "--oauth-reference-id sets OAuthPluginVault" '[ "$(mval "$Z" "m[\"agentConnectors\"][0][\"toolSource\"][\"remoteMcpServer\"][\"authorization\"]")" = "{'"'"'type'"'"': '"'"'OAuthPluginVault'"'"', '"'"'referenceId'"'"': '"'"'A1bC2dE3'"'"'}" ]'
build "$SRC" "${URLS[@]}" --force --id 11111111-2222-3333-4444-555555555555; rc=$?
check "--id sets the package id" '[ $rc = 0 ] && [ "$(mval "$Z" "m[\"id\"]")" = 11111111-2222-3333-4444-555555555555 ]'

echo "4. refusals write nothing"
rm -f "$Z"
refuse() { # name, expected text, args...
  local name="$1" text="$2"; shift 2
  build "$SRC" "$@"; local rc=$?
  check "$name" '[ $rc = 1 ] && grep -q -- "$text" "$T/out.txt" && [ -z "$(ls -A "$T/work")" ]'
}
refuse "http URL" "must start with https://" "${URLS[@]}" --url http://mcp.app.wiz.io
refuse "URL with credentials" "contains credentials" "${URLS[@]}" --url https://user:pw@mcp.app.wiz.io
refuse "URL with a token parameter" "credential-like query" "${URLS[@]}" --url "https://mcp.app.wiz.io/?token=abc"
refuse "http privacy URL" "developer.privacyUrl must start" --privacy-url http://example.invalid/p --terms-url https://example.invalid/t
refuse "bad --id" "id must be a GUID" "${URLS[@]}" --id not-a-guid
refuse "reference id with a space" "oauth-reference-id has characters" "${URLS[@]}" --oauth-reference-id "a b"
refuse "developer name over 32 characters" "developer.name is over 32" "${URLS[@]}" --developer-name "An Organization Name That Is Too Long"
"$PY" -I -c 'import sys, zlib, struct
c = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
raw = b"".join(b"\x00" + b"\x00\x00\x00\xff" * 64 for _ in range(64))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 6, 0, 0, 0)) + c(b"IDAT", zlib.compress(raw)) + c(b"IEND", b""))' "$T/icon64.png"
refuse "wrong color icon size" "192x192" "${URLS[@]}" --color-icon "$T/icon64.png"
build "$SRC" --terms-url https://example.invalid/t; rc=$?
check "missing --privacy-url is a usage error (exit 2)" '[ $rc = 2 ] && [ -z "$(ls -A "$T/work")" ]'

echo "5. broken skill trees"
R="$(copy_repo hidden)"
mkdir -p "$R/.agents/skills/wiz-core/__pycache__"
touch "$R/.agents/skills/wiz-core/.DS_Store" "$R/.agents/skills/wiz-core/__pycache__/x.pyc"
build "$R" "${URLS[@]}"; rc=$?
check "hidden and cache files are skipped and listed" '[ $rc = 0 ] && grep -q "skipped  skills/wiz-core/.DS_Store" "$T/out.txt" && ! zlist "$Z" | grep -Eq "DS_Store|pycache"'
rm -f "$Z"

R="$(copy_repo badname)"
sed -i.bak 's/^name: wiz-core$/name: Wiz_Core/' "$R/.agents/skills/wiz-core/SKILL.md" && rm "$R/.agents/skills/wiz-core/SKILL.md.bak"
build "$R" "${URLS[@]}"; rc=$?
check "name not matching the folder stops (ASKILL-P006, P007)" '[ $rc = 1 ] && grep -q ASKILL-P006 "$T/out.txt" && grep -q ASKILL-P007 "$T/out.txt" && [ -z "$(ls -A "$T/work")" ]'

R="$(copy_repo badfile)"
touch "$R/.agents/skills/wiz-core/references/a#b.md" "$R/.agents/skills/wiz-core/references/con.md"
build "$R" "${URLS[@]}"; rc=$?
check "disallowed character and reserved name stop" '[ $rc = 1 ] && grep -q "characters Cowork doesn" "$T/out.txt" && grep -q "reserved Windows name" "$T/out.txt"'

R="$(copy_repo many)"
for i in $(seq 1 12); do touch "$R/.agents/skills/wiz-core/references/extra$i.md"; done
build "$R" "${URLS[@]}"; rc=$?
check "more than 20 companion files stops" '[ $rc = 1 ] && grep -q "companion files, limit 20" "$T/out.txt"'

R="$(copy_repo norules)"
printf '# No managed block\n' >"$R/AGENTS.md"
build "$R" "${URLS[@]}"; rc=$?
check "AGENTS.md without the managed block stops" '[ $rc = 1 ] && grep -q "no wiz-agent-skills block" "$T/out.txt" && [ -z "$(ls -A "$T/work")" ]'

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
