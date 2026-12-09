#!/usr/bin/env python3
"""Validate a wiz-agent-skills JSON output file. Offline, Python 3.8+ stdlib only.

Two layers:
  1. Schema: a JSON Schema (draft 2020-12) subset, enough for the bundled
     schemas. Any keyword outside the subset makes the run fail (fail closed),
     so a schema can't silently go unchecked.
  2. Semantics: rules a schema can't express (only exact matches inherit cloud
     context, unknown is never demoted below undeployed, a fix with a failed or
     missing check is not "fixed", and so on). They read decision fields only,
     never anything under `untrusted`.

Freshness (optional): --run-id must equal run.run_id; --not-before rejects an
artifact created before the run started; --max-age-minutes rejects old ones.

The schema is chosen by the document's "schema" field, matched against the
"$id" of the files in ../schemas, or given with --schema.

Exit codes: 0 valid, 1 invalid, 2 usage error or unreadable input.
Messages name JSON paths and rule IDs only; they never echo field values.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

SCHEMA_DIR = Path(__file__).resolve().parent.parent / "schemas"

SUPPORTED = {
    "$schema", "$id", "$defs", "$ref", "title", "description", "type", "enum",
    "const", "required", "properties", "additionalProperties", "items",
    "minItems", "maxItems", "uniqueItems", "minLength", "maxLength", "pattern",
    "minimum", "maximum", "format", "anyOf",
}

DATE_TIME = re.compile(
    r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$"
)


def parse_time(value: str) -> Optional[datetime]:
    if not isinstance(value, str) or not DATE_TIME.match(value):
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


class SchemaError(Exception):
    pass


class Validator:
    def __init__(self, root: Dict[str, Any]):
        self.root = root
        self.errors: List[str] = []

    def resolve(self, ref: str) -> Dict[str, Any]:
        if not ref.startswith("#/"):
            raise SchemaError(f"unsupported $ref {ref}")
        node: Any = self.root
        for part in ref[2:].split("/"):
            node = node[part]
        return node

    def type_ok(self, value: Any, t: str) -> bool:
        if t == "object":
            return isinstance(value, dict)
        if t == "array":
            return isinstance(value, list)
        if t == "string":
            return isinstance(value, str)
        if t == "boolean":
            return isinstance(value, bool)
        if t == "integer":
            return isinstance(value, int) and not isinstance(value, bool)
        if t == "number":
            return isinstance(value, (int, float)) and not isinstance(value, bool)
        if t == "null":
            return value is None
        raise SchemaError(f"unsupported type {t}")

    def check(self, value: Any, schema: Dict[str, Any], path: str) -> List[str]:
        errs: List[str] = []
        unknown = set(schema) - SUPPORTED
        if unknown:
            raise SchemaError(f"unsupported keyword(s) {sorted(unknown)} at {path}")
        if "$ref" in schema:
            errs += self.check(value, self.resolve(schema["$ref"]), path)
        if "anyOf" in schema:
            if not any(not self.check(value, s, path) for s in schema["anyOf"]):
                errs.append(f"{path}: matches none of the allowed forms")
            return errs
        if "type" in schema:
            types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
            if not any(self.type_ok(value, t) for t in types):
                return errs + [f"{path}: wrong type, expected {'/'.join(types)}"]
        if "const" in schema and (value != schema["const"] or type(value) is not type(schema["const"])):
            errs.append(f"{path}: must be the fixed value {json.dumps(schema['const'])}")
        if "enum" in schema and not any(value == e and type(value) is type(e) for e in schema["enum"]):
            errs.append(f"{path}: not one of the allowed values")
        if isinstance(value, str):
            if "minLength" in schema and len(value) < schema["minLength"]:
                errs.append(f"{path}: too short")
            if "maxLength" in schema and len(value) > schema["maxLength"]:
                errs.append(f"{path}: too long")
            if "pattern" in schema and not re.search(schema["pattern"], value):
                errs.append(f"{path}: does not match the allowed pattern")
            if schema.get("format") == "date-time" and parse_time(value) is None:
                errs.append(f"{path}: not an RFC 3339 date-time")
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            if "minimum" in schema and value < schema["minimum"]:
                errs.append(f"{path}: below minimum")
            if "maximum" in schema and value > schema["maximum"]:
                errs.append(f"{path}: above maximum")
        if isinstance(value, list):
            if "minItems" in schema and len(value) < schema["minItems"]:
                errs.append(f"{path}: too few items")
            if "maxItems" in schema and len(value) > schema["maxItems"]:
                errs.append(f"{path}: too many items")
            if schema.get("uniqueItems"):
                seen = [json.dumps(v, sort_keys=True) for v in value]
                if len(seen) != len(set(seen)):
                    errs.append(f"{path}: duplicate items")
            if "items" in schema:
                for i, item in enumerate(value):
                    errs += self.check(item, schema["items"], f"{path}[{i}]")
        if isinstance(value, dict):
            props = schema.get("properties", {})
            for key in schema.get("required", []):
                if key not in value:
                    errs.append(f"{path}: missing required field '{key}'")
            for key, item in value.items():
                if key in props:
                    errs += self.check(item, props[key], f"{path}.{key}")
                else:
                    extra = schema.get("additionalProperties", True)
                    if extra is False:
                        errs.append(f"{path}: unknown field (not allowed by the schema)")
                    elif isinstance(extra, dict):
                        errs += self.check(item, extra, f"{path}.<key>")
        return errs


# ---------------------------------------------------------------- semantics

SEV_ORDER = {"CRITICAL": 5, "HIGH": 4, "MEDIUM": 3, "LOW": 2, "INFORMATIONAL": 1, "unknown": 0}
CONTEXT_INHERITED = ("deployed", "internet_facing", "toxic_combination")
PARTIAL_GAPS = {"truncated", "permission_denied", "list_capped", "auth"}


def sev(f: Dict[str, Any]) -> int:
    w = SEV_ORDER.get(f["severity"]["wiz"], 0)
    return w if w else SEV_ORDER.get(f["severity"]["local"], 0)


def semantics_fix_findings(doc: Dict[str, Any]) -> List[str]:
    errs: List[str] = []
    findings = doc["findings"]
    mode = doc["run"]["operating_mode"]
    gap_codes = {g["code"] for g in doc["gaps"]}

    for i, f in enumerate(findings):
        p = f"$.findings[{i}]"
        ctx = f["context"]
        state = f["match"]["state"]
        if state != "exact":
            for k in CONTEXT_INHERITED:
                if ctx[k] != "unknown":
                    errs.append(f"{p}.context.{k}: S1 only an exact match inherits cloud context; must be 'unknown' when the match state is '{state}'")
        if mode == "local_only":
            if f["wiz_id"] is not None:
                errs.append(f"{p}.wiz_id: S2 local_only mode can't carry a Wiz ID")
            if f["severity"]["wiz"] != "unknown":
                errs.append(f"{p}.severity.wiz: S2 local_only mode can't carry a Wiz severity")
            for k in ("deployed", "internet_facing", "toxic_combination", "kev", "exploit_available"):
                if ctx[k] != "unknown":
                    errs.append(f"{p}.context.{k}: S2 local_only mode has no Wiz context")
        if f["status"] == "fixed_locally":
            checks = f["checks"]
            if not checks:
                errs.append(f"{p}.status: S4 'fixed_locally' needs at least one check")
            if any(c["result"] != "passed" for c in checks):
                errs.append(f"{p}.status: S4 a failed or skipped check makes it 'needs_review', not 'fixed_locally'")
            if not any(c["name"] == "wizcli_rescan" and c["result"] == "passed" for c in checks):
                errs.append(f"{p}.status: S4 'fixed_locally' needs a passing wizcli rescan")
        if f["commit"] is not None and f["status"] not in ("fixed_locally", "needs_review"):
            errs.append(f"{p}.commit: S10 only a fixed or needs-review finding can have a commit")
        basis = f["rank_basis"]
        if (basis == "exposed_secret") != (f["type"] == "secret"):
            errs.append(f"{p}.rank_basis: S7 'exposed_secret' is used for secrets and only for secrets")
        if basis == "exposed_workload" and not (state == "exact" and ctx["deployed"] == "true" and ctx["internet_facing"] == "true"):
            errs.append(f"{p}.rank_basis: S8 'exposed_workload' needs an exact match that is deployed and internet-facing")
        if basis == "toxic_combination" and not (state == "exact" and ctx["toxic_combination"] == "true"):
            errs.append(f"{p}.rank_basis: S8 'toxic_combination' needs an exact match in a toxic combination")
        if basis == "kev_or_exploit" and not (ctx["kev"] == "true" or ctx["exploit_available"] == "true"):
            errs.append(f"{p}.rank_basis: S8 'kev_or_exploit' needs kev or exploit_available 'true'")

    ranks = [f["rank"] for f in findings]
    if len(ranks) != len(set(ranks)):
        errs.append("$.findings: S7 ranks must be unique")
    secrets = [f["rank"] for f in findings if f["type"] == "secret"]
    others = [f["rank"] for f in findings if f["type"] != "secret"]
    if secrets and others and max(secrets) > min(others):
        errs.append("$.findings: S7 exposed secrets rank ahead of every other finding")
    for i, a in enumerate(findings):
        for j, b in enumerate(findings):
            if a["type"] == "secret" or b["type"] == "secret":
                continue
            if a["context"]["deployed"] == "unknown" and b["context"]["deployed"] == "false" \
                    and sev(a) >= sev(b) and a["rank"] > b["rank"] \
                    and b["rank_basis"] not in ("exposed_workload", "toxic_combination", "kev_or_exploit"):
                errs.append(f"$.findings[{i}].rank: S9 unknown deployment ranked below confirmed-undeployed $.findings[{j}] of equal or lower severity")
    by_wiz: Dict[str, List[int]] = {}
    for i, f in enumerate(findings):
        if f["wiz_id"] is not None and f["match"]["state"] == "exact":
            by_wiz.setdefault(f["wiz_id"], []).append(i)
    for idx in by_wiz.values():
        if len(idx) > 1:
            errs.append(f"$.findings{idx}: S14 one Wiz record is an exact match for more than one local finding; records were merged or the match is ambiguous")

    if mode == "stopped" and (findings or doc["outcome"] != "blocked"):
        errs.append("$.outcome: S3 'stopped' mode reports no findings and ends 'blocked'")
    if doc["local_scan"]["status"] != "ran" and mode in ("full", "local_only"):
        errs.append("$.run.operating_mode: S3 full and local_only modes need a local scan that ran")
    if doc["outcome"] == "complete" and gap_codes & PARTIAL_GAPS:
        errs.append("$.outcome: S5 a capped, permission-limited or auth-blocked result can't be 'complete'")
    if doc["outcome"] == "no_findings" and findings:
        errs.append("$.outcome: S6 'no_findings' with findings listed")
    if doc["outcome"] == "no_findings" and doc["local_scan"]["status"] != "ran":
        errs.append("$.outcome: S6 'no_findings' needs a local scan that ran; a missing scan is not 'no findings'")
    overlap = set(doc["changed_files"]) & set(doc["preexisting_changes"])
    if overlap:
        errs.append(f"$.changed_files: S11 {len(overlap)} file(s) also had the user's uncommitted changes")
    lim = doc["limits"]
    if doc["run"]["headless"] and len(doc["changed_files"]) > lim["max_changed_files"]:
        errs.append("$.changed_files: S12 headless run changed more files than its limit")
    return errs


SEMANTICS = {"wiz-agent-skills/fix-findings/v1": semantics_fix_findings}


def freshness(doc: Dict[str, Any], args: argparse.Namespace) -> List[str]:
    errs: List[str] = []
    run = doc.get("run", {})
    if args.run_id is not None and run.get("run_id") != args.run_id:
        errs.append("$.run.run_id: F1 artifact is from another run (stale or foreign)")
    created = parse_time(run.get("created_at", ""))
    now = datetime.now(timezone.utc)
    if created is not None:
        if created > now + timedelta(minutes=5):
            errs.append("$.run.created_at: F2 in the future")
        if args.not_before:
            nb = parse_time(args.not_before)
            if nb is None:
                raise SystemExit("validate-output: --not-before must be an RFC 3339 date-time")
            if created < nb:
                errs.append("$.run.created_at: F3 created before this run started (stale)")
        if args.max_age_minutes is not None and now - created > timedelta(minutes=args.max_age_minutes):
            errs.append("$.run.created_at: F4 older than the allowed age (stale)")
    return errs


def load_schema(doc: Any, explicit: Optional[str]) -> Dict[str, Any]:
    if explicit:
        return json.loads(Path(explicit).read_text(encoding="utf-8"))
    wanted = doc.get("schema") if isinstance(doc, dict) else None
    for f in sorted(SCHEMA_DIR.glob("*.schema.json")):
        s = json.loads(f.read_text(encoding="utf-8"))
        if s.get("$id") == wanted:
            return s
    raise LookupError("no bundled schema matches the document's 'schema' field")


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser(description="Validate a wiz-agent-skills JSON output (offline).")
    ap.add_argument("file")
    ap.add_argument("--schema", help="schema file (default: matched by the document's 'schema' field)")
    ap.add_argument("--run-id", help="expected run.run_id")
    ap.add_argument("--not-before", help="reject artifacts created before this RFC 3339 time")
    ap.add_argument("--max-age-minutes", type=int, help="reject artifacts older than this")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)

    try:
        raw = Path(args.file).read_text(encoding="utf-8")
    except OSError as e:
        print(f"validate-output: can't read file: {e.strerror}", file=sys.stderr)
        return 2
    try:
        doc = json.loads(raw)
    except json.JSONDecodeError as e:
        print(f"INVALID: not valid JSON (line {e.lineno}, column {e.colno})")
        return 1
    try:
        schema = load_schema(doc, args.schema)
    except LookupError as e:
        print(f"INVALID: {e}")
        return 1
    except (OSError, json.JSONDecodeError) as e:
        print(f"validate-output: can't load schema: {e}", file=sys.stderr)
        return 2

    v = Validator(schema)
    try:
        errs = v.check(doc, schema, "$")
    except SchemaError as e:
        print(f"validate-output: schema uses something this validator doesn't support: {e}", file=sys.stderr)
        return 2
    if not errs:
        sem = SEMANTICS.get(schema.get("$id", ""))
        if sem is not None:
            errs += sem(doc)
    if isinstance(doc, dict):
        errs += freshness(doc, args)

    if errs:
        print(f"INVALID: {len(errs)} problem(s)")
        for e in errs[:100]:
            print(f"  - {e}")
        return 1
    if not args.quiet:
        print(f"VALID: {schema.get('$id')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
