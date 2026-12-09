#!/usr/bin/env bash
# Check that the Wiz MCP service-account headers are ready before an agent
# connects. Wiz MCP needs all three headers (Wiz-Client-Id, Wiz-Client-Secret,
# Wiz-DataCenter); if any is missing or wrong it silently falls back to OAuth
# with no error, so a headless run can stall on a browser prompt or a run can
# act as a person instead of the integration. Claude Code sends the literal
# text "${VAR}" for an unset variable, which also triggers the fallback.
#
# Reads WIZ_MCP_CLIENT_ID, WIZ_MCP_CLIENT_SECRET and WIZ_MCP_DATA_CENTER. Never
# prints, logs or stores their values: only whether each is set.
#
# Also checks the local credentials file (default .env.wiz at the git root) if
# it exists: it must be ignored by git, not tracked, and readable only by you.
# It doesn't load the file; load it in your shell: set -a; . ./.env.wiz; set +a
#
# Usage: check-mcp-auth.sh [--auth oauth|service-account|auto] [--env-file FILE]
#   auto (default): service-account if any WIZ_MCP_* variable is set, else oauth.
# Output (stdout, key=value): auth_mode, status (ok|not_ready), missing, warning
# Exit: 0 ready; 1 not ready (service account incomplete, or an unsafe env file); 2 usage.
set -euo pipefail

MODE="auto"
ENV_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --auth) [ $# -ge 2 ] || { echo "check-mcp-auth: --auth needs a value" >&2; exit 2; }; MODE="$2"; shift 2 ;;
    --env-file) [ $# -ge 2 ] || { echo "check-mcp-auth: --env-file needs a path" >&2; exit 2; }; ENV_FILE="$2"; shift 2 ;;
    -h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "check-mcp-auth: unknown option: $1" >&2; exit 2 ;;
  esac
done
case "$MODE" in oauth|service-account|auto) ;; *) echo "check-mcp-auth: --auth takes oauth, service-account or auto" >&2; exit 2 ;; esac

# Credentials file hygiene. Problems here are errors: a committed or shared
# secret is worse than a failed connection.
ENV_BAD=0
if [ -z "$ENV_FILE" ]; then
  root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  [ -f "$root/.env.wiz" ] && ENV_FILE="$root/.env.wiz"
fi
if [ -n "$ENV_FILE" ]; then
  if [ ! -f "$ENV_FILE" ]; then
    echo "env_file=absent"
  else
    echo "env_file=found"
    d="$(cd "$(dirname "$ENV_FILE")" && pwd)"; b="$(basename "$ENV_FILE")"
    if git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then
      if git -C "$d" ls-files --error-unmatch -- "$b" >/dev/null 2>&1; then
        echo "error=$b is tracked by git. Remove it from the index (git rm --cached) and rotate the secrets."; ENV_BAD=1
      elif ! git -C "$d" check-ignore -q -- "$b"; then
        echo "error=$b is not ignored by git. Add it to .gitignore."; ENV_BAD=1
      fi
    fi
    perm="$(stat -c %a "$ENV_FILE" 2>/dev/null || stat -f %Lp "$ENV_FILE" 2>/dev/null || echo "")"
    case "$perm" in
      ""|?00) ;;
      *) echo "error=$b is readable by other users (mode $perm). Run: chmod 600 $b"; ENV_BAD=1 ;;
    esac
  fi
fi

VARS="WIZ_MCP_CLIENT_ID WIZ_MCP_CLIENT_SECRET WIZ_MCP_DATA_CENTER"
if [ "$MODE" = auto ]; then
  MODE=oauth
  for v in $VARS; do [ -z "${!v:-}" ] || MODE=service-account; done
fi
echo "auth_mode=$MODE"

if [ "$ENV_BAD" = 1 ]; then
  echo "status=not_ready"
  exit 1
fi
if [ "$MODE" = oauth ]; then
  echo "status=ok"
  echo "note=OAuth: the agent signs in as the user, with that user's role and projects. Not for headless runs."
  exit 0
fi

missing=""
for v in $VARS; do
  val="${!v:-}"
  # Empty, whitespace inside, or an unexpanded ${...} reference all count as missing.
  if [ -z "$val" ] || [[ "$val" =~ [[:space:]] ]] || [[ "$val" == *'${'* ]]; then
    missing="${missing:+$missing,}$v"
  fi
done
if [ -n "${WIZ_MCP_DATA_CENTER:-}" ] && ! [[ "$WIZ_MCP_DATA_CENTER" =~ ^[a-z]+[0-9]+$ ]]; then
  echo "warning=WIZ_MCP_DATA_CENTER doesn't look like a data center ID such as eu3 (Tenant Info > Data Centers and Regions)"
fi
if [ -n "${WIZ_CLIENT_ID:-}" ] && [ "${WIZ_CLIENT_ID}" = "${WIZ_MCP_CLIENT_ID:-}" ]; then
  echo "warning=WIZ_MCP_CLIENT_ID equals WIZ_CLIENT_ID (wizcli's). Wiz MCP needs a Wiz MCP Integration, not the Wiz CLI deployment."
fi
if [ -n "$missing" ]; then
  echo "status=not_ready"
  echo "missing=$missing"
  echo "check-mcp-auth: set $missing before starting the agent, or Wiz silently falls back to OAuth." >&2
  exit 1
fi
echo "status=ok"
exit 0
