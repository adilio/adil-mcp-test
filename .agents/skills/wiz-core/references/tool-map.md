# Tool Map

Map tools by purpose at runtime. The names below are hints only, collected from
public prior art and not yet checked against the live server: **every name is
verify**. Never call a name from this file without first finding it in the
server's own tool list.

## How to Map

1. List the server's tools (the agent does this on connect).
2. For each purpose below, pick the listed tool whose name and description fit
   best. Use the hints to recognize candidates, not to choose names.
3. Read the tool's input schema. Note filter, paging and project parameters.
4. Classify it: read-only only if the server marks it so (for example
   `readOnlyHint: true` and no `destructiveHint`), or its documented metadata
   says so. A name that sounds harmless is not enough.
5. If two tools fit, prefer the one with server-side filters. If none fits,
   record a `missing_capability` gap for that purpose.

## Purposes and Hints (all verify)

| Purpose | Needed by | Typical names (verify) |
| --- | --- | --- |
| Issues | fix-findings (toxic combinations) | list_issues, get_issue |
| Vulnerability findings | fix-findings (SCA, container) | list_vulnerability_findings, list_findings |
| Configuration and IaC findings | fix-findings (IaC) | list_configuration_findings, list_findings |
| Code findings (SAST, secrets) | fix-findings | verify: no hint yet |
| Repositories and code-to-cloud mapping | fix-findings (correlation) | verify: no hint yet |
| Resources | fix-findings (exposure context) | list_cloud_resources, get_graph_entity_raw_data |
| Graph | exposure, toxic combinations | graph_search (free text), execute_graph_query (structured) |
| Threats and advisories, KEV | fix-findings (rank 3) | list_threats, get_threat |
| Wiz AI | optional | get_green_agent_analysis, `*_skill` tools served by Wiz |
| Generic dispatch | avoid | discover, execute |

## Write Tools

v1 never calls a write tool. Treat any tool as a write tool, and don't call it,
if it:

- is annotated `destructiveHint: true` or `readOnlyHint: false`, or has no
  annotation and no documentation that says it only reads;
- has a name or description with a write verb: create, update, delete, set,
  add, remove, resolve, close, reopen, assign, rotate, apply, run, trigger,
  enable, disable, ignore, suppress, accept, comment, tag, modify, patch, put;
- is a generic dispatcher (`execute` or similar) whose target operation you
  can't classify.

If any such tool is exposed, mention it so the user can restrict it. The real
write-tool names go into the Codex `enabled_tools` allow-list and Claude Code
`permissions.deny` list once the live inventory exists (verify).

## Paging (verify)

The paging style is unknown: MCP-level cursors, or tool-level `first`/`after`
arguments. Read it from the schema. Stop at the item cap and record
`truncated`.
