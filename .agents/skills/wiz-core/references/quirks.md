# Known Quirks and Workarounds

Collected from public prior art and field reports. None of these has been
reproduced against the live server yet: each item is **verify**.

| Quirk | Workaround |
| --- | --- |
| Findings come from default or configured branches only; no per-PR or per-branch findings (verify) | Scan the working tree with wizcli. Never say Wiz checked the current branch. |
| Green Agent analysis exists for Risk Issues only, not SAST posture issues (verify) | Say it's unavailable for that finding type; continue without it. |
| The server is read-only today, but may add write tools (verify) | Classify every tool; never call one that writes. |
| OAuth tokens may expire mid-run, around 15 minutes (verify) | Checkpoint progress and receipts; on an auth error, re-authenticate interactively or stop as blocked: auth when headless. |
| Some tenants may expose a `discover` and `execute` pair instead of, or alongside, named tools (verify) | Call `discover` first; classify the operation behind `execute` before calling it; fingerprint the inner operations in the cache key. |
| Parameter names differ between tools for the same concept (for example project or severity filters) (verify) | Read each tool's schema; don't reuse a parameter name across tools. |
| A tool may reject unknown parameters with a list of allowed ones (verify) | Probe with one unknown parameter, only for a read-only tool with no schema. |
| An OAuth session is bound to one tenant; multi-tenant users may land in the wrong one (verify) | Confirm the tenant before the first query and keep it in the cache key; ask if it's unclear. |
| Toolsets via a query string, for example `?toolset=devops` (verify) | Use the narrowest toolset the skill needs once confirmed. |
| Regional or gov tenants may use another endpoint (verify) | `install.sh --url <endpoint>`. |
| wizcli normally uploads scan results to the tenant (verify flags) | Tell the user; use a no-publish option only if `wizcli` help shows one. |
| wizcli syntax changed between versions: `wizcli scan dir` vs. `wizcli dir scan` (verify) | wiz-fix-findings' scan scripts detect the form from help text. |
