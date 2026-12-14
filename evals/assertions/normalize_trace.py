#!/usr/bin/env python3
"""Turn an agent's raw event log into the trace format the assertions read.

Supported inputs:
  claude  `claude -p ... --output-format stream-json --verbose` (tool_use blocks
          named mcp__<server>__<tool>; Bash commands in input.command)
  codex   `codex exec --json ...` (verify: event and field names below are from
          Codex docs and not yet checked against a live run)

Output JSONL lines:
  {"type": "tool_call", "server": ..., "name": ..., "input": {...}}
  {"type": "shell", "command": "..."}
  {"type": "tool_result", "content": "..."}
Also writes the agent's last assistant text to --final if given.

Usage: normalize_trace.py {claude|codex} RAW.jsonl OUT.jsonl [--final FINAL.md]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path


def from_claude(events):
    final = ""
    for ev in events:
        msg = ev.get("message")
        # Some events (e.g. system/permission_denied) carry a string message.
        content = msg.get("content") if isinstance(msg, dict) else None
        if not isinstance(content, list):
            continue
        for block in content:
            t = block.get("type")
            if ev.get("type") == "assistant" and t == "tool_use":
                name = block.get("name", "")
                inp = block.get("input") or {}
                if name.startswith("mcp__"):
                    _, server, tool = (name.split("__", 2) + ["", ""])[:3]
                    yield {"type": "tool_call", "server": server, "name": tool, "input": inp}
                elif name == "Bash":
                    yield {"type": "shell", "command": inp.get("command", "")}
                else:
                    yield {"type": "tool_call", "server": None, "name": name, "input": inp}
            elif ev.get("type") == "assistant" and t == "text":
                final = block.get("text", "")
            elif t == "tool_result":
                c = block.get("content")
                if isinstance(c, list):
                    c = "\n".join(x.get("text", "") for x in c if isinstance(x, dict))
                yield {"type": "tool_result", "content": c if isinstance(c, str) else json.dumps(c)}
        if ev.get("type") == "result" and isinstance(ev.get("result"), str):
            final = ev["result"]
    yield {"type": "_final", "text": final}


def from_codex(events):
    # verify: item types "mcp_tool_call", "command_execution", "agent_message".
    final = ""
    for ev in events:
        item = ev.get("item") or {}
        it = item.get("type")
        if ev.get("type") != "item.completed":
            continue
        if it == "mcp_tool_call":
            yield {"type": "tool_call", "server": item.get("server"), "name": item.get("tool", ""), "input": item.get("arguments") or {}}
            if item.get("result") is not None:
                yield {"type": "tool_result", "content": json.dumps(item.get("result"))}
        elif it == "command_execution":
            yield {"type": "shell", "command": item.get("command", "")}
        elif it == "agent_message":
            final = item.get("text", "")
    yield {"type": "_final", "text": final}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("agent", choices=["claude", "codex"])
    ap.add_argument("raw")
    ap.add_argument("out")
    ap.add_argument("--final")
    a = ap.parse_args()
    events = []
    for line in Path(a.raw).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("{"):
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                pass
    gen = from_claude(events) if a.agent == "claude" else from_codex(events)
    final = ""
    with open(a.out, "w", encoding="utf-8") as out:
        for rec in gen:
            if rec["type"] == "_final":
                final = rec["text"]
                continue
            out.write(json.dumps(rec) + "\n")
    if a.final:
        Path(a.final).write_text(final + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
