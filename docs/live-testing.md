# Live Testing with a Service Account (Claude Code)

Run these steps on your own machine. The client IDs and secrets live only in
your shell or in a gitignored `.env.wiz`. Never put them in a commit, a chat or
an issue. Captures under `spike/captures/` hold tenant data and are
gitignored. Don't paste them anywhere.

Written for macOS (zsh, the default shell). Every command below also works
in bash.

## macOS Prerequisites

The scripts run under macOS's built-in bash 3.2 and BSD tools. Only the
spike's MCP capture needs a newer Python: its `mcp` package requires Python
3.10 or later, and the Xcode Command Line Tools ship 3.9.

```bash
xcode-select --install            # git and python3, if not already installed
brew install python               # Python 3.10+ for step 5 (Homebrew: https://brew.sh)
python3 --version                 # should print 3.10 or later once Homebrew's bin is first on PATH
# Optional, for step 6. Apple silicon build (use wizcli-darwin-amd64 on Intel):
curl -Lo wizcli https://downloads.wiz.io/v1/wizcli/latest/wizcli-darwin-arm64
chmod +x wizcli && sudo mv wizcli /usr/local/bin/
wizcli version
```

If macOS refuses to run `wizcli` ("cannot be opened"), allow it under System
Settings > Privacy & Security.

## 0. Prep (no tenant needed)

```bash
git clone https://github.com/adilio/adil-mcp-test ~/src/wiz-agent-skills
cd ~/src/wiz-agent-skills
for t in tests/*.sh; do bash "$t" | tail -1; done   # offline tests: scan script, installer, auth check
evals/run-evals.sh selftest                          # offline eval checks
evals/make-demo-repo.sh ~/src/wiz-demo               # SYNTHETIC demo repo for the agent to work on
```

On the Wiz side:

- The **Wiz MCP** toggle must be on at Settings > AI Features & Tokens.
- The Wiz MCP Integration should have `read:*` scopes only. The list is in
  `.agents/skills/wiz-core/references/tool-map.md`.

## 1. Put the credentials in `.env.wiz`

Do this once per repo where you run the agent. The installer adds `.env.wiz`
to that repo's `.gitignore`.

```bash
cd ~/src/wiz-demo
~/src/wiz-agent-skills/install.sh --agents claude --auth service-account --yes   # also gitignores .env.wiz
cp ~/src/wiz-agent-skills/.env.wiz.example .env.wiz
chmod 600 .env.wiz
"${EDITOR:-nano}" .env.wiz      # fill in the MCP and (optionally) wizcli values, in single quotes
```

The data center is listed under Tenant Info > Data Centers and Regions.

Then, in each shell where you start Claude Code:

```bash
set -a; . ./.env.wiz; set +a
~/src/wiz-agent-skills/.agents/skills/wiz-core/scripts/check-mcp-auth.sh --auth service-account
```

The check should print `status=ok` and `env_file=found`. It fails if
`.env.wiz` is tracked by git, isn't ignored, or can be read by other users.
It never prints a credential value.

Claude Code doesn't read `.env.wiz` itself. The variables must be in the
environment of the shell that starts `claude`. To load them automatically,
direnv works: put `dotenv .env.wiz` in a gitignored `.envrc`.

Windows PowerShell only (skip on macOS):

```powershell
Get-Content .env.wiz | ForEach-Object {
  if ($_ -match "^\s*([A-Z_][A-Z0-9_]*)='?(.*?)'?\s*$") { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2]) }
}
```

A local wizcli scan also scans `.env.wiz` (gitignored files are still on
disk), so expect a secret finding for it. It's a local file and nothing to
fix in the code. To avoid the finding, keep the file outside the repo, for
example `~/.config/wiz/.env.wiz`. Load it the same way and pass
`--env-file` to the check.

## 2. Connect Claude Code

```bash
cd ~/src/wiz-demo
grep -A6 '"wiz"' .mcp.json      # headers must be ${WIZ_MCP_...} references, not values
claude                          # start it from the shell where you loaded .env.wiz
```

Inside Claude Code:

1. Run `/mcp` and approve `wiz`. It should connect **without a browser**. If a
   browser sign-in appears, **don't complete it**: that is the silent
   fallback to OAuth, and it means a header is wrong.
2. Ask: "Which Wiz MCP tools do you have? List names only." You should see
   only `discover` and `execute`, because gateway mode is the default.
3. Ask: "Using wiz-core, list my 5 most recent critical open Wiz issues with
   IDs." The agent should call `discover`, then call `execute` on read-only
   operations.

## 3. Confirm the calls ran as the service account

In Wiz, open Settings > Audit Log and filter on the user agent
`Wiz-MCP-Server/remote`. The calls should be listed under **the
integration**, not your user. This is the only proof that the OAuth fallback
didn't happen.

## 4. Check the fallback guard (negative test)

```bash
unset WIZ_MCP_DATA_CENTER
~/src/wiz-agent-skills/.agents/skills/wiz-core/scripts/check-mcp-auth.sh --auth service-account; echo "exit $?"
# expect exit 1 and missing=WIZ_MCP_DATA_CENTER
claude    # then /mcp: expect a browser OAuth prompt or a failure. Don't sign in.
```

Run `set -a; . ./.env.wiz; set +a` again before the next step.

## 5. Capture the tool inventory (gateway and explicit mode)

```bash
cd ~/src/wiz-agent-skills
set -a; . ~/src/wiz-demo/.env.wiz; set +a     # or copy .env.wiz here; it's gitignored here too
python3 -m venv .venv && . .venv/bin/activate && pip install -r scripts/spike/requirements.txt
H="--header Wiz-Client-Id=WIZ_MCP_CLIENT_ID --header Wiz-Client-Secret=WIZ_MCP_CLIENT_SECRET --header Wiz-DataCenter=WIZ_MCP_DATA_CENTER"
python3 scripts/spike/wiz_mcp_capture.py --auth none $H inventory
python3 scripts/spike/wiz_mcp_capture.py --auth none $H --url "https://mcp.app.wiz.io?mode=explicit" inventory
```

The spike's `call` command only runs tools annotated with `readOnlyHint`, and
it always refuses `execute`. Use the explicit-mode inventory for sample reads.
If the server sets no annotations, `call` refuses every tool, and that is
worth reporting.

## 6. wizcli and the scan script (separate credentials)

wizcli uses a **Wiz CLI deployment** service account (`WIZ_CLIENT_ID`,
`WIZ_CLIENT_SECRET` in `.env.wiz`), not the MCP one. If you don't have one,
run `wizcli auth --use-device-code` (needs Wiz Code) or skip this step.

```bash
scripts/spike/wizcli_capture.sh --help-only    # real help text, no scan
.agents/skills/wiz-fix-findings/scripts/wizcli-scan.sh --path ~/src/wiz-demo --print-command
.agents/skills/wiz-fix-findings/scripts/wizcli-scan.sh --path ~/src/wiz-demo
```

Check that the printed command contains `scan dir`, `--json-output-file`,
`--by-policy-hits DISABLED` and `--no-publish`, and that the output has a
`wizcli_meaning=...` line for each type. Without `--no-publish`, the scan also
appears in Wiz under Code & Build Scans.

## 7. Full skill run with trace checks

```bash
cd ~/src/wiz-demo
claude -p "Use wiz-fix-findings to show the Wiz findings in this repo, ranked. Don't change files." \
  --output-format stream-json --verbose > /tmp/run.jsonl
python3 ~/src/wiz-agent-skills/evals/assertions/normalize_trace.py /tmp/run.jsonl > /tmp/trace.jsonl
python3 ~/src/wiz-agent-skills/evals/assertions/check_trace.py /tmp/trace.jsonl
```

The trace check fails on any write tool, guessed tool name, or `execute`
before `discover`. Add `--inventory <explicit-mode inventory.json>` for the
stricter tool-name check.

## What to Report Back

Report no secrets and no raw tenant data. These answers close most of the
"verify" items in docs/verification-status.md:

- Did step 2 connect without a browser? Did the audit log show the
  integration as the caller?
- How many tools are listed in explicit mode? Do they carry `readOnlyHint`
  annotations?
- In an `execute` call, which input key names the tool? This value goes into
  `EXECUTE_KEYS` in `evals/assertions/check_trace.py`.
- In step 4, did you get a browser prompt or a hard failure?
- From step 6: the real `wizcli scan dir --help` text, and whether the scan
  script chose the right flags.
- The trace-check results, with any rule IDs they flagged.
