# Tool Map

Map tools by purpose at runtime. The names and scopes below come from the Wiz
AI tool catalog on docs.wiz.io (captured 2026-12-09; the catalog updates
weekly). They help you recognize candidates. They are not a substitute for
discovery: never call a name from this file unless the server listed it or
`discover` returned it in this session.

## How to Map

1. Gateway mode (default): ask `discover` for each purpose below. Explicit
   mode (`?mode=explicit`): read the server's tool list.
2. Pick the returned tool whose name and description fit best.
3. Read its input schema. Note filter, paging and project parameters.
4. Classify it (wiz-core section 3): read-only only if annotated so, or every
   documented scope is `read:*`.
5. If two tools fit, prefer the one with server-side filters. If none fits,
   record `missing_capability`; if a documented tool is absent, record
   `permission_denied` (missing scope is the usual cause).

## Purposes (docs names; verify live)

| Purpose | Needed by | Documented tools | Scopes |
| --- | --- | --- | --- |
| Issues and toxic combinations | fix-findings (rank 2) | `list_issues`, `get_issue`, `list_issues_grouped`, `list_service_issues` | `read:issues`, `read:threat_issues` |
| Vulnerability findings (SCA, container) | fix-findings | `list_vulnerability_findings`, `get_vulnerability_finding`, `list_vulnerability_findings_grouped` | `read:vulnerabilities` |
| IaC findings | fix-findings | `list_iac_findings`, `get_iac_finding`, `list_iac_findings_grouped` | `read:iac_configuration_finding` |
| Cloud configuration findings | exposure context | `list_cloud_configurations_findings` | `read:cloud_configuration_finding` |
| SAST findings | fix-findings | `list_sast_findings`, `get_sast_finding` | `read:sast_findings` |
| Secret findings | fix-findings | `list_secret_findings`, `get_secret_finding`, `get_secret_finding_related_issues` | `read:secret_instances` |
| Mixed findings | fallback | `list_findings` | `read:vulnerabilities`, `read:secret_instances`, `read:data_findings`, `read:cloud_configuration`, `read:host_configuration` |
| wizcli scan results (Code & Build Scans) | optional | `list_cicd_scans`, `get_cicd_scan`, `get_cicd_scan_vulnerabilities` | `read:security_scans` |
| Repositories and code-to-cloud mapping | fix-findings (correlation) | `list_code_repositories`, `list_source_mappings`, `get_code_owner`; `get_resource_code_to_cloud_pipeline` and `get_issue_security_graph` appear in Wiz skills, not the catalog | `read:repositories`, `read:resources`, `read:code_to_cloud_pipeline` |
| Resources and exposure | fix-findings (rank 2) | `list_cloud_resources`, `get_cloud_resource`, `get_network_exposure`, `list_network_exposure`, `list_container_images`, `list_container_image_execution_context` | `read:resources`, `read:network_exposure` |
| Graph | exposure, toxic combinations | `graph_search`; `execute_graph_query` and `get_graph_entity_raw_data` appear in Wiz skills, not the catalog | `read:resources` |
| Advisories, KEV, exploits | fix-findings (rank 3) | `get_vulnerability_catalog`, `list_advisories`, `get_advisory`, `get_threat_center_item`, `list_threat_advisory_items` | `read:vulnerabilities`, `read:threats` |
| Ignore rules | don't refix accepted risk | `list_ignore_rules` | `read:ignore_rules` |
| Projects (scope) | wiz-core | `list_projects`, `get_project` | `read:projects` |
| Wiz AI remediation | optional | `get_green_agent_analysis`, `get_issue_remediation_strategies`, `get_vulnerability_ai_description`; skill "Remediation with Green Agent" | `read:issues`, `read:threat_issues`, `read:vulnerabilities` |
| Docs lookup | optional | `documentation_search`, `wiz_docs_knowledge_base`, `dev_documentation_search`, `win_api_reference_fetch` | none listed |
| Gateway | always in default mode | `discover`, `execute` | per inner operation |

Not for advisories: `list_threats` and `get_threat` are threat-detection
issues (SecOps), not Threat Center advisories.

Least-privilege scope set for a service account running wiz-fix-findings:
`read:issues`, `read:threat_issues`, `read:vulnerabilities`,
`read:iac_configuration_finding`, `read:cloud_configuration_finding`,
`read:sast_findings`, `read:secret_instances`, `read:repositories`,
`read:resources`, `read:code_to_cloud_pipeline`, `read:network_exposure`,
`read:threats`, `read:ignore_rules`, `read:projects`. Add `read:security_scans` for the
Code & Build Scans tools. (Derived from the catalog; verify on a live tenant.)

## Write Operations

Every tool in the 2026-12-09 catalog lists only `read:*` scopes or none (one,
`get_users_usage`, needs `admin:audit`, which the skills don't use). Wiz
skills reached through `discover` can write: "Import Security Reports into
Wiz Findings" needs `create:penetration_test_findings`. Treat an operation as
a write, and don't call it, if it:

- is annotated `destructiveHint: true` or `readOnlyHint: false`;
- documents any scope other than `read:*`, or no scope and no statement that
  it only reads;
- has a name or description with a write verb: create, update, delete, set,
  add, remove, resolve, close, reopen, assign, rotate, apply, run, trigger,
  enable, disable, ignore, suppress, accept, comment, tag, modify, patch, put,
  import, ingest;
- is `execute` for an operation you can't classify.

If any such operation is exposed, mention it so the user can restrict the
identity's scopes (both modes) or deny the tool by name (explicit mode only:
Codex `enabled_tools`, Claude Code `permissions.deny` with `mcp__wiz__<tool>`).

## Paging (verify)

The paging style is still unknown: MCP-level cursors, or tool-level
`first`/`after` arguments. Read it from the schema. Stop at the item cap and
record `truncated`.
