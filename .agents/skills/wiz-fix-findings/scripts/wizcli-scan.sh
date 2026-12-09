#!/usr/bin/env bash
# Scan the working tree with wizcli and save JSON results for wiz-fix-findings.
#
# wizcli syntax is unverified and differs between versions (verify):
#   scan-first:  wizcli scan <type> <path> ...
#   type-first:  wizcli <type> scan --path <path> ...
# This script reads wizcli's help text, picks the form that exists, and picks a
# JSON output flag that the help text advertises (verify: --json-output-file,
# -o <file>,json, --format json). It records the exact command it ran.
#
# wizcli normally reports each scan to the Wiz tenant (wizcli behaviour, not an
# MCP write). If help lists --no-publish (verify), the flag is added.
#
# Auth: wizcli's own (`wizcli auth`). This script never reads, prints or stores
# credentials. wizcli's console output goes to a file, not to stdout, because
# it can quote file contents.
#
# Usage: wizcli-scan.sh [--path DIR] [--types dir,iac] [--out DIR] [--print-command]
# Output (stdout, key=value): syntax, out_dir, and per type
#   result.<type>.json, result.<type>.wizcli_exit, result.<type>.status (ok|no_json)
# Exit: 0 every type produced JSON; 2 usage; 3 wizcli not installed;
#       4 syntax not recognized; 5 at least one type produced no JSON.
set -euo pipefail

SCAN_PATH="."
TYPES="dir"
OUT=""
PRINT_ONLY=0

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    --path) [ $# -ge 2 ] || { usage >&2; exit 2; }; SCAN_PATH="$2"; shift 2 ;;
    --types) [ $# -ge 2 ] || { usage >&2; exit 2; }; TYPES="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || { usage >&2; exit 2; }; OUT="$2"; shift 2 ;;
    --print-command) PRINT_ONLY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "wizcli-scan: unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case ",$TYPES," in
  *[!a-z,]*) echo "wizcli-scan: --types takes lowercase names separated by commas" >&2; exit 2 ;;
esac

if ! command -v wizcli >/dev/null 2>&1; then
  echo "wizcli-scan: wizcli not found on PATH. Use the operating mode for 'wizcli unavailable'." >&2
  exit 3
fi
[ -d "$SCAN_PATH" ] || { echo "wizcli-scan: no such directory: $SCAN_PATH" >&2; exit 2; }
SCAN_PATH="$(cd "$SCAN_PATH" && pwd)"
ROOT="$(git -C "$SCAN_PATH" rev-parse --show-toplevel 2>/dev/null || echo "$SCAN_PATH")"

umask 077
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
if [ -z "$OUT" ]; then
  mkdir -p "$ROOT/.wiz-agent/scans"
  OUT="$(mktemp -d "$ROOT/.wiz-agent/scans/$STAMP.XXXXXX")"
fi
mkdir -p "$OUT/help"

# Capture help text; record exit codes. Never aborts the script.
help_rc() {
  local name="$1"; shift
  local rc=0
  "$@" >"$OUT/help/$name.txt" 2>&1 || rc=$?
  echo "$rc"
}

RC_SCAN_DIR="$(help_rc scan-dir wizcli scan dir --help)"
RC_DIR_SCAN="$(help_rc dir-scan wizcli dir scan --help)"
help_rc root wizcli --help >/dev/null

# Help text for an unknown subcommand may still exit 0 on some CLIs, so also
# require the help text to mention a path or directory (verify).
mentions_scan() { grep -qiE 'path|director' "$OUT/help/$1.txt"; }
SYNTAX="unknown"
if [ "$RC_SCAN_DIR" = 0 ] && mentions_scan scan-dir; then SYNTAX="scan-first"
elif [ "$RC_DIR_SCAN" = 0 ] && mentions_scan dir-scan; then SYNTAX="type-first"
fi

if [ "$SYNTAX" = "unknown" ]; then
  echo "syntax=unknown"
  echo "out_dir=$OUT"
  echo "wizcli-scan: couldn't recognize wizcli's scan syntax; help text saved in $OUT/help" >&2
  exit 4
fi

HELP_ALL="$(cat "$OUT"/help/*.txt)"
has_flag() { grep -qE -- "(^|[^A-Za-z0-9-])$1([^A-Za-z0-9-]|$)" <<<"$HELP_ALL"; }

build_cmd() {
  local type="$1" json="$2"
  CMD=()
  if [ "$SYNTAX" = "scan-first" ]; then
    CMD=(wizcli scan "$type" "$SCAN_PATH")
  else
    CMD=(wizcli "$type" scan --path "$SCAN_PATH")
  fi
  JSON_TO_STDOUT=0
  if has_flag --json-output-file; then
    CMD+=(--json-output-file "$json")
  elif [ "$SYNTAX" = "type-first" ] && has_flag -o; then
    CMD+=(-o "$json,json")
  elif has_flag --format; then
    CMD+=(--format json)
    JSON_TO_STDOUT=1
  fi
  if has_flag --no-publish; then
    CMD+=(--no-publish)
  fi
}

echo "syntax=$SYNTAX"
echo "out_dir=$OUT"

HEAD_SHA="$(git -C "$SCAN_PATH" rev-parse HEAD 2>/dev/null || echo unknown)"
BRANCH="$(git -C "$SCAN_PATH" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
DIRTY=false
[ -n "$(git -C "$SCAN_PATH" status --porcelain 2>/dev/null)" ] && DIRTY=true

FAILED=0
IFS=',' read -r -a TYPE_LIST <<<"$TYPES"
{
  printf '{\n  "scanned_at": "%s",\n  "syntax": "%s",\n' "$STAMP" "$SYNTAX"
  printf '  "git_head": "%s",\n  "git_branch_present": %s,\n  "working_tree_dirty": %s,\n' \
    "$HEAD_SHA" "$([ "$BRANCH" = unknown ] && echo false || echo true)" "$DIRTY"
  printf '  "note": "Local scan of the working tree, including uncommitted changes. Not a Wiz result."\n}\n'
} >"$OUT/meta.json"

for t in "${TYPE_LIST[@]}"; do
  [ -n "$t" ] || continue
  json="$OUT/$t.json"
  build_cmd "$t" "$json"
  printf '%q ' "${CMD[@]}" >"$OUT/$t.command.txt"
  echo >>"$OUT/$t.command.txt"
  if [ "$PRINT_ONLY" = 1 ]; then
    echo "command.$t=$(cat "$OUT/$t.command.txt")"
    continue
  fi
  rc=0
  # Never let a result file from an earlier scan pass as this one's.
  rm -f "$json"
  if [ "$JSON_TO_STDOUT" = 1 ]; then
    "${CMD[@]}" >"$json" 2>"$OUT/$t.console.txt" || rc=$?
  else
    "${CMD[@]}" >"$OUT/$t.console.txt" 2>&1 || rc=$?
  fi
  status=no_json
  if [ -s "$json" ] && python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$json" 2>/dev/null; then
    status=ok
  elif [ -s "$json" ] && ! command -v python3 >/dev/null 2>&1 && head -c 1 "$json" | grep -q '[{[]'; then
    status=ok
  fi
  [ "$status" = ok ] || FAILED=1
  # A non-zero wizcli exit with JSON present may mean "findings above policy"
  # rather than an error (verify exit codes). Read the JSON either way.
  echo "result.$t.json=$json"
  echo "result.$t.wizcli_exit=$rc"
  echo "result.$t.status=$status"
done

[ "$FAILED" = 0 ] || exit 5
exit 0
