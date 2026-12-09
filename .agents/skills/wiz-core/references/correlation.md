# Correlation, Rank Order and Operating Modes

Local scan findings (wizcli on the working tree), Wiz findings (default or
configured branches) and deployed-workload findings can describe different
artifacts, versions or revisions. Keep them as separate records with their
native IDs and record each match between them with a state. Never merge two
records into one.

Phase 1 status: the evidence fields below are candidates from the spec, not
confirmed fields. Which ones Wiz MCP and wizcli actually return is pending the
feasibility spike (verify every row). If a field isn't present in the live
response, it isn't evidence.

## Correlation States

| State | Meaning | Effect |
| --- | --- | --- |
| `exact` | Evidence ties both records to the same artifact | Inherits cloud context (deployed, internet-facing, toxic combination) |
| `probable` | Most evidence agrees, one link is missing | Context shown for review only; never drives unattended action; not inherited in JSON |
| `ambiguous` | Evidence points to more than one artifact | No context inherited; listed for review |
| `unmatched` | No supporting evidence | Kept as its own record; local and remote stay distinct |

Rules:

- Only `exact` matches inherit `deployed`, `internet_facing` and
  `toxic_combination`. For every other state those stay `unknown` in JSON.
- KEV and exploit status describe the vulnerability, not the deployment. They
  may be reported for any SCA finding with a vulnerability ID, from a Wiz
  source.
- The same vulnerability ID in two services is two findings. Match each one
  separately. A deployed, exposed service lends nothing to the other.
- A Wiz finding on the default branch says nothing about the current branch,
  and a clean local scan says nothing about Wiz. Keep both statuses distinct.
- When two candidates fit equally, the state is `ambiguous`. Don't pick one.

## Evidence by Finding Type (all verify)

An exact match needs every field in the "Required" column to be present in
both records and equal. Missing one makes the match `probable` at best.

| Type | Required for exact | Supporting |
| --- | --- | --- |
| SCA | repo, lockfile or manifest path, ecosystem, package, version, vulnerability ID | dependency path; deployed artifact provenance (needed before cloud context applies) |
| SAST | repo, rule, path | revision, scanner fingerprint |
| IaC | repo, resource address or module path | revision, cloud resource mapping (needed before cloud context applies) |
| Secrets | repo, location (path and line), secret type | revision, scanner ID. Never the secret value |
| Container | image digest, package, version | workload identity, observed deployment |

Comparison rules:

- Repo: compare normalized remote URLs (lowercase host, no scheme, no `.git`,
  no credentials). A fork or renamed repo is not the same repo.
- Paths: compare repo-relative paths with `/` separators.
- Versions: compare exact strings. A range is not a version.
- Revision: a Wiz finding from another revision can still match an artifact if
  the artifact evidence is equal, but record `revision` as missing.

In JSON, list the fields that matched in `match.evidence` and the required
fields that were missing in `match.missing`.

## Rank Order

Findings are ranked by a fixed order, not a computed score. Each rank comes
with a one-line reason and a `rank_basis` value.

1. Exposed secrets (separate urgent path). `rank_basis: exposed_secret`
2. Exact match to a deployed, internet-facing workload, or part of a toxic
   combination. `exposed_workload` or `toxic_combination`
3. KEV-listed or known exploit. `kev_or_exploit`
4. Wiz severity, then local scanner severity. `severity`
5. Ties: older first-seen date first. `tie_first_seen`

Unknown deployment is not the same as undeployed. A finding whose deployment is
unknown is never ranked below a confirmed-undeployed finding of the same or
lower severity. Say when context was unavailable.

## Operating Modes

| MCP | wizcli | Mode (`run.operating_mode`) | Behavior |
| --- | --- | --- | --- |
| Available | Available | `full` | Full workflow; context only from exact matches |
| Unavailable | Available | `local_only` | Clearly labeled local-only results; no Wiz IDs, no Wiz context claims |
| Available | Unavailable | `wiz_advisory` | Default-branch advisory, or a targeted patch the user approves; never claim branch findings were checked |
| Unavailable | Unavailable | `stopped` | Stop with setup steps |

No mode silently widens data access. Say which mode you're in at the start.
