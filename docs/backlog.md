# Backlog: Ideas Not Yet Started

These proposals come from Wiz's public write-ups, read 2026-12-09. None is
built yet. Check each against docs/SPEC.md before starting work on it.

Sources:

- Grammarly: https://www.wiz.io/blog/grammarly-mcp-ai-server
- Visier: https://www.wiz.io/customers/visier
- Wiz MCP launch: https://www.wiz.io/blog/introducing-mcp-server-for-wiz

Already done: Grammarly's query patterns (wiz-core section 4a) and the
renamed-tools entry in references/quirks.md.

| # | Idea | Source | Fits with | Notes |
| --- | --- | --- | --- | --- |
| 1 | **Check Wiz after merge.** A skill, or a follow-up step in wiz-fix-findings, that waits until a fix PR is merged and Wiz has rescanned. It then checks whether the matching Wiz issue or finding closed and reports the result. It stays read-only: it reports, it never closes anything. | Launch post: issue, root cause, fix, PR, verify in Wiz | wiz-fix-findings; the spec's `wiz-remediate` | Recommended first. Open questions: how long Wiz takes to rescan, and which tool shows that a finding is resolved (verify). Never claim a fix before Wiz shows it. |
| 2 | **Business context in ranking.** An optional, committed repo file (for example `.wiz-agent/context.yaml`) that lists accepted SLA exceptions, scheduled testing and maintenance windows. Each entry adds a separate, labeled reason to a finding's rank and never hides the finding. | Visier: SLA exceptions, internal testing and patch policies, used to filter false positives | correlation.md rank order; fix-findings schema (`rank_basis`) | Must never become a way to suppress findings. Needs a new `rank_basis` value and a note under `untrusted`. |
| 3 | **Scan the PR in CI first.** A CI example, GitHub Actions first, that runs `wizcli-scan.sh` on the PR and hands the JSON to the agent. The agent then reads the findings instead of searching for them again. Uses `--auth service-account`. | Visier: Wiz Code scans PRs before AI review, which they say saves tokens | wizcli-scan.sh; service-account auth; the spec's headless rules | wizcli and MCP need separate credentials (a CLI deployment and an MCP Integration). Use an isolated checkout with no push rights. |
| 4 | **Triage skill.** A read-only skill that takes a Wiz issue ID or ticket text and returns JSON with facts, references and missing info (Grammarly's `facts` / `references` / `missing_info` shape). A person makes the decision. | Grammarly: tier-1 triage went from 30-45 minutes to at most 4 minutes per ticket | wiz-core rules; needs a new schema | The natural second skill. Start with one issue type. Treat ticket text as untrusted input. |
| 5 | **Note on MCP data handling.** Add to README "Data Handling": Wiz results are sent to the connected AI host, so review that host's data retention and training settings. Link Wiz's MCP security guidance. | Launch post security note | README | Small doc change. |
