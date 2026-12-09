#!/usr/bin/env python3
"""Phase 1 spike: list which correlation evidence fields appear in real captures.

Walks MCP call captures (from wiz_mcp_capture.py call) and wizcli JSON outputs
(from wizcli_capture.sh), flattens every JSON object into key paths, and matches
those paths against the candidate evidence fields in the spec (Finding Identity
and Correlation, plus the fields the rank order needs).

Output is Markdown on stdout with KEY PATHS ONLY, never values, so it can be
pasted into spike/FINDINGS.md. Dynamic keys (IDs, paths, names used as map keys)
are collapsed to <key>. Review the output before committing anyway.

Keyword matching is a starting point, not a verdict: a path named `version`
might be the scanner's version. Confirm each match by reading the capture.

Usage:
  analyze_captures.py spike/captures/<stamp>-calls spike/captures/<stamp>-wizcli ...
"""
from __future__ import annotations

import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Iterable

DYNAMIC_KEY = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-|[/\\:\s@]|^\d|^sha\d+|^.{41,}$", re.IGNORECASE
)

# Candidate evidence fields from the spec. Regexes run against the normalized
# last path segment (lowercase, no separators).
CANDIDATES: dict[str, dict[str, str]] = {
    "Common": {
        "repo": r"repo|repository|vcs|giturl|remoteurl|codeorigin",
        "branch / ref": r"branch|^ref$|defaultbranch|headref",
        "revision / commit": r"commit|sha$|revision|commitid",
        "file path": r"^path$|filepath|filename|^file$|location|relativepath",
        "line": r"line|startline|endline",
        "native finding id": r"^id$|findingid|uniqueid",
        "scanner fingerprint": r"fingerprint|hash|dedup",
        "first seen": r"firstseen|firstdetected|createdat|detectedat",
        "severity": r"severity",
    },
    "SCA": {
        "manifest / lockfile": r"manifest|lockfile|lock$|dependencyfile",
        "ecosystem": r"ecosystem|packagemanager|packagetype|language",
        "package": r"^package$|packagename|library|component|^name$",
        "version": r"version|installedversion",
        "fixed version": r"fixedversion|fixversion|remediation",
        "dependency path": r"dependencypath|dependencychain|transitive|parent|isdirect|direct",
        "vulnerability id": r"cve|vulnerabilityid|vulnid|externalid|advisory|ghsa",
        "deployed artifact provenance": r"provenance|deployed|runtime|codetocloud|cicd|buildid",
    },
    "SAST": {
        "rule": r"rule|ruleid|check|^policy|control|cwe",
    },
    "IaC": {
        "resource address": r"resourceaddress|^address$|resourcename|resourceid",
        "module path": r"module",
        "cloud resource mapping": r"cloudresource|providerid|providerresourceid|arn|nativeid|cloudplatform",
    },
    "Secrets": {
        "secret type": r"secrettype|^type$|kind",
        "scanner id": r"scanid|scannerid|detectorid",
    },
    "Container": {
        "image digest": r"digest|imageid|sha256",
        "workload identity": r"workload|kubernetes|cluster|namespace|deployment|container",
        "observed deployment": r"deployed|running|lastseen|observed|isactive",
    },
    "Rank order": {
        "internet facing / exposure": r"internetfacing|exposed|exposure|ispublic|public",
        "toxic combination": r"toxic|issue",
        "KEV": r"kev|cisa|knownexploited",
        "exploit available": r"exploit",
    },
}


def norm_key(k: str) -> str:
    return "<key>" if DYNAMIC_KEY.search(k) else k


def walk(obj: Any, prefix: str = "") -> Iterable[str]:
    if isinstance(obj, dict):
        for k, v in obj.items():
            p = f"{prefix}.{norm_key(str(k))}" if prefix else norm_key(str(k))
            yield p
            yield from walk(v, p)
    elif isinstance(obj, list):
        for v in obj[:200]:
            yield from walk(v, f"{prefix}[]")


def last_segment(path: str) -> str:
    seg = path.rsplit(".", 1)[-1].replace("[]", "")
    return re.sub(r"[^a-z0-9]", "", seg.lower())


def load_sources(dirs: list[Path]) -> dict[str, list[Any]]:
    """Return {source label: [json documents]}."""
    out: dict[str, list[Any]] = defaultdict(list)
    for d in dirs:
        for f in sorted(d.rglob("*.json")):
            if f.name in {"plan-decisions.json", "classification.json", "meta.json"}:
                continue
            try:
                doc = json.loads(f.read_text())
            except ValueError:
                continue
            if isinstance(doc, dict) and "tool" in doc and ("result" in doc or "exception" in doc):
                label = f"mcp:{doc['tool']}"
                res = doc.get("result") or {}
                if res.get("structuredContent") is not None:
                    out[label].append(res["structuredContent"])
                for parsed in doc.get("parsed_text_json") or []:
                    if parsed is not None:
                        out[label].append(parsed)
            elif f.parent.name == "tools" or f.name == "inventory.json":
                continue  # schemas, not data
            else:
                out[f"wizcli:{f.stem}"].append(doc)
    return out


def main() -> None:
    dirs = [Path(a) for a in sys.argv[1:]]
    if not dirs:
        sys.exit(__doc__)
    sources = load_sources(dirs)
    paths_by_source: dict[str, set[str]] = {s: set() for s in sources}
    for src, docs in sources.items():
        for doc in docs:
            paths_by_source[src].update(walk(doc))

    print("## Evidence fields found in captures (key paths only)\n")
    print(f"Sources: {', '.join(sorted(sources)) or 'none'}\n")
    for group, fields in CANDIDATES.items():
        print(f"### {group}\n")
        print("| Candidate field | Matching key paths (source) |")
        print("| --- | --- |")
        for field, rx in fields.items():
            pat = re.compile(rx)
            hits = []
            for src in sorted(paths_by_source):
                for p in sorted(paths_by_source[src]):
                    if pat.search(last_segment(p)):
                        hits.append(f"`{p}` ({src})")
            cell = "<br>".join(hits[:12]) + (f"<br>…{len(hits) - 12} more" if len(hits) > 12 else "")
            print(f"| {field} | {cell or '**not found**'} |")
        print()

    print("## All key paths by source\n")
    for src in sorted(paths_by_source):
        print(f"<details><summary>{src} ({len(paths_by_source[src])} paths)</summary>\n")
        print("```text")
        for p in sorted(paths_by_source[src]):
            print(p)
        print("```\n</details>\n")


if __name__ == "__main__":
    main()
