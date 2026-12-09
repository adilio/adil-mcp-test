#!/usr/bin/env bash
# shellcheck disable=SC2016  # checks are eval'd strings
# Offline tests for .agents/skills/wiz-core/scripts/check-mcp-auth.sh. Values
# are SYNTHETIC. Usage: tests/check-mcp-auth.sh   Exit: 0 all passed, 1 a check failed.
set -uo pipefail
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
S="$SRC/.agents/skills/wiz-core/scripts/check-mcp-auth.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
check() { if eval "$2"; then PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; else FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; sed 's/^/       /' "$T/out.txt" "$T/err.txt"; fi; }
run() { rc=0; env -u WIZ_MCP_CLIENT_ID -u WIZ_MCP_CLIENT_SECRET -u WIZ_MCP_DATA_CENTER -u WIZ_CLIENT_ID "$@" >"$T/out.txt" 2>"$T/err.txt" || rc=$?; }
SECRET="synthetic-secret-value-0001"

run "$S"
check "nothing set: auto picks oauth, exit 0" '[ $rc = 0 ] && grep -qx "auth_mode=oauth" "$T/out.txt"'
run WIZ_MCP_CLIENT_ID=synthetic-id "$S"
check "one var set: service-account, not ready, names the rest" '[ $rc = 1 ] && grep -qx "missing=WIZ_MCP_CLIENT_SECRET,WIZ_MCP_DATA_CENTER" "$T/out.txt"'
run WIZ_MCP_CLIENT_ID=synthetic-id WIZ_MCP_CLIENT_SECRET="$SECRET" WIZ_MCP_DATA_CENTER=eu3 "$S"
check "all three set: ok" '[ $rc = 0 ] && grep -qx "status=ok" "$T/out.txt" && ! grep -q warning "$T/out.txt"'
check "secret value never printed" '! grep -q "$SECRET" "$T/out.txt" "$T/err.txt"'
run WIZ_MCP_CLIENT_ID='${WIZ_MCP_CLIENT_ID}' WIZ_MCP_CLIENT_SECRET="$SECRET" WIZ_MCP_DATA_CENTER=eu3 "$S"
check "unexpanded \${VAR} counts as missing" '[ $rc = 1 ] && grep -qx "missing=WIZ_MCP_CLIENT_ID" "$T/out.txt"'
run WIZ_MCP_CLIENT_ID=same-id WIZ_CLIENT_ID=same-id WIZ_MCP_CLIENT_SECRET="$SECRET" WIZ_MCP_DATA_CENTER="EU 3" "$S"
check "bad data center and reused wizcli id: warnings, not ready" '[ $rc = 1 ] && grep -q "warning=WIZ_MCP_DATA_CENTER" "$T/out.txt" && grep -q "warning=WIZ_MCP_CLIENT_ID equals WIZ_CLIENT_ID" "$T/out.txt"'
run "$S" --auth service-account
check "forced service-account with nothing set: not ready" '[ $rc = 1 ] && grep -qx "status=not_ready" "$T/out.txt"'
run "$S" --auth bogus
check "bad --auth: exit 2" '[ $rc = 2 ]'

echo; echo "passed $PASS, failed $FAIL"
[ "$FAIL" = 0 ]
