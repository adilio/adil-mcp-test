#!/usr/bin/env bash
# Validate a wiz-agent-skills JSON output file. Works offline.
#
# Depends on: Python 3.8+ (standard library only; no pip packages). The
# validator is validate_output.py next to this script: a JSON Schema
# (draft 2020-12) subset plus semantic checks. It fails closed on any schema
# keyword it doesn't support.
#
# Usage: validate-output.sh <file> [--run-id ID] [--not-before RFC3339]
#                           [--max-age-minutes N] [--schema FILE] [--quiet]
# Exit: 0 valid, 1 invalid, 2 usage or unreadable input, 3 Python missing.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY=""
for c in python3 python; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' 2>/dev/null; then
    PY="$c"; break
  fi
done
if [ -z "$PY" ]; then
  echo "validate-output: Python 3.8+ not found. The output is NOT validated." >&2
  exit 3
fi
exec "$PY" -I "$HERE/validate_output.py" "$@"
