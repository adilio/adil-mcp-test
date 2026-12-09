#!/usr/bin/env bash
# Phase 1 spike: capture wizcli version, help text and sample scan output.
#
# wizcli subcommand order and output flags differ between versions (verify):
#   newer:  wizcli scan dir <path> ...        (verify)
#   legacy: wizcli dir scan --path <path> -o <file>,json   (verify)
# This script records the help text first, detects which form is present, and
# records the exact command it ran, so FINDINGS.md can state the real syntax.
#
# NOTE: a wizcli scan normally reports its results to your Wiz tenant as a CLI
# scan record. That is wizcli's normal behaviour, not an MCP write tool, but it
# does create data in the tenant. Run it against the demo tenant only. The
# script asks before scanning unless --yes is given.
#
# Auth: run `wizcli auth` yourself first (device flow or service account env
# vars). This script never reads, prints or stores credentials.
#
# Usage: scripts/spike/wizcli_capture.sh [--path DIR] [--types dir,iac] [--out DIR] [--help-only] [--yes]
set -euo pipefail

SCAN_PATH="."
TYPES="dir"
HELP_ONLY=0
YES=0
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_BASE="$REPO_ROOT/spike/captures"

while [ $# -gt 0 ]; do
  case "$1" in
    --path) SCAN_PATH="$2"; shift 2 ;;
    --types) TYPES="$2"; shift 2 ;;
    --out) OUT_BASE="$2"; shift 2 ;;
    --help-only) HELP_ONLY=1; shift ;;
    --yes) YES=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

command -v wizcli >/dev/null 2>&1 || { echo "wizcli not found on PATH" >&2; exit 1; }
SCAN_PATH="$(cd "$SCAN_PATH" && pwd)"

umask 077
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="$OUT_BASE/$STAMP-wizcli"
mkdir -p "$OUT/help" "$OUT/raw"

# Run a command, save stdout+stderr and exit code. Never aborts the script.
cap() {
  local name="$1"; shift
  local rc=0
  "$@" >"$OUT/help/$name.txt" 2>&1 || rc=$?
  printf '%s\t%s\t%s\n' "$name" "$rc" "$*" >>"$OUT/help/_index.tsv"
  return 0
}

cap version wizcli version
cap version-flag wizcli --version
cap root-help wizcli --help
cap scan-help wizcli scan --help
cap scan-dir-help wizcli scan dir --help
cap scan-iac-help wizcli scan iac --help
cap dir-help wizcli dir --help
cap dir-scan-help wizcli dir scan --help
cap iac-scan-help wizcli iac scan --help
cap auth-help wizcli auth --help

rc_of() { awk -F'\t' -v n="$1" '$1==n {print $2}' "$OUT/help/_index.tsv"; }

SYNTAX="unknown"
if [ "$(rc_of scan-dir-help)" = "0" ]; then SYNTAX="scan-first"
elif [ "$(rc_of dir-scan-help)" = "0" ]; then SYNTAX="type-first"
fi

# Look for output-format and no-publish style flags in whatever help we got.
HELP_ALL="$(cat "$OUT"/help/*.txt)"
has_flag() { grep -qE -- "(^|[^A-Za-z0-9-])$1([^A-Za-z0-9-]|$)" <<<"$HELP_ALL"; }
FLAGS_SEEN=""
for f in --format --output -o --json-output-file --sarif-output-file --no-publish --dry-run --policy --tag --sha --branch --project --by-policy-hits --secrets --sast --iac; do
  has_flag "$f" && FLAGS_SEEN="$FLAGS_SEEN $f"
done

cat >"$OUT/meta.json" <<EOF
{
  "captured_at": "$STAMP",
  "wizcli_path": "$(command -v wizcli)",
  "syntax_detected": "$SYNTAX",
  "flags_seen_in_help": "$(echo "$FLAGS_SEEN" | sed 's/^ //')",
  "scan_path": "$SCAN_PATH",
  "scan_git_head": "$(git -C "$SCAN_PATH" rev-parse HEAD 2>/dev/null || echo unknown)",
  "scan_git_branch": "$(git -C "$SCAN_PATH" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)",
  "scan_git_dirty": "$( [ -n "$(git -C "$SCAN_PATH" status --porcelain 2>/dev/null)" ] && echo true || echo false)"
}
EOF

echo "Help text captured in $OUT/help (syntax: $SYNTAX)"
echo "Flags seen in help:$FLAGS_SEEN"
[ "$HELP_ONLY" = 1 ] && exit 0

if [ "$SYNTAX" = "unknown" ]; then
  echo "Couldn't detect wizcli scan syntax. Send me $OUT/help and I'll adjust." >&2
  exit 3
fi

if [ "$YES" != 1 ]; then
  echo
  echo "About to scan $SCAN_PATH (types: $TYPES)."
  echo "wizcli normally reports scan results to your Wiz tenant. Use the demo tenant only."
  read -r -p "Continue? [y/N] " ans
  case "$ans" in y|Y|yes) ;; *) echo "Stopped before scanning."; exit 0 ;; esac
fi

# Build the command for one scan type. Prefer a JSON file output flag if help
# advertises one; otherwise capture stdout with a JSON format flag.
run_scan() {
  local type="$1" json="$OUT/raw/$1.json" human="$OUT/raw/$1.stdout.txt" rc=0
  local -a cmd
  if [ "$SYNTAX" = "scan-first" ]; then
    cmd=(wizcli scan "$type" "$SCAN_PATH")
  else
    cmd=(wizcli "$type" scan --path "$SCAN_PATH")
  fi
  if has_flag --json-output-file; then
    cmd+=(--json-output-file "$json")
  elif [ "$SYNTAX" = "type-first" ] && has_flag "-o"; then
    cmd+=(-o "$json,json")
  elif has_flag --format; then
    cmd+=(--format json)
  fi
  printf '%s\n' "${cmd[*]}" >"$OUT/raw/$type.command.txt"
  if [[ " ${cmd[*]} " == *" --format json "* ]]; then
    "${cmd[@]}" >"$json" 2>"$human" || rc=$?
  else
    "${cmd[@]}" >"$human" 2>&1 || rc=$?
  fi
  echo "$rc" >"$OUT/raw/$type.exit_code"
  echo "$type: exit $rc -> $OUT/raw ($(wc -c <"$json" 2>/dev/null || echo 0) bytes JSON)"
}

IFS=',' read -r -a TYPE_LIST <<<"$TYPES"
for t in "${TYPE_LIST[@]}"; do run_scan "$t"; done

echo
echo "Done. Captures in $OUT (gitignored). Next:"
echo "  python3 scripts/spike/analyze_captures.py $OUT"
