#!/usr/bin/env bash
# SYNTHETIC fake wizcli for tests/wizcli-scan.sh. tests/fixtures/wizcli/fake-wizcli.cmd
# is its Windows twin; keep the two in step. Not real wizcli behaviour: the help
# text it prints is a guess (see README.md next to this file).
#
# The test copies this file to a temp folder as `wizcli` and puts that folder
# on PATH. It reads only these variables, never credentials:
#   FAKE_WIZCLI_FORM       folder holding the help text: root.txt, scan-dir.txt, dir-scan.txt
#   FAKE_WIZCLI_LOG        file that gets one line per call: the arguments, space-joined
#   FAKE_WIZCLI_SCAN_EXIT  exit code for a scan (default 0)
#   FAKE_WIZCLI_NO_JSON    a scan type that writes no JSON
#
# Help: `wizcli a b --help` prints FORM/a-b.txt (`wizcli --help`: root.txt)
# and exits 0. Without that file it prints root.txt and exits 0 if
# FORM/unknown-exits-zero exists, else an error on stderr and exits 1.
# Scan: the type is the word after `scan`, or the first word. The JSON goes
# where --json-output-file FILE or -o FILE,json says, or to stdout with
# --format json. Nothing is written without one of those.
set -u

if [ -n "${FAKE_WIZCLI_LOG:-}" ]; then printf '%s\n' "$*" >>"$FAKE_WIZCLI_LOG"; fi
FORM="${FAKE_WIZCLI_FORM:?FAKE_WIZCLI_FORM not set}"

key=""
for a in "$@"; do
  if [ "$a" = "--help" ]; then
    [ -n "$key" ] || key="root"
    if [ -f "$FORM/$key.txt" ]; then cat "$FORM/$key.txt"; exit 0; fi
    if [ -f "$FORM/unknown-exits-zero" ]; then cat "$FORM/root.txt"; exit 0; fi
    echo "Error: unknown command \"${key%%-*}\" for \"wizcli\"" >&2
    exit 1
  fi
  if [ -z "$key" ]; then key="$a"; else key="$key-$a"; fi
done

if [ "${1:-}" = "scan" ]; then type="${2:-}"; else type="${1:-}"; fi
out=""; to_stdout=0
while [ $# -gt 0 ]; do
  case "$1" in
    --json-output-file) out="${2:-}"; shift ;;
    -o) out="${2%,json}"; shift ;;
    --format) [ "${2:-}" = json ] && to_stdout=1 ;;
  esac
  shift
done

echo "SYNTHETIC fake wizcli: scanning ($type)" >&2
json="{\"synthetic\": true, \"type\": \"$type\", \"findings\": []}"
if [ "$type" != "${FAKE_WIZCLI_NO_JSON:-}" ]; then
  if [ -n "$out" ]; then printf '%s\n' "$json" >"$out"
  elif [ "$to_stdout" = 1 ]; then printf '%s\n' "$json"
  fi
fi
exit "${FAKE_WIZCLI_SCAN_EXIT:-0}"
