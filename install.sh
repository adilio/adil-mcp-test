#!/usr/bin/env bash
# wiz-agent-skills project installer (Phase 1: Claude Code and Codex).
#
# Usage: install.sh [--project DIR] [--agents claude,codex] [--dry-run] [--yes]
#                   [--uninstall] [--link | --copy] [--codex-home [DIR]] [--url URL]
#                   [--auth oauth|service-account]
#
#   --project DIR     repo to install into (default: current directory)
#   --agents LIST     claude, codex or both (default: from the manifest on a
#                     reinstall, otherwise the agents found on PATH)
#   --dry-run         print every change, write nothing
#   --yes             don't ask for confirmation
#   --uninstall       remove only what the manifest lists
#   --link | --copy   Claude Code skill folder: symlinks (default) or copies
#   --codex-home DIR  put the Codex MCP entry in DIR/config.toml (default DIR:
#                     $CODEX_HOME or ~/.codex) instead of the repo's
#                     .codex/config.toml; the file is backed up first
#   --url URL         Wiz MCP endpoint (default https://mcp.app.wiz.io). Member
#                     tenants: https://mcp.app.wiz.io/tenant/<ID>; add
#                     ?mode=explicit to list every tool instead of the gateway
#                     pair (discover, execute)
#   --auth MODE       oauth (default): each user signs in with their Wiz login.
#                     service-account: headers read from WIZ_MCP_CLIENT_ID,
#                     WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER (a Wiz MCP
#                     Integration); no secret is written
#
# Needs bash and Python 3.8+ (standard library only).
# Exit: 0 done (or nothing to do), 1 stopped by a conflict or check, 2 usage.
set -euo pipefail

VERSION="0.1.0-alpha.1"
SKILLS="wiz-core wiz-fix-findings"
DEFAULT_URL="https://mcp.app.wiz.io" # docs.wiz.io; Wiz MCP is not offered on Wiz for Gov
MANIFEST_REL=".agents/wiz-skills.manifest.json"

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TARGET_ARG="."
AGENTS=""
DRY=0
YES=0
UNINSTALL=0
LINKMODE=""
CODEX_HOME_DIR=""
URL=""
AUTH=""

usage() { sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }
bad_usage() { printf 'install: %s\n\n' "$*" >&2; usage >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --project) [ $# -ge 2 ] || bad_usage "--project needs a directory"; TARGET_ARG="$2"; shift 2 ;;
    --agents) [ $# -ge 2 ] || bad_usage "--agents needs a list"; AGENTS="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --yes|-y) YES=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    --link) LINKMODE="link"; shift ;;
    --copy) LINKMODE="copy"; shift ;;
    --codex-home)
      if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then CODEX_HOME_DIR="$2"; shift 2
      else CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"; shift; fi ;;
    --url) [ $# -ge 2 ] || bad_usage "--url needs a value"; URL="$2"; shift 2 ;;
    --auth) [ $# -ge 2 ] || bad_usage "--auth needs oauth or service-account"; AUTH="$2"; shift 2 ;;
    --global|--update) bad_usage "$1 is not part of the Phase 1 installer" ;;
    -h|--help) usage; exit 0 ;;
    *) bad_usage "unknown option: $1" ;;
  esac
done

PY=""
for c in python3 python; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' 2>/dev/null; then
    PY="$c"; break
  fi
done
[ -n "$PY" ] || die "Python 3.8+ is required (standard library only)."

[ -d "$TARGET_ARG" ] || die "no such directory: $TARGET_ARG"
TARGET="$(cd "$TARGET_ARG" && pwd -P)"
[ "$TARGET" != "$SRC" ] || die "run the installer from your own repo (or pass --project); this is the source repo."
git -C "$TARGET" rev-parse --is-inside-work-tree >/dev/null 2>&1 || \
  echo "install: note: $TARGET is not a git repo; installing anyway." >&2

MANIFEST="$TARGET/$MANIFEST_REL"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"; mkdir -p "$STAGE"
OLDMAN="$WORK/oldman.tsv"; : >"$OLDMAN"
NEWMAN="$WORK/newman.tsv"; : >"$NEWMAN"
PLAN_RM="$WORK/plan_rm.tsv"; : >"$PLAN_RM"
PLAN_WR="$WORK/plan_wr.tsv"; : >"$PLAN_WR"
PLAN_LN="$WORK/plan_ln.tsv"; : >"$PLAN_LN"
REPORT="$WORK/report.txt"; : >"$REPORT"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
N=0

# ------------------------------------------------------------------ helpers

# Python helper for JSON, TOML and manifest work. Never prints config values.
read -r -d '' PYHELPER <<'PYEOF' || true
import hashlib, json, re, sys
from datetime import datetime, timezone

def canon(v):
    return json.dumps(v, sort_keys=True, separators=(",", ":"))

def sha(s):
    return hashlib.sha256(s.encode("utf-8")).hexdigest()

def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)

def write_json(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")

SECRET_PATTERNS = [
    (r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}", "a JWT"),
    (r"(?i)bearer\s+(?!\$\{)[A-Za-z0-9._~+/=-]{12,}", "a bearer token"),
    (r"AKIA[0-9A-Z]{16}", "an AWS access key"),
    (r"(?i)(secret|token|passw(or)?d|api[_-]?key|client[_-]?secret|authorization)[\"']?\s*[:=]\s*[\"'](?!\$\{)[^\"'\s]{8,}", "a credential-like value"),
    (r"-----BEGIN [A-Z ]*PRIVATE KEY-----", "a private key"),
]
ENV_NAME = re.compile(r"^[A-Z_][A-Z0-9_]*$")
ENV_REF = re.compile(r"^(Bearer )?\$\{[A-Za-z_][A-Za-z0-9_]*(:-[^}]*)?\}$")
URL_SECRET = re.compile(r"(?i)[?&](token|key|secret|password|passwd|auth|sig|signature|code|access_token|client_secret)=")

def scan_text(text):
    for pat, what in SECRET_PATTERNS:
        if re.search(pat, text):
            return what
    return None

def check_url(url):
    if re.search(r'[\s"\\|<>`]', url):
        return "the MCP URL has characters that aren't allowed"
    if not re.match(r"^https://[^\s/]+", url):
        return "the MCP URL must start with https://"
    if re.match(r"^https://[^/]*@", url):
        return "the MCP URL contains credentials"
    if URL_SECRET.search(url):
        return "the MCP URL carries a credential-like query parameter"
    return None

def secret_scan_json_entry(entry):
    if not isinstance(entry, dict):
        return "the wiz entry is not an object"
    for k, v in entry.items():
        if k == "headers":
            if not isinstance(v, dict):
                return "headers is not an object"
            for hv in v.values():
                if not isinstance(hv, str) or not ENV_REF.match(hv):
                    return "a header holds a literal value; use ${ENV_VAR} references only"
        elif k == "url":
            p = check_url(v if isinstance(v, str) else "")
            if p:
                return p
        elif k not in ("type",):
            return "unexpected key in the wiz entry: " + k
    return scan_text(canon(entry))

def secret_scan_toml(text):
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if re.match(r"^bearer_token\s*=", s):
            return "a literal bearer_token; use bearer_token_env_var"
        if re.match(r"^http_headers\s*=", s) or re.match(r"^\[mcp_servers\.wiz\.http_headers\]", s):
            return "literal http_headers; use env_http_headers (env var names only)"
        if re.match(r"^env_http_headers\s*=", s):
            pairs = re.findall(r'"([^"]*)"\s*=\s*"([^"]*)"', s)
            if not pairs or any(not ENV_NAME.match(v) for _, v in pairs):
                return "env_http_headers must map each header to an env var NAME"
            continue
        m = re.match(r'^url\s*=\s*"([^"]*)"', s)
        if m:
            p = check_url(m.group(1))
            if p:
                return p
        what = scan_text(s)
        if what:
            return what
    return None

def toml_parse(text):
    try:
        import tomllib
    except ImportError:
        return None, "no-tomllib"
    try:
        return tomllib.loads(text), None
    except Exception:
        return None, "invalid"

WIZ_TABLE = re.compile(r'^\s*\[\s*mcp_servers\s*\.\s*"?wiz"?\s*[\].]', re.M)
WIZ_DOTTED = re.compile(r'^\s*mcp_servers\s*\.\s*"?wiz"?\s*[.=]', re.M)

def main():
    cmd, a = sys.argv[1], sys.argv[2:]
    if cmd == "manifest-read":
        m = load_json(a[0])
        if m.get("schema") != "wiz-agent-skills/manifest/v1":
            print("unsupported manifest schema", file=sys.stderr); return 3
        print("meta\tagents\t" + ",".join(m.get("agents", [])))
        print("meta\tlink_mode\t" + m.get("link_mode", "link"))
        print("meta\turl\t" + m.get("url", ""))
        print("meta\tauth\t" + m.get("auth", ""))
        print("meta\tversion\t" + m.get("version", ""))
        for e in m.get("entries", []):
            k = e["kind"]
            if "\t" in e["path"] or "\n" in e["path"]:
                print("bad path in manifest", file=sys.stderr); return 3
            if k == "file":
                print("file\t%s\t%s" % (e["path"], e["sha256"]))
            elif k == "link":
                print("link\t%s\t%s" % (e["path"], e["target"]))
            elif k == "block":
                print("block\t%s\t%s\t%d\t%d" % (e["path"], e["sha256"], int(e["created_file"]), int(e["separator_added"])))
            elif k == "json_key":
                print("jsonkey\t%s\t%s\t%d" % (e["path"], e["sha256"], int(e["created_file"])))
        return 0
    if cmd == "manifest-write":
        tsv, out, old, version, commit, agents, link_mode, url, auth = a
        entries = []
        with open(tsv, encoding="utf-8") as f:
            for line in f:
                p = line.rstrip("\n").split("\t")
                if p[0] == "file":
                    entries.append({"kind": "file", "path": p[1], "sha256": p[2]})
                elif p[0] == "link":
                    entries.append({"kind": "link", "path": p[1], "target": p[2]})
                elif p[0] == "block":
                    entries.append({"kind": "block", "path": p[1], "marker": "wiz-agent-skills", "sha256": p[2], "created_file": p[3] == "1", "separator_added": p[4] == "1"})
                elif p[0] == "jsonkey":
                    entries.append({"kind": "json_key", "path": p[1], "key": "mcpServers.wiz", "sha256": p[2], "created_file": p[3] == "1"})
        m = {"schema": "wiz-agent-skills/manifest/v1", "version": version, "source_commit": commit,
             "installed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
             "agents": [x for x in agents.split(",") if x], "link_mode": link_mode, "url": url,
             "auth": auth, "entries": entries}
        if old != "-":
            try:
                o = load_json(old)
                o2 = dict(o); m2 = dict(m)
                o2.pop("installed_at", None); m2.pop("installed_at", None)
                if canon(o2) == canon(m2):
                    return 10
            except (OSError, ValueError):
                pass
        write_json(out, m)
        return 0
    if cmd == "json-merge":
        existing, template, url, owned, out = a
        entry = load_json(template)["mcpServers"]["wiz"]
        entry["url"] = url
        problem = secret_scan_json_entry(entry)
        if problem:
            print(problem); return 30
        data = {}
        if existing != "-":
            try:
                data = load_json(existing)
            except ValueError:
                return 20
            if not isinstance(data, dict) or not isinstance(data.get("mcpServers", {}), dict):
                return 20
        servers = data.setdefault("mcpServers", {})
        cur = servers.get("wiz")
        if cur is not None:
            if owned != "-":
                if sha(canon(cur)) != owned:
                    return 12
            elif canon(cur) == canon(entry):
                return 10
            else:
                return 11
        if cur is not None and canon(cur) == canon(entry):
            print(sha(canon(entry))); return 13
        servers["wiz"] = entry
        write_json(out, data)
        print(sha(canon(entry)))
        return 0
    if cmd == "json-unmerge":
        path, owned, created, out = a
        try:
            data = load_json(path)
        except (OSError, ValueError):
            return 20
        servers = data.get("mcpServers") if isinstance(data, dict) else None
        if not isinstance(servers, dict) or "wiz" not in servers:
            return 13
        if sha(canon(servers["wiz"])) != owned:
            return 12
        del servers["wiz"]
        if created == "1" and not servers and list(data.keys()) == ["mcpServers"]:
            print("delete"); return 0
        write_json(out, data)
        print("write"); return 0
    if cmd == "toml-check":
        # a[0]: file with our block removed; a[1]: our block (the expected entry)
        text = open(a[0], encoding="utf-8").read()
        mine, _ = toml_parse(open(a[1], encoding="utf-8").read())
        expected = mine["mcp_servers"]["wiz"] if mine else None
        parsed, err = toml_parse(text)
        if err == "invalid":
            print("invalid"); return 0
        if parsed is not None:
            wiz = parsed.get("mcp_servers", {}).get("wiz") if isinstance(parsed.get("mcp_servers"), dict) else None
            if wiz is None:
                print("none")
            elif wiz == expected:
                print("identical")
            else:
                print("conflict")
            return 0
        print("conflict" if (WIZ_TABLE.search(text) or WIZ_DOTTED.search(text)) else "none")
        return 0
    if cmd == "toml-valid":
        parsed, err = toml_parse(open(a[0], encoding="utf-8").read())
        print("skipped" if err == "no-tomllib" else ("invalid" if err else "ok"))
        return 0
    if cmd == "secret-scan-toml":
        problem = secret_scan_toml(open(a[0], encoding="utf-8").read())
        if problem:
            print(problem); return 30
        return 0
    if cmd == "check-url":
        problem = check_url(a[0])
        if problem:
            print(problem); return 30
        return 0
    return 2

sys.exit(main())
PYEOF

py() { "$PY" -I -c "$PYHELPER" "$@"; }

sha_file() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

stage_new() { N=$((N + 1)); STAGED="$STAGE/$N"; : >"$STAGED"; }

# Absolute path for a manifest path (relative to TARGET unless absolute).
abs() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$TARGET" "$1" ;; esac; }
# Display path.
disp() { case "$1" in "$TARGET"/*) printf '%s' "${1#"$TARGET"/}" ;; *) printf '%s' "$1" ;; esac; }

old_line() { awk -F'\t' -v k="$1" -v p="$2" '$1==k && $2==p {print; exit}' "$OLDMAN"; }
old_field() { awk -F'\t' -v k="$1" -v p="$2" -v c="$3" '$1==k && $2==p {print $c; exit}' "$OLDMAN"; }
old_meta() { awk -F'\t' -v k="$1" '$1=="meta" && $2==k {print $3; exit}' "$OLDMAN"; }
new_has() { awk -F'\t' -v k="$1" -v p="$2" '$1==k && $2==p {f=1} END {exit !f}' "$NEWMAN"; }

man_add() { local IFS=$'\t'; printf '%s\n' "$*" >>"$NEWMAN"; }
plan() { local f="$1"; shift; local IFS=$'\t'; printf '%s\n' "$*" >>"$f"; }
report() { printf '%s\n' "$*" >>"$REPORT"; }

# Marker regexes per style.
marker_res() {
  case "$1" in
    md) START_RE='^<!-- wiz-agent-skills:start'; END_RE='^<!-- wiz-agent-skills:end -->[[:space:]]*$' ;;
    hash) START_RE='^# wiz-agent-skills:start'; END_RE='^# wiz-agent-skills:end[[:space:]]*$' ;;
  esac
}
count_re() { grep -cE -- "$1" "$2" || true; }
extract_block() { awk -v s="$2" -v e="$3" '$0 ~ s {on=1} on {print} on && $0 ~ e {exit}' "$1"; }
remove_block() {
  # $1 file, $2 start, $3 end, $4 1=also drop one blank line just before the block
  awk -v s="$2" -v e="$3" -v sep="$4" '
    { lines[NR]=$0 }
    END {
      for (i=1;i<=NR;i++) { if (lines[i] ~ s) { st=i } if (st && !en && lines[i] ~ e) { en=i } }
      from=st; if (sep==1 && st>1 && lines[st-1] ~ /^[[:space:]]*$/) from=st-1
      for (i=1;i<=NR;i++) if (i<from || i>en) print lines[i]
    }' "$1"
}
replace_block() {
  # $1 file, $2 start, $3 end, $4 new block file
  awk -v s="$2" -v e="$3" -v nb="$4" '
    $0 ~ s && !done { while ((getline l < nb) > 0) print l; skip=1; next }
    skip { if ($0 ~ e) { skip=0; done=1 } next }
    { print }' "$1"
}
only_blank() { ! grep -q '[^[:space:]]' "$1"; }

# ------------------------------------------------------------------ old manifest

if [ -f "$MANIFEST" ]; then
  py manifest-read "$MANIFEST" >"$OLDMAN" || die "can't read $MANIFEST_REL (unsupported or damaged). Nothing changed."
elif [ "$UNINSTALL" = 1 ]; then
  die "no $MANIFEST_REL in $TARGET, so there is nothing this installer owns. Nothing changed."
fi

# ------------------------------------------------------------------ removal planning

# Plan removal of an old manifest entry. Used for uninstall and for entries a
# reinstall no longer needs. Edited items are left in place and reported.
plan_remove_entry() {
  local kind="$1" path="$2" dest
  dest="$(abs "$path")"
  case "$kind" in
    file)
      local want; want="$(old_field file "$path" 3)"
      if [ -L "$dest" ] || [ ! -e "$dest" ]; then return 0; fi
      if [ "$(sha_file "$dest")" = "$want" ]; then plan "$PLAN_RM" rm "$dest"
      else report "left in place (edited since install): $(disp "$dest")"; fi ;;
    link)
      local want; want="$(old_field link "$path" 3)"
      if grep -qF "rmlink	$dest" "$PLAN_RM"; then return 0; fi
      if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$want" ]; then plan "$PLAN_RM" rmlink "$dest"
      elif [ -e "$dest" ] || [ -L "$dest" ]; then report "left in place (changed since install): $(disp "$dest")"; fi ;;
    block)
      local want created sep style
      want="$(old_field block "$path" 3)"; created="$(old_field block "$path" 4)"; sep="$(old_field block "$path" 5)"
      case "$path" in *.md) style=md ;; *) style="hash" ;; esac
      marker_res "$style"
      [ -f "$dest" ] || return 0
      if [ "$(count_re "$START_RE" "$dest")" != 1 ]; then report "left in place (marker block missing or duplicated): $(disp "$dest")"; return 0; fi
      stage_new; extract_block "$dest" "$START_RE" "$END_RE" >"$STAGED"
      if [ "$(sha_file "$STAGED")" != "$want" ]; then report "left in place (block edited since install): $(disp "$dest")"; return 0; fi
      stage_new; remove_block "$dest" "$START_RE" "$END_RE" "$sep" >"$STAGED"
      if [ "$created" = 1 ] && only_blank "$STAGED"; then plan "$PLAN_RM" rm "$dest"
      else
        case "$dest" in "$TARGET"/*) ;; *) plan "$PLAN_WR" backup "$dest" "$dest.wiz-skills-backup-$STAMP" ;; esac
        plan "$PLAN_WR" update "$dest" "$STAGED"
      fi ;;
    jsonkey)
      local want created rc=0 out
      want="$(old_field jsonkey "$path" 3)"; created="$(old_field jsonkey "$path" 4)"
      [ -f "$dest" ] || return 0
      stage_new
      out="$(py json-unmerge "$dest" "$want" "$created" "$STAGED")" || rc=$?
      case "$rc" in
        0) if [ "$out" = delete ]; then plan "$PLAN_RM" rm "$dest"; else plan "$PLAN_WR" update "$dest" "$STAGED"; fi ;;
        12) report "left in place (wiz entry edited since install): $(disp "$dest")" ;;
        13) ;;
        *) report "left in place (couldn't parse): $(disp "$dest")" ;;
      esac ;;
  esac
}

plan_stale() {
  local kind path rest
  while IFS=$'\t' read -r kind path rest; do
    [ "$kind" = meta ] && continue
    if [ "$UNINSTALL" = 1 ] || ! new_has "$kind" "$path"; then
      plan_remove_entry "$kind" "$path"
    fi
  done <"$OLDMAN"
}

# ------------------------------------------------------------------ install planning

# plan_file SRC REL [fresh]  ("fresh": dest sits under a link being removed)
plan_file() {
  local src="$1" rel="$2" fresh="${3:-}" dest newsha cursha oldsha op
  dest="$TARGET/$rel"
  newsha="$(sha_file "$src")"
  op=create
  if [ -z "$fresh" ] && { [ -e "$dest" ] || [ -L "$dest" ]; }; then
    [ ! -L "$dest" ] || die "$rel is a symlink the installer doesn't manage. Move it and rerun. Nothing changed."
    [ -f "$dest" ] || die "$rel exists and isn't a file. Nothing changed."
    cursha="$(sha_file "$dest")"
    oldsha="$(old_field file "$rel" 3)"
    if [ -n "$oldsha" ]; then
      [ "$cursha" = "$oldsha" ] || die "$rel was edited since install. Move your changes elsewhere (or delete the file) and rerun. Nothing changed."
    elif [ "$cursha" != "$newsha" ]; then
      die "$rel already exists and isn't managed by this installer. Move it and rerun. Nothing changed."
    else
      report "adopted identical existing file: $rel"
    fi
    if [ "$cursha" = "$newsha" ]; then op=keep; else op=update; fi
  fi
  if [ "$op" != keep ]; then
    if [ -x "$src" ]; then plan "$PLAN_WR" "$op" "$dest" "$src" x; else plan "$PLAN_WR" "$op" "$dest" "$src"; fi
  fi
  man_add file "$rel" "$newsha"
}

skill_files() {
  (cd "$SRC/.agents/skills/$1" && find . -type f ! -name '*.pyc' ! -path '*/__pycache__/*' | sed 's|^\./||' | LC_ALL=C sort)
}

plan_skills() {
  local s f
  for s in $SKILLS; do
    [ -f "$SRC/.agents/skills/$s/SKILL.md" ] || die "source skill missing: $s"
    while IFS= read -r f; do
      plan_file "$SRC/.agents/skills/$s/$f" ".agents/skills/$s/$f"
    done < <(skill_files "$s")
  done
}

plan_claude_skills() {
  local s f rel dest target cur
  for s in $SKILLS; do
    rel=".claude/skills/$s"; dest="$TARGET/$rel"; target="../../.agents/skills/$s"
    if [ "$LINKMODE" = link ]; then
      if [ -L "$dest" ]; then
        cur="$(readlink "$dest")"
        if [ "$cur" = "$target" ]; then
          [ -n "$(old_line link "$rel")" ] || report "adopted existing link: $rel"
        elif [ "$(old_field link "$rel" 3)" = "$cur" ]; then
          plan "$PLAN_RM" rmlink "$dest"; plan "$PLAN_LN" link "$dest" "$target"
        else
          die "$rel is a symlink to somewhere else. Move it and rerun. Nothing changed."
        fi
      elif [ -e "$dest" ]; then
        [ -d "$dest" ] || die "$rel exists and isn't a folder. Nothing changed."
        # Switching from --copy: every file there must be ours and unedited.
        while IFS= read -r f; do
          [ -n "$(old_line file "$rel/$f")" ] || die "$rel holds files the installer doesn't manage ($rel/$f). Move them and rerun. Nothing changed."
          [ "$(sha_file "$dest/$f")" = "$(old_field file "$rel/$f" 3)" ] || die "$rel/$f was edited since install. Nothing changed."
        done < <(cd "$dest" && find . -type f | sed 's|^\./||')
        plan "$PLAN_LN" link "$dest" "$target"
      else
        plan "$PLAN_LN" link "$dest" "$target"
      fi
      man_add link "$rel" "$target"
    else
      local fresh=""
      if [ -L "$dest" ]; then
        [ "$(old_field link "$rel" 3)" = "$(readlink "$dest")" ] || die "$rel is a symlink the installer doesn't manage. Nothing changed."
        plan "$PLAN_RM" rmlink "$dest"; fresh=1
      fi
      while IFS= read -r f; do
        plan_file "$SRC/.agents/skills/$s/$f" "$rel/$f" "$fresh"
      done < <(skill_files "$s")
    fi
  done
}

# plan_block PATH BLOCKFILE STYLE   (PATH relative to TARGET, or absolute)
plan_block() {
  local path="$1" block="$2" style="$3" dest newsha cursha oldsha created=1 sep=0 starts ends
  dest="$(abs "$path")"
  marker_res "$style"
  newsha="$(sha_file "$block")"
  if [ -f "$dest" ]; then
    created=0
    starts="$(count_re "$START_RE" "$dest")"; ends="$(count_re "$END_RE" "$dest")"
    if [ "$starts" -gt 1 ] || [ "$ends" -gt 1 ] || [ "$starts" != "$ends" ]; then
      die "$(disp "$dest") has broken or repeated wiz-agent-skills markers. Fix them and rerun. Nothing changed."
    fi
    if [ "$starts" = 1 ]; then
      stage_new; extract_block "$dest" "$START_RE" "$END_RE" >"$STAGED"
      cursha="$(sha_file "$STAGED")"
      oldsha="$(old_field block "$path" 3)"
      if [ -n "$oldsha" ]; then
        [ "$cursha" = "$oldsha" ] || die "the wiz-agent-skills block in $(disp "$dest") was edited since install. Move your edits outside the markers and rerun. Nothing changed."
        created="$(old_field block "$path" 4)"; sep="$(old_field block "$path" 5)"
      elif [ "$cursha" = "$newsha" ]; then
        report "adopted identical existing block: $(disp "$dest")"
      else
        die "$(disp "$dest") already has a wiz-agent-skills block the installer doesn't own. Remove it and rerun. Nothing changed."
      fi
      if [ "$cursha" != "$newsha" ]; then
        stage_new; replace_block "$dest" "$START_RE" "$END_RE" "$block" >"$STAGED"
        PLANNED_BLOCK_FILE="$STAGED"
        plan "$PLAN_WR" update "$dest" "$STAGED"
      else
        PLANNED_BLOCK_FILE="$dest"
      fi
    else
      stage_new; cat "$dest" >"$STAGED"
      if [ -s "$STAGED" ]; then
        [ "$(tail -c 1 "$STAGED" | od -An -c | tr -d ' ')" = '\n' ] || printf '\n' >>"$STAGED"
        if [ -n "$(tail -n 1 "$STAGED" | tr -d '[:space:]')" ]; then printf '\n' >>"$STAGED"; sep=1; fi
      fi
      cat "$block" >>"$STAGED"
      PLANNED_BLOCK_FILE="$STAGED"
      plan "$PLAN_WR" update "$dest" "$STAGED"
    fi
  else
    stage_new; cat "$block" >"$STAGED"
    PLANNED_BLOCK_FILE="$STAGED"
    plan "$PLAN_WR" create "$dest" "$STAGED"
  fi
  man_add block "$path" "$newsha" "$created" "$sep"
}

plan_agents_md() {
  marker_res md
  stage_new; extract_block "$SRC/AGENTS.md" "$START_RE" "$END_RE" >"$STAGED"
  [ -s "$STAGED" ] || die "source AGENTS.md has no marker block"
  plan_block "AGENTS.md" "$STAGED" md
}

plan_claude_md() {
  marker_res md
  stage_new; extract_block "$SRC/CLAUDE.md" "$START_RE" "$END_RE" >"$STAGED"
  [ -s "$STAGED" ] || die "source CLAUDE.md has no marker block"
  plan_block "CLAUDE.md" "$STAGED" md
}

plan_gitignore() {
  local gi="$TARGET/.gitignore" rest
  marker_res hash
  if [ -f "$gi" ]; then
    stage_new; rest="$STAGED"
    if [ "$(count_re "$START_RE" "$gi")" = 1 ]; then remove_block "$gi" "$START_RE" "$END_RE" 0 >"$rest"; else cat "$gi" >"$rest"; fi
    if grep -qxE '[[:space:]]*/?\.wiz-agent/?(\*\*?)?[[:space:]]*' "$rest" \
      && grep -qxE '[[:space:]]*/?\.env\.wiz[[:space:]]*' "$rest" && [ -z "$(old_line block .gitignore)" ]; then
      report ".gitignore already ignores .wiz-agent/ and .env.wiz; left as is"
      return 0
    fi
  fi
  stage_new
  printf '# wiz-agent-skills:start\n.wiz-agent/\n.env.wiz\n# wiz-agent-skills:end\n' >"$STAGED"
  plan_block ".gitignore" "$STAGED" hash
}

plan_mcp_json() {
  local dest="$TARGET/.mcp.json" owned rc=0 out existing="-" created=1
  owned="$(old_field jsonkey .mcp.json 3)"; [ -n "$owned" ] || owned="-"
  if [ -e "$dest" ]; then existing="$dest"; created=0; fi
  [ -z "$(old_line jsonkey .mcp.json)" ] || created="$(old_field jsonkey .mcp.json 4)"
  stage_new
  local template="$SRC/mcp/claude.mcp.json"
  [ "$AUTH" = oauth ] || template="$SRC/mcp/claude.mcp.service-account.json"
  out="$(py json-merge "$existing" "$template" "$URL" "$owned" "$STAGED")" || rc=$?
  case "$rc" in
    0) plan "$PLAN_WR" "$([ "$existing" = - ] && echo create || echo update)" "$dest" "$STAGED"
       man_add jsonkey .mcp.json "$out" "$created" ;;
    13) man_add jsonkey .mcp.json "$out" "$created" ;;
    10) report ".mcp.json already has an identical wiz entry the installer doesn't own; left in place (not removed on uninstall)" ;;
    11) die ".mcp.json already has a different 'wiz' server entry the installer doesn't own. Rename or remove it and rerun. Nothing changed." ;;
    12) die "the 'wiz' entry in .mcp.json was edited since install. Undo the edit or remove the entry and rerun. Nothing changed." ;;
    20) die ".mcp.json isn't valid JSON or its mcpServers isn't an object. Fix it and rerun. Nothing changed." ;;
    30) die "refusing to write a literal secret into .mcp.json ($out). Credentials come from env vars or the agent's OAuth store. Nothing changed." ;;
    *) die "couldn't merge .mcp.json. Nothing changed." ;;
  esac
}

plan_codex() {
  local path dest rest state problem rc=0 block template="$SRC/mcp/codex.config.toml"
  [ "$AUTH" = oauth ] || template="$SRC/mcp/codex.service-account.config.toml"
  if [ -n "$CODEX_HOME_DIR" ]; then
    case "$CODEX_HOME_DIR" in /*) ;; *) CODEX_HOME_DIR="$(pwd -P)/$CODEX_HOME_DIR" ;; esac
    path="$CODEX_HOME_DIR/config.toml"
  else
    path=".codex/config.toml"
  fi
  dest="$(abs "$path")"
  marker_res hash
  stage_new; block="$STAGED"
  {
    echo "# wiz-agent-skills:start (managed by install.sh; edit outside this block)"
    sed -e "s|^url = \".*\"|url = \"$URL\"|" "$template"
    echo "# wiz-agent-skills:end"
  } >"$block"
  problem="$(py secret-scan-toml "$block")" || rc=$?
  [ "$rc" = 0 ] || die "refusing to write a literal secret into $(disp "$dest") ($problem). Credentials come from env vars or 'codex mcp login'. Nothing changed."
  if [ -f "$dest" ]; then
    stage_new; rest="$STAGED"
    if [ "$(count_re "$START_RE" "$dest")" = 1 ]; then remove_block "$dest" "$START_RE" "$END_RE" 0 >"$rest"; else cat "$dest" >"$rest"; fi
    state="$(py toml-check "$rest" "$block")"
    case "$state" in
      invalid) die "$(disp "$dest") isn't valid TOML. Fix it and rerun. Nothing changed." ;;
      identical)
        report "$(disp "$dest") already has an identical [mcp_servers.wiz] the installer doesn't own; left in place"
        return 0 ;;
      conflict) die "$(disp "$dest") already defines a different 'wiz' MCP server the installer doesn't own. Rename or remove it and rerun. Nothing changed." ;;
    esac
  fi
  PLANNED_BLOCK_FILE=""
  plan_block "$path" "$block" hash
  if [ -n "$PLANNED_BLOCK_FILE" ] && [ "$(py toml-valid "$PLANNED_BLOCK_FILE")" = invalid ]; then
    die "adding [mcp_servers.wiz] would make $(disp "$dest") invalid TOML (for example, mcp_servers is an inline table). Nothing changed."
  fi
  if [ -f "$dest" ] && [ -n "$CODEX_HOME_DIR" ] && grep -qF "update	$dest	" "$PLAN_WR"; then
    plan "$PLAN_WR" backup "$dest" "$dest.wiz-skills-backup-$STAMP"
  fi
}

# ------------------------------------------------------------------ decide agents and options

if [ "$UNINSTALL" = 0 ]; then
  if [ -z "$AGENTS" ]; then AGENTS="$(old_meta agents)"; fi
  if [ -z "$AGENTS" ]; then
    detected=""
    command -v claude >/dev/null 2>&1 && detected="claude"
    command -v codex >/dev/null 2>&1 && detected="${detected:+$detected,}codex"
    if [ "$YES" = 0 ] && [ "$DRY" = 0 ] && [ -t 0 ]; then
      read -r -p "Configure which agents? [${detected:-claude,codex}] " ans
      AGENTS="${ans:-${detected:-claude,codex}}"
    else
      AGENTS="$detected"
    fi
    [ -n "$AGENTS" ] || die "no agent found on PATH. Pass --agents claude,codex."
  fi
  AGENTS="$(printf '%s' "$AGENTS" | tr -d ' ')"
  for a in $(printf '%s' "$AGENTS" | tr ',' ' '); do
    case "$a" in claude|codex) ;; *) bad_usage "unknown agent '$a' (Phase 1 supports claude and codex)" ;; esac
  done
  [ -n "$LINKMODE" ] || LINKMODE="$(old_meta link_mode)"
  [ -n "$LINKMODE" ] || LINKMODE="link"
  [ -n "$URL" ] || URL="$(old_meta url)"
  [ -n "$URL" ] || URL="$DEFAULT_URL"
  problem="$(py check-url "$URL")" || die "refusing --url: $problem. Nothing changed."
  [ -n "$AUTH" ] || AUTH="$(old_meta auth)"
  [ -n "$AUTH" ] || AUTH="oauth"
  case "$AUTH" in oauth|service-account) ;; *) bad_usage "--auth takes oauth or service-account" ;; esac
  has_agent() { case ",$AGENTS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }

  plan_skills
  plan_agents_md
  plan_gitignore
  if has_agent claude; then plan_claude_md; plan_claude_skills; plan_mcp_json; fi
  if has_agent codex; then plan_codex; fi
fi
plan_stale

# ------------------------------------------------------------------ show plan

SRC_COMMIT="$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
MANIFEST_STATE=unchanged
if [ "$UNINSTALL" = 1 ]; then
  MANIFEST_STATE=remove
else
  rc=0
  py manifest-write "$NEWMAN" "$WORK/manifest.json" "$([ -f "$MANIFEST" ] && echo "$MANIFEST" || echo -)" \
    "$VERSION" "$SRC_COMMIT" "$AGENTS" "$LINKMODE" "$URL" "$AUTH" || rc=$?
  case "$rc" in 0) MANIFEST_STATE="write" ;; 10) MANIFEST_STATE=unchanged ;; *) die "couldn't build the manifest" ;; esac
fi

CHANGES=$(( $(wc -l <"$PLAN_RM") + $(wc -l <"$PLAN_WR") + $(wc -l <"$PLAN_LN") ))
if [ "$UNINSTALL" = 1 ]; then echo "Uninstall from $TARGET"; else echo "Install wiz-agent-skills $VERSION into $TARGET (agents: $AGENTS)"; fi
show() {
  local op dest arg
  while IFS=$'\t' read -r op dest arg _; do
    case "$op" in
      link) printf '  %-8s %s -> %s\n' link "$(disp "$dest")" "$arg" ;;
      backup) printf '  %-8s %s -> %s\n' backup "$(disp "$dest")" "$(disp "$arg")" ;;
      *) printf '  %-8s %s\n' "$op" "$(disp "$dest")" ;;
    esac
    if [ "$DRY" = 1 ] && [ "$op" = update ] && [ -f "$dest" ] && [ -f "$arg" ]; then
      diff -u --label "$(disp "$dest") (now)" --label "$(disp "$dest") (after)" "$dest" "$arg" | sed 's/^/      /' || true
    fi
  done <"$1"
}
show "$PLAN_RM"; show "$PLAN_WR"; show "$PLAN_LN"
case "$MANIFEST_STATE" in
  write) printf '  %-8s %s\n' "$([ -f "$MANIFEST" ] && echo update || echo create)" "$MANIFEST_REL" ;;
  remove) printf '  %-8s %s\n' rm "$MANIFEST_REL" ;;
esac
if [ "$CHANGES" = 0 ] && [ "$MANIFEST_STATE" = unchanged ]; then echo "  nothing to change"; fi
if [ -s "$REPORT" ]; then echo "Notes:"; sed 's/^/  /' "$REPORT"; fi

if [ "$DRY" = 1 ]; then echo "Dry run: nothing written."; exit 0; fi
if [ "$CHANGES" = 0 ] && [ "$MANIFEST_STATE" = unchanged ]; then exit 0; fi
if [ "$YES" = 0 ]; then
  [ -t 0 ] || die "not a terminal; rerun with --yes to apply, or --dry-run to preview."
  read -r -p "Apply these changes? [y/N] " ans
  case "$ans" in y|Y|yes) ;; *) echo "Stopped. Nothing written."; exit 0 ;; esac
fi

# ------------------------------------------------------------------ apply

prune_dirs() {
  local d="$1"
  while [ "$d" != "$TARGET" ] && [ "${d#"$TARGET"/}" != "$d" ]; do
    rmdir "$d" 2>/dev/null || break
    d="$(dirname "$d")"
  done
}

while IFS=$'\t' read -r op dest _; do
  case "$op" in
    rm) rm -f "$dest" ;;
    rmlink) rm -f "$dest" ;;
  esac
  prune_dirs "$(dirname "$dest")"
done <"$PLAN_RM"

# Backups first, then writes.
while IFS=$'\t' read -r op dest src _; do
  if [ "$op" = backup ]; then cp -p "$dest" "$src"; fi
done <"$PLAN_WR"
while IFS=$'\t' read -r op dest src x; do
  case "$op" in
    create|update)
      mkdir -p "$(dirname "$dest")"
      if [ -f "$dest" ]; then cat "$src" >"$dest"; else cp "$src" "$dest"; fi
      if [ "$x" = x ]; then chmod 755 "$dest"; fi ;;
  esac
done <"$PLAN_WR"

while IFS=$'\t' read -r op dest target; do
  mkdir -p "$(dirname "$dest")"
  if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    find "$dest" -depth -type d -empty -delete 2>/dev/null || true   # emptied copy folder
    [ ! -e "$dest" ] || die "$(disp "$dest") still holds files; can't replace it with a link."
  fi
  ln -s "$target" "$dest"
done <"$PLAN_LN"

case "$MANIFEST_STATE" in
  write) mkdir -p "$(dirname "$MANIFEST")"; cp "$WORK/manifest.json" "$MANIFEST" ;;
  remove) rm -f "$MANIFEST"; prune_dirs "$(dirname "$MANIFEST")" ;;
esac

if [ "$UNINSTALL" = 1 ]; then
  echo "Uninstalled."
  exit 0
fi

echo "Installed."
echo
echo "Next steps:"
echo "  Tenant admin: turn on Wiz MCP at Settings > AI Features & Tokens."
if [ "$AUTH" = service-account ]; then
  echo "  Service account: create a Wiz MCP Integration (Settings > Integrations), grant read scopes only,"
  echo "  then export WIZ_MCP_CLIENT_ID, WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER before starting the agent."
  echo "  Check them: .agents/skills/wiz-core/scripts/check-mcp-auth.sh --auth service-account"
  echo "  (If any header is missing or wrong, Wiz silently falls back to OAuth.)"
  if has_agent codex && [ -z "$CODEX_HOME_DIR" ]; then
    echo "  Codex: trust this project in Codex."
  fi
else
  if has_agent claude; then
    echo "  Claude Code: approve the wiz server via /mcp, or run \`claude mcp login wiz\`."
  fi
  if has_agent codex; then
    if [ -n "$CODEX_HOME_DIR" ]; then
      echo "  Codex: run \`codex mcp login wiz\`."
    else
      echo "  Codex: trust this project in Codex, then run \`codex mcp login wiz\`."
    fi
  fi
fi
echo "  Test prompt: \"Use wiz-fix-findings to show the Wiz findings in this repo, ranked.\""
