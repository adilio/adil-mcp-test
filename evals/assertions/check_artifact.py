#!/usr/bin/env python3
"""Accept a JSON artifact only if it is from this run and valid.

Checks:
  A1  the artifact exists (a missing artifact never means "no findings")
  A2  it was written after the run started (file time), so an old file at the
      same path is rejected
  A3  it passes the bundled validator (schema, semantics, run_id, created_at)
      with --run-id and --not-before

Usage: check_artifact.py --artifact PATH --run-id ID --started-at RFC3339
Exit: 0 pass, 1 fail, 2 usage error.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from datetime import datetime
from pathlib import Path

VALIDATOR = Path(__file__).resolve().parents[2] / ".agents/skills/wiz-core/scripts/validate_output.py"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--artifact", required=True)
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--started-at", required=True)
    a = ap.parse_args()

    p = Path(a.artifact)
    if not p.is_file():
        print("FAIL check_artifact: A1 no artifact; a missing artifact is a failed run, never 'no findings'")
        return 1
    started = datetime.fromisoformat(a.started_at.replace("Z", "+00:00")).timestamp()
    if p.stat().st_mtime < started:
        print("FAIL check_artifact: A2 artifact is older than this run (stale file at the output path)")
        return 1
    r = subprocess.run([sys.executable, "-I", str(VALIDATOR), str(p), "--run-id", a.run_id,
                        "--not-before", a.started_at, "--quiet"], capture_output=True, text=True)
    if r.returncode != 0:
        print("FAIL check_artifact: A3 validator rejected it")
        print("  " + (r.stdout + r.stderr).strip().replace("\n", "\n  "))
        return 1
    print("PASS check_artifact")
    return 0


if __name__ == "__main__":
    sys.exit(main())
