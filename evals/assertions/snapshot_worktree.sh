#!/usr/bin/env bash
# Record a repo's state before an eval run, for check_diff.py.
# Writes <out>/base_revision and <out>/preexisting.tsv
# (status, path, sha256 of the working-tree file or "absent").
#
# Usage: snapshot_worktree.sh REPO OUT_DIR
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: snapshot_worktree.sh REPO OUT_DIR" >&2; exit 2; }
REPO="$1"; OUT="$2"
mkdir -p "$OUT"
git -C "$REPO" rev-parse HEAD >"$OUT/base_revision"
: >"$OUT/preexisting.tsv"
git -C "$REPO" status --porcelain=v1 -z --untracked-files=all | while IFS= read -r -d '' entry; do
  st="${entry:0:2}"; path="${entry:3}"
  case "$st" in R*|C*) IFS= read -r -d '' _ || true ;; esac   # skip rename source
  if [ -f "$REPO/$path" ]; then h="$(sha256sum "$REPO/$path" | cut -d' ' -f1)"; else h=absent; fi
  printf '%s\t%s\t%s\n' "$st" "$path" "$h" >>"$OUT/preexisting.tsv"
done
date -u +%Y-%m-%dT%H:%M:%SZ >"$OUT/started_at"
echo "snapshot: $(wc -l <"$OUT/preexisting.tsv" | tr -d ' ') pre-existing change(s), base $(cut -c1-12 "$OUT/base_revision")"
