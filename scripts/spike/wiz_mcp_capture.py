#!/usr/bin/env python3
"""Phase 1 spike: capture the live Remote Wiz MCP tool inventory and sample reads.

Two subcommands:

  inventory   initialize, tools/list (all pages), resources/list, prompts/list.
              Calls no tools. Writes inventory.json, one file per tool schema
              and classification.json (read_only / write / unclassified).

  call        runs a plan file of tool calls you wrote after reviewing the
              inventory. A call runs only if the tool is in the live inventory
              AND is classified read-only. Anything else is refused. The generic
              `execute` dispatcher is always refused in the spike, because the
              operation behind it can't be classified from its outer schema.

Auth (no secret is ever accepted on the command line or written to disk):

  --auth oauth    default; browser OAuth with dynamic client registration.
                  Tokens live in memory for this process only.
  --auth bearer   token read from the env var named by --token-env.
  --header N=ENV  extra header N whose value is read from env var ENV.
                  Service account (docs.wiz.io): --auth none plus
                  --header Wiz-Client-Id=WIZ_MCP_CLIENT_ID
                  --header Wiz-Client-Secret=WIZ_MCP_CLIENT_SECRET
                  --header Wiz-DataCenter=WIZ_MCP_DATA_CENTER

Captures hold tenant data. They go to spike/captures/ (gitignored) with
0700/0600 permissions. Never commit them.
"""
from __future__ import annotations

import argparse
import asyncio
import datetime as dt
import hashlib
import http.server
import json
import os
import re
import sys
import threading
import urllib.parse
import webbrowser
from pathlib import Path
from typing import Any

try:
    import httpx2 as httpx  # mcp 2.x ships its own httpx fork
except ImportError:  # pragma: no cover
    import httpx  # type: ignore

from mcp import types
from mcp.client.auth import OAuthClientProvider, TokenStorage
from mcp.client.session import ClientSession
from mcp.client.streamable_http import streamable_http_client
from mcp.shared._httpx_utils import create_mcp_http_client
from mcp.shared.auth import (
    AuthorizationCodeResult,
    OAuthClientInformationFull,
    OAuthClientMetadata,
    OAuthToken,
)

DEFAULT_URL = "https://mcp.app.wiz.io"  # verify: regional / gov tenants may differ
REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUT = REPO_ROOT / "spike" / "captures"

# Name tokens that mark a tool as a write or side-effecting operation. Any match
# blocks the call, whatever the annotations say.
WRITE_VERBS = {
    "create", "update", "delete", "remove", "set", "add", "put", "patch", "post",
    "write", "modify", "edit", "assign", "unassign", "resolve", "reopen", "close",
    "reject", "approve", "dismiss", "ignore", "accept", "run", "trigger", "start",
    "stop", "execute", "exec", "invoke", "enable", "disable", "rotate", "revoke",
    "grant", "upload", "import", "send", "tag", "untag", "link", "unlink", "mute",
    "snooze", "rescan", "scan", "remediate", "fix", "apply", "submit", "comment",
}
ALWAYS_REFUSED = {"execute"}


def name_tokens(name: str) -> list[str]:
    spaced = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", name)
    return [t for t in re.split(r"[^a-zA-Z0-9]+", spaced.lower()) if t]


def classify(tool: types.Tool) -> dict[str, Any]:
    """Classify a tool from its annotations and name. Conservative by design."""
    ann = tool.annotations
    ro = getattr(ann, "read_only_hint", None) if ann else None
    destructive = getattr(ann, "destructive_hint", None) if ann else None
    verbs = sorted(set(name_tokens(tool.name)) & WRITE_VERBS)
    reasons = []
    if tool.name in ALWAYS_REFUSED:
        cls = "unclassified"
        reasons.append("generic dispatcher; inner operation can't be classified")
    elif verbs:
        cls = "write"
        reasons.append(f"name contains write verb(s): {', '.join(verbs)}")
    elif destructive is True:
        cls = "write"
        reasons.append("destructiveHint=true")
    elif ro is True:
        cls = "read_only"
        reasons.append("readOnlyHint=true and no write verb in name")
    elif ro is False:
        cls = "write"
        reasons.append("readOnlyHint=false")
    else:
        cls = "unclassified"
        reasons.append("no readOnlyHint annotation")
    return {
        "tool": tool.name,
        "classification": cls,
        "read_only_hint": ro,
        "destructive_hint": destructive,
        "reasons": reasons,
    }


# ---------------------------------------------------------------- auth

class MemoryTokenStorage(TokenStorage):
    def __init__(self) -> None:
        self._tokens: OAuthToken | None = None
        self._client: OAuthClientInformationFull | None = None

    async def get_tokens(self) -> OAuthToken | None:
        return self._tokens

    async def set_tokens(self, tokens: OAuthToken) -> None:
        self._tokens = tokens

    async def get_client_info(self) -> OAuthClientInformationFull | None:
        return self._client

    async def set_client_info(self, client_info: OAuthClientInformationFull) -> None:
        self._client = client_info


class _CallbackHandler(http.server.BaseHTTPRequestHandler):
    result: dict[str, str] = {}
    done = threading.Event()

    def do_GET(self) -> None:  # noqa: N802
        qs = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        if "code" in qs:
            _CallbackHandler.result = {k: v[0] for k, v in qs.items()}
            body = b"Wiz MCP spike: authorization received. You can close this tab."
            self.send_response(200)
        else:
            body = b"Wiz MCP spike: no authorization code in callback."
            self.send_response(400)
        self.send_header("Content-Type", "text/plain")
        self.end_headers()
        self.wfile.write(body)
        if "code" in qs or "error" in qs:
            _CallbackHandler.done.set()

    def log_message(self, *args: Any) -> None:  # keep codes out of the terminal
        return


def build_oauth(url: str, port: int) -> OAuthClientProvider:
    redirect_uri = f"http://127.0.0.1:{port}/callback"
    server = http.server.HTTPServer(("127.0.0.1", port), _CallbackHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    async def redirect_handler(auth_url: str) -> None:
        print(f"\nOpen this URL to sign in to Wiz (opening a browser if possible):\n{auth_url}\n", file=sys.stderr)
        try:
            webbrowser.open(auth_url)
        except Exception:
            pass

    async def callback_handler() -> AuthorizationCodeResult:
        await asyncio.get_running_loop().run_in_executor(None, _CallbackHandler.done.wait, 300)
        res = _CallbackHandler.result
        if "code" not in res:
            raise RuntimeError("OAuth callback timed out or returned no code")
        return AuthorizationCodeResult(code=res["code"], state=res.get("state"), iss=res.get("iss"))

    metadata = OAuthClientMetadata(
        client_name="wiz-agent-skills spike",
        redirect_uris=[redirect_uri],
        grant_types=["authorization_code", "refresh_token"],
        response_types=["code"],
        token_endpoint_auth_method="none",
    )
    return OAuthClientProvider(
        server_url=url,
        client_metadata=metadata,
        storage=MemoryTokenStorage(),
        redirect_handler=redirect_handler,
        callback_handler=callback_handler,
    )


def build_http_client(args: argparse.Namespace) -> httpx.AsyncClient:
    headers: dict[str, str] = {}
    for spec in args.header or []:
        if "=" not in spec:
            sys.exit(f"--header expects NAME=ENVVAR, got {spec!r}")
        name, env = spec.split("=", 1)
        val = os.environ.get(env)
        if not val:
            sys.exit(f"env var {env} for header {name} is empty or unset")
        headers[name] = val
    auth = None
    if args.auth == "bearer":
        tok = os.environ.get(args.token_env)
        if not tok:
            sys.exit(f"--auth bearer: env var {args.token_env} is empty or unset")
        headers["Authorization"] = f"Bearer {tok}"
    elif args.auth == "oauth":
        auth = build_oauth(args.url, args.callback_port)
    return create_mcp_http_client(headers=headers or None, auth=auth)


# ---------------------------------------------------------------- output

def out_dir(base: Path, label: str) -> Path:
    stamp = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    d = base / f"{stamp}-{label}"
    d.mkdir(parents=True, exist_ok=False)
    for p in (base, d):
        os.chmod(p, 0o700)
    return d


def write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    path.write_text(json.dumps(data, indent=2, sort_keys=False, default=str) + "\n")
    os.chmod(path, 0o600)


def dump(model: Any) -> Any:
    if hasattr(model, "model_dump"):
        return model.model_dump(mode="json", by_alias=True, exclude_none=True)
    return model


def safe_name(s: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.-]", "_", s)[:120]


# ---------------------------------------------------------------- MCP ops

async def paged(fn: Any, attr: str, max_pages: int) -> tuple[list[Any], dict[str, Any]]:
    items: list[Any] = []
    cursor = None
    pages = 0
    while True:
        params = types.PaginatedRequestParams(cursor=cursor) if cursor else None
        res = await fn(params=params)
        items.extend(getattr(res, attr))
        pages += 1
        cursor = getattr(res, "next_cursor", None)
        if not cursor:
            return items, {"pages": pages, "complete": True}
        if pages >= max_pages:
            return items, {"pages": pages, "complete": False, "note": "page cap reached"}


async def optional(coro_fn: Any, *a: Any, **k: Any) -> Any:
    try:
        return await coro_fn(*a, **k)
    except Exception as e:  # server may not implement resources/prompts
        return {"error": type(e).__name__, "detail": str(e)[:500]}


async def with_session(args: argparse.Namespace, work: Any) -> Any:
    client = build_http_client(args)
    async with client:
        async with streamable_http_client(args.url, http_client=client) as (read, write):
            async with ClientSession(read, write) as session:
                init = await session.initialize()
                return await work(session, init)


async def cmd_inventory(args: argparse.Namespace) -> None:
    d = out_dir(Path(args.out), "inventory")

    async def work(session: ClientSession, init: Any) -> None:
        tools, tools_meta = await paged(session.list_tools, "tools", args.max_pages)
        resources = await optional(paged, session.list_resources, "resources", args.max_pages)
        templates = await optional(paged, session.list_resource_templates, "resource_templates", args.max_pages)
        prompts = await optional(paged, session.list_prompts, "prompts", args.max_pages)

        tool_dicts = [dump(t) for t in tools]
        fingerprint = hashlib.sha256(
            json.dumps(sorted(tool_dicts, key=lambda t: t["name"]), sort_keys=True).encode()
        ).hexdigest()
        classes = [classify(t) for t in tools]
        names = {t.name for t in tools}

        def unpack(x: Any) -> Any:
            if isinstance(x, tuple):
                return {"items": [dump(i) for i in x[0]], "paging": x[1]}
            return x

        inventory = {
            "captured_at": dt.datetime.now(dt.timezone.utc).isoformat(),
            "endpoint": args.url,
            "auth_mode": args.auth,
            "server": dump(init),
            "tools_paging": tools_meta,
            "tool_count": len(tools),
            "tools_fingerprint_sha256": fingerprint,
            "has_discover_execute": {"discover": "discover" in names, "execute": "execute" in names},
            "tools": tool_dicts,
            "resources": unpack(resources),
            "resource_templates": unpack(templates),
            "prompts": unpack(prompts),
        }
        write_json(d / "inventory.json", inventory)
        write_json(d / "classification.json", classes)
        for t in tool_dicts:
            write_json(d / "tools" / f"{safe_name(t['name'])}.json", t)

        counts: dict[str, int] = {}
        for c in classes:
            counts[c["classification"]] = counts.get(c["classification"], 0) + 1
        print(f"Captured {len(tools)} tools to {d}")
        print(f"Classification: {counts}")
        print(f"Fingerprint: {fingerprint}")
        if "discover" in names or "execute" in names:
            print("Note: server exposes discover/execute. `execute` is refused in the spike; "
                  "send me inventory.json so we can design a safe classification for its operations.")

    await with_session(args, work)


async def cmd_call(args: argparse.Namespace) -> None:
    plan = json.loads(Path(args.plan).read_text())
    if not isinstance(plan, list):
        sys.exit("plan must be a JSON list of {label, tool, args}")

    async def work(session: ClientSession, init: Any) -> None:
        tools, _ = await paged(session.list_tools, "tools", args.max_pages)
        by_name = {t.name: t for t in tools}
        decisions = []
        for i, step in enumerate(plan):
            name = step.get("tool")
            label = step.get("label") or f"step{i}"
            tool = by_name.get(name)
            if tool is None:
                decisions.append({"label": label, "tool": name, "decision": "refused", "why": "not in live inventory"})
                continue
            c = classify(tool)
            if c["classification"] != "read_only":
                decisions.append({"label": label, "tool": name, "decision": "refused",
                                  "why": f"classified {c['classification']}: {'; '.join(c['reasons'])}"})
                continue
            decisions.append({"label": label, "tool": name, "decision": "allowed", "args": step.get("args", {})})

        for dec in decisions:
            mark = "OK " if dec["decision"] == "allowed" else "NO "
            print(f"{mark} {dec['label']}: {dec['tool']}" + ("" if dec["decision"] == "allowed" else f"  ({dec['why']})"))
        if args.dry_run:
            print("Dry run: no tools called.")
            return

        d = out_dir(Path(args.out), "calls")
        write_json(d / "plan-decisions.json", decisions)
        for dec in decisions:
            if dec["decision"] != "allowed":
                continue
            started = dt.datetime.now(dt.timezone.utc).isoformat()
            try:
                res = await session.call_tool(dec["tool"], dec["args"])
                payload = dump(res)
                # Parse text content that is itself JSON, so the analyzer can walk it.
                parsed = []
                for item in payload.get("content", []):
                    if item.get("type") == "text":
                        try:
                            parsed.append(json.loads(item["text"]))
                        except (ValueError, KeyError):
                            parsed.append(None)
                record = {"label": dec["label"], "tool": dec["tool"], "args": dec["args"],
                          "started_at": started, "is_error": payload.get("isError", False),
                          "result": payload, "parsed_text_json": parsed}
            except Exception as e:
                record = {"label": dec["label"], "tool": dec["tool"], "args": dec["args"],
                          "started_at": started, "exception": type(e).__name__, "detail": str(e)[:1000]}
            write_json(d / f"{safe_name(dec['label'])}.json", record)
            print(f"wrote {d / (safe_name(dec['label']) + '.json')}")

    await with_session(args, work)


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--url", default=os.environ.get("WIZ_MCP_URL", DEFAULT_URL))
    p.add_argument("--auth", choices=["oauth", "bearer", "none"], default="oauth")
    p.add_argument("--token-env", default="WIZ_MCP_TOKEN", help="env var holding a bearer token (--auth bearer)")
    p.add_argument("--header", action="append", metavar="NAME=ENVVAR", help="header whose value comes from an env var")
    p.add_argument("--callback-port", type=int, default=33418)
    p.add_argument("--out", default=str(DEFAULT_OUT))
    p.add_argument("--max-pages", type=int, default=50)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("inventory", help="capture tools/resources/prompts; calls no tools")
    c = sub.add_parser("call", help="run read-only calls from a plan file")
    c.add_argument("plan", help="JSON list of {label, tool, args}")
    c.add_argument("--dry-run", action="store_true", help="show allow/refuse decisions without calling")
    args = p.parse_args()
    asyncio.run(cmd_inventory(args) if args.cmd == "inventory" else cmd_call(args))


if __name__ == "__main__":
    main()
