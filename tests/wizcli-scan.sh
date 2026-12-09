#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # checks are eval'd strings
# Offline tests for .agents/skills/wiz-fix-findings/scripts/wizcli-scan.sh
# against a SYNTHETIC fake wizcli (tests/fixtures/wizcli/). No network, no
# real wizcli, no Wiz tenant. The help-text fixtures are guesses; real help
# text comes from the spike.
#
# Each run gets PATH = the fake's folder plus a folder of links to the tools
# the script needs (bash, git, python3, ...), so a real wizcli is never found.
# Usage: tests/wizcli-scan.sh        Exit: 0 all passed, 1 a check failed.
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SCAN="$SRC/.agents/skills/wiz-fix-findings/scripts/wizcli-scan.sh"
FX="$SRC/tests/fixtures/wizcli"
# pwd -P: on macOS mktemp gives /var/..., which git reports as /private/var/...
T="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() {
  FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"
  cat "$T/out.txt" "$T/err.txt" 2>/dev/null | tail -n 15 | sed 's/^/       /'
}
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# Tools only, no wizcli: the exit-3 case runs with this alone.
TOOLS="$T/tools"; mkdir -p "$TOOLS"
for c in bash git date mktemp mkdir cat grep sed rm head python3; do
  # The usual system folders first: a wrapper earlier on PATH may need PATH itself.
  p="$(PATH=/usr/local/bin:/usr/bin:/bin command -v "$c" || command -v "$c")" || { echo "wizcli-scan test: $c not found" >&2; exit 1; }
  ln -s "$p" "$TOOLS/$c"
done
FAKEBIN="$T/bin"; mkdir -p "$FAKEBIN"
cp "$FX/fake-wizcli.sh" "$FAKEBIN/wizcli"; chmod +x "$FAKEBIN/wizcli"

REPO="$T/repo"; mkdir -p "$REPO/src"
printf 'SYNTHETIC\n' >"$REPO/src/app.txt"
git -C "$REPO" init -q
git -C "$REPO" add src/app.txt
git -C "$REPO" -c user.name=synthetic -c user.email=synthetic@example.invalid commit -qm synthetic

# run FORM [VAR=VALUE ...] -- SCRIPT-ARGS ...   (exit code in $rc)
run() {
  local form="$1"; shift
  local vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done; shift
  : >"$T/argv.log"
  rc=0
  (cd "$REPO" && env -u FAKE_WIZCLI_SCAN_EXIT -u FAKE_WIZCLI_NO_JSON \
      PATH="$FAKEBIN:$TOOLS" FAKE_WIZCLI_FORM="$FX/forms/$form" FAKE_WIZCLI_LOG="$T/argv.log" \
      ${vars[@]+"${vars[@]}"} "$SCAN" "$@") >"$T/out.txt" 2>"$T/err.txt" || rc=$?
}
val() { grep -m1 "^$1=" "$T/out.txt" | cut -d= -f2-; }
help_calls_only() {  # the three help probes, in order, and nothing else
  [ "$(cat "$T/argv.log")" = "$(printf 'scan dir --help\ndir scan --help\n--help')" ]
}
# The command file (shell-quoted with printf %q) unquotes to what the fake got.
recorded_matches_run() {
  local words
  eval "words=($(head -n 1 "$1"))"
  [ "${words[*]}" = "wizcli $(sed -n 4p "$T/argv.log")" ]
}
# The command file unquoted, for matching flags.
unquoted() {
  local words
  eval "words=($(head -n 1 "$1" 2>/dev/null))"
  printf '%s ' "${words[@]}"
}

echo "1. each help-text form: syntax, JSON flag, --no-publish"
# form | syntax | JSON flag (json-output-file, o, format, none) | --no-publish | exit
while IFS='|' read -r form syntax flag nopub want; do
  O="$T/o-$form"
  run "$form" -- --path "$REPO" --out "$O"
  cmd="$(unquoted "$O/dir.command.txt")"
  check "$form: exit $want" '[ "$rc" = "$want" ]'
  check "$form: syntax=$syntax" '[ "$(val syntax)" = "$syntax" ] && grep -q "\"syntax\": \"$syntax\"" "$O/meta.json"'
  if [ "$syntax" = scan-first ]; then prefix="wizcli scan dir $REPO"; else prefix="wizcli dir scan --path $REPO"; fi
  check "$form: command form" '[ "${cmd#"$prefix "}" != "$cmd" ]'
  case "$flag" in
    json-output-file) check "$form: --json-output-file" '[[ "$cmd" == *" --json-output-file $O/dir.json "* ]] && [[ "$cmd" != *" -o "* && "$cmd" != *" --format "* ]]' ;;
    o) check "$form: -o FILE,json" '[[ "$cmd" == *" -o $O/dir.json,json "* ]] && [[ "$cmd" != *" --json-output-file "* && "$cmd" != *" --format "* ]]' ;;
    format) check "$form: --format json (JSON from stdout)" '[[ "$cmd" == *" --format json "* ]] && [[ "$cmd" != *" -o "* && "$cmd" != *" --json-output-file "* ]]' ;;
    none) check "$form: no JSON flag" '[[ "$cmd" != *" -o "* && "$cmd" != *" --format "* && "$cmd" != *" --json-output-file "* ]]' ;;
  esac
  if [ "$nopub" = yes ]; then
    check "$form: --no-publish added" '[[ "$cmd" == *" --no-publish "* ]]'
  else
    check "$form: --no-publish not added" '[[ "$cmd" != *"--no-publish"* ]]'
  fi
  check "$form: help probes, then one scan, as recorded" '[ "$(head -n 3 "$T/argv.log")" = "$(printf "scan dir --help\ndir scan --help\n--help")" ] && [ "$(wc -l <"$T/argv.log")" -eq 4 ] && recorded_matches_run "$O/dir.command.txt"'
  if [ "$want" = 0 ]; then
    check "$form: result JSON saved, status ok" '[ "$(val result.dir.json)" = "$O/dir.json" ] && [ "$(val result.dir.status)" = ok ] && grep -q "\"synthetic\": true" "$O/dir.json"'
  else
    check "$form: status no_json" '[ "$(val result.dir.status)" = no_json ] && [ ! -s "$O/dir.json" ]'
  fi
  check "$form: help text and console output saved" '[ -f "$O/help/scan-dir.txt" ] && [ -f "$O/help/dir-scan.txt" ] && [ -f "$O/help/root.txt" ] && [ -f "$O/dir.console.txt" ]'
done <<'EOF'
scan-first-json-output-file|scan-first|json-output-file|yes|0
scan-first-json-output-file-publishes|scan-first|json-output-file|no|0
scan-first-format|scan-first|format|yes|0
scan-first-o-only|scan-first|none|yes|5
type-first-json-output-file|type-first|json-output-file|yes|0
type-first-o|type-first|o|yes|0
type-first-o-publishes|type-first|o|no|0
type-first-format|type-first|format|yes|0
type-first-all-flags|type-first|json-output-file|yes|0
both-forms|scan-first|json-output-file|yes|0
scan-first-v1-docs|scan-first|json-output-file|yes|0
EOF

echo "2. wizcli exits non-zero but writes JSON: read it, exit 0"
O="$T/o-exit1"
run scan-first-json-output-file FAKE_WIZCLI_SCAN_EXIT=1 -- --path "$REPO" --out "$O"
check "exit 0" '[ "$rc" = 0 ]'
check "wizcli_exit=1, status ok" '[ "$(val result.dir.wizcli_exit)" = 1 ] && [ "$(val result.dir.status)" = ok ]'

echo "3. exit 5: one type gives no JSON; an old result file doesn't count"
O="$T/o-nojson"; mkdir -p "$O"
printf '{"stale": true}\n' >"$O/iac.json"
run type-first-json-output-file FAKE_WIZCLI_NO_JSON=iac -- --path "$REPO" --out "$O" --types dir,iac
check "exit 5" '[ "$rc" = 5 ]'
check "dir ok, iac no_json" '[ "$(val result.dir.status)" = ok ] && [ "$(val result.iac.status)" = no_json ]'
check "old iac.json removed, not passed off as this scan" '[ ! -e "$O/iac.json" ]'
check "one command file per type" '[ -f "$O/dir.command.txt" ] && [ -f "$O/iac.command.txt" ] && grep -q "^wizcli iac scan --path" "$O/iac.command.txt"'

echo "4. exit 4: help text not recognized"
O="$T/o-unrec"
run unrecognized -- --path "$REPO" --out "$O"
check "exit 4" '[ "$rc" = 4 ]'
check "syntax=unknown and out_dir printed" '[ "$(val syntax)" = unknown ] && [ "$(val out_dir)" = "$O" ]'
check "help text saved for the bug report" '[ -s "$O/help/scan-dir.txt" ] && [ -s "$O/help/dir-scan.txt" ] && [ -s "$O/help/root.txt" ]'
check "no scan run, no command recorded" 'help_calls_only && ! ls "$O"/*.command.txt >/dev/null 2>&1'

echo "5. exit 3: no wizcli on PATH"
O="$T/o-nowiz"
: >"$T/argv.log"; rc=0
(cd "$REPO" && env PATH="$TOOLS" "$SCAN" --path "$REPO" --out "$O") >"$T/out.txt" 2>"$T/err.txt" || rc=$?
check "exit 3" '[ "$rc" = 3 ]'
check "says wizcli is missing; nothing written" 'grep -q "wizcli not found" "$T/err.txt" && [ ! -e "$O" ]'

echo "6. exit 2: usage errors, wizcli not run"
run scan-first-json-output-file -- --bogus
check "unknown option: exit 2, no wizcli call" '[ "$rc" = 2 ] && [ ! -s "$T/argv.log" ]'
run scan-first-json-output-file -- --types DIR
check "--types not lowercase: exit 2, no wizcli call" '[ "$rc" = 2 ] && [ ! -s "$T/argv.log" ]'
run scan-first-json-output-file -- --out
check "--out without a value: exit 2" '[ "$rc" = 2 ] && [ ! -s "$T/argv.log" ]'
run scan-first-json-output-file -- --path "$T/no-such-dir"
check "missing --path folder: exit 2, no wizcli call" '[ "$rc" = 2 ] && [ ! -s "$T/argv.log" ] && grep -q "no such directory" "$T/err.txt"'

echo "7. --print-command runs nothing"
O="$T/o-print"
run type-first-o -- --path "$REPO" --out "$O" --print-command
check "exit 0" '[ "$rc" = 0 ]'
check "prints the recorded command" '[ "$(val command.dir)" = "$(cat "$O/dir.command.txt")" ] && [ "$(unquoted "$O/dir.command.txt")" = "wizcli dir scan --path $REPO -o $O/dir.json,json --no-publish " ]'
check "only the help probes ran" 'help_calls_only'
check "no result, no JSON, no console file" '! grep -q "^result\." "$T/out.txt" && [ ! -e "$O/dir.json" ] && [ ! -e "$O/dir.console.txt" ]'

echo "8. default output folder: under the repo root, not the scanned folder"
run scan-first-json-output-file -- --path "$REPO/src"
O="$(val out_dir)"
check "exit 0" '[ "$rc" = 0 ]'
check "out_dir is .wiz-agent/scans/<stamp>.<random> at the repo root" '[[ "$O" == "$REPO/.wiz-agent/scans/"* ]] && [ -d "$O" ] && [[ "$(basename "$O")" =~ ^[0-9]{8}T[0-9]{6}Z\..+$ ]]'
check "results, command, help and meta land there" '[ "$(val result.dir.json)" = "$O/dir.json" ] && [ -s "$O/dir.json" ] && [ -f "$O/dir.command.txt" ] && [ -f "$O/help/root.txt" ] && [ -f "$O/meta.json" ]'
check "scanned the --path folder" 'grep -q "^scan dir $REPO/src --json-output-file" "$T/argv.log"'
check "meta.json is valid JSON and says it's not a Wiz result" 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d[\"syntax\"] == \"scan-first\" and \"Not a Wiz result\" in d[\"note\"] else 1)" "$O/meta.json"'

echo "9. v1 flags from the docs: --by-policy-hits DISABLED; exit codes named"
O="$T/o-v1"
run scan-first-v1-docs FAKE_WIZCLI_SCAN_EXIT=4 -- --path "$REPO" --out "$O" --types dir,iac
cmd="$(unquoted "$O/dir.command.txt")"
check "exit 0 (policy failure with JSON is a result)" '[ "$rc" = 0 ]'
check "--by-policy-hits DISABLED added" '[[ "$cmd" == *" --by-policy-hits DISABLED "* ]]'
check "wizcli_exit=4 named policy_failure" '[ "$(val result.dir.wizcli_exit)" = 4 ] && [ "$(val result.dir.wizcli_meaning)" = policy_failure ]'
check "iac folded into dir, not run" '[ "$(val result.iac.status)" = folded_into_dir ] && [ ! -e "$O/iac.command.txt" ] && [ "$(wc -l <"$T/argv.log")" -eq 4 ]'
O="$T/o-auth"
run scan-first-v1-docs FAKE_WIZCLI_SCAN_EXIT=3 FAKE_WIZCLI_NO_JSON=dir -- --path "$REPO" --out "$O"
check "auth error: exit 5, meaning auth_error" '[ "$rc" = 5 ] && [ "$(val result.dir.wizcli_meaning)" = auth_error ]'
check "older forms: no --by-policy-hits" '[[ "$(unquoted "$T/o-scan-first-json-output-file/dir.command.txt")" != *"--by-policy-hits"* ]]'
run type-first-o -- --path "$REPO" --out "$T/o-legacy"
check "v0 syntax warns about end of support" 'grep -q "v0 is end of support" "$T/err.txt"'

echo
echo "passed $PASS, failed $FAIL"
[ "$FAIL" = 0 ]
