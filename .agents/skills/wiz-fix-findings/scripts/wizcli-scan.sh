#!/usr/bin/env bash
# Scan the working tree with wizcli and save JSON results for wiz-fix-findings.
#
# wizcli syntax (docs.wiz.io, captured 2026-12-09; verify against live help):
#   scan-first:  wizcli scan dir <path> ...        (v1, current)
#   type-first:  wizcli dir scan --path <path> ... (v0, end of support)
# In v1, IaC scanning is part of `scan dir`: there is no separate iac type, so
# with scan-first an `iac` entry in --types is folded into `dir` and not run.
# This script reads wizcli's help text, picks the form that exists, and picks a
# JSON output flag that the help text advertises (--json-output-file in v1;
# -o <file>,json and --format json are fallbacks for older builds). It records
# the exact command it ran.
#
# v1 filters its output to findings that fail an applied BLOCK policy by
# default (--by-policy-hits BLOCK). A fix sweep needs every finding, so if help
# lists --by-policy-hits the script adds --by-policy-hits DISABLED. The flag
# changes output only, never the exit code.
#
# wizcli reports each scan to the Wiz tenant (Findings > Code & Build Scans):
# metadata only, never source code. That is wizcli behaviour, not an MCP
# write. If help lists --no-publish, the flag is added.
#
# Auth: wizcli's own. Headless: WIZ_CLIENT_ID and WIZ_CLIENT_SECRET from a Wiz
# CLI Deployment service account (not the Wiz MCP Integration credentials).
# Interactive: `wizcli auth --use-device-code` (needs the Wiz Code add-on).
# Gov tenants set WIZ_ENV=fedramp or WIZ_ENV=gov; it passes through unchanged.
# This script never reads, prints or stores credentials. wizcli's console
# output goes to a file, not to stdout, because it can quote file contents.
#
# Usage: wizcli-scan.sh [--path DIR] [--types dir] [--out DIR] [--print-command]
# Output (stdout, key=value): syntax, out_dir, and per type
#   result.<type>.json, result.<type>.wizcli_exit,
#   result.<type>.wizcli_meaning (passed|error|invalid_command|auth_error|
#     policy_failure|unknown), result.<type>.status (ok|no_json|folded_into_dir)
# Exit: 0 every type produced JSON; 2 usage; 3 wizcli not installed;
#       4 syntax not recognized; 5 at least one type produced no JSON.
#       (These are this script's codes, not wizcli's.)
set -euo pipefail

SCAN_PATH="."
TYPES="dir"
OUT=""
PRINT_ONLY=0

usage() { sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'; }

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
  if has_flag --by-policy-hits; then
    CMD+=(--by-policy-hits DISABLED)
  fi
  if has_flag --no-publish; then
    CMD+=(--no-publish)
  fi
}

# wizcli exit codes per docs.wiz.io (verify against the installed version).
exit_meaning() {
  case "$1" in
    0) echo passed ;; 1) echo error ;; 2) echo invalid_command ;;
    3) echo auth_error ;; 4) echo policy_failure ;; *) echo unknown ;;
  esac
}

echo "syntax=$SYNTAX"
echo "out_dir=$OUT"
if [ "$SYNTAX" = "type-first" ]; then
  echo "wizcli-scan: this wizcli uses the v0 syntax. v0 is end of support; upgrade to v1 (needs a new service account)." >&2
fi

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
  if [ "$SYNTAX" = "scan-first" ] && [ "$t" = "iac" ]; then
    echo "result.$t.status=folded_into_dir"
    continue
  fi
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
  # Exit 4 (policy failure) with JSON is a normal result: findings above
  # policy. Exit 3 is an auth error: record gap "auth". Read any JSON either way.
  echo "result.$t.json=$json"
  echo "result.$t.wizcli_exit=$rc"
  echo "result.$t.wizcli_meaning=$(exit_meaning "$rc")"
  echo "result.$t.status=$status"
done

[ "$FAILED" = 0 ] || exit 5
exit 0
