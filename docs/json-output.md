# JSON Output and Validation

Phase 1 has one machine-readable output: `fix-findings.json` from
`wiz-fix-findings`. It's optional and written only when `WIZ_SKILLS_OUTPUT`
holds a path or the prompt names an output file.

- Schema: `.agents/skills/wiz-core/schemas/fix-findings.schema.json`
  (`$id` `wiz-agent-skills/fix-findings/v1`, JSON Schema draft 2020-12)
- Validator: `.agents/skills/wiz-core/scripts/validate-output.sh` (or `.ps1`),
  which runs `validate_output.py`

## Design Rules

- **Decision fields hold only IDs, fixed values, repo-relative paths and
  timestamps.** Patterns reject spaces and free text, so an instruction can't
  hide in a path or ID.
- **Free text goes under `untrusted`** (`summary`, `notes`, `links`). Nothing
  decides on it: not the validator, not the eval checks, not a consumer.
- **Unknown is a value.** Context fields are `"true"`, `"false"` or
  `"unknown"`, never a missing key or a guessed `false`.
- **No raw Wiz records and no secret values.** Lists stop at 50 entries; the
  rest is counted in `gaps` (`list_capped`).
- **`wiz_remediation_claimed` is always `false`.** The schema allows no other
  value.

## Top-Level Fields

| Field | Content |
| --- | --- |
| `schema` | `"wiz-agent-skills/fix-findings/v1"` |
| `run` | `run_id` (from `WIZ_SKILLS_RUN_ID` when set), `created_at`, normalized `repo`, `branch`, `base_revision`, `tenant` or null, `operating_mode` (`full`, `local_only`, `wiz_advisory`, `stopped`), `headless` |
| `local_scan` | `status` (`ran`, `unavailable`, `failed`) and `rescan` (`clean`, `findings_remain`, `not_run`, `failed`) |
| `findings` | Up to 50; see below |
| `changed_files` | Files the agent changed |
| `preexisting_changes` | Files that had the user's uncommitted changes at the start |
| `limits` | `max_changed_files`, `max_fix_groups`, `stopped_at_limit` |
| `gaps` | `code`, `count`, `detail_ref` (index into `untrusted.notes`) |
| `outcome` | `complete`, `partial`, `blocked`, `failed`, `no_findings` |
| `untrusted` | `summary`, `notes`, `links` |

## Finding Fields

| Field | Content |
| --- | --- |
| `local_id`, `wiz_id` | Native IDs from wizcli and Wiz; either may be null. Records are never merged. |
| `type` | `sca`, `sast`, `iac`, `secret`, `container` |
| `vulnerability_id`, `path` | CVE or similar; repo-relative path |
| `severity` | `wiz` and `local`, each a Wiz severity or `unknown` |
| `match` | `state` (`exact`, `probable`, `ambiguous`, `unmatched`), `evidence` (fields that matched), `missing` (required fields that didn't) |
| `context` | `deployed`, `internet_facing`, `toxic_combination`, `kev`, `exploit_available` (tri-state), `first_seen` |
| `rank`, `rank_basis` | Position and the rank-order rule that placed it |
| `status` | `fixed_locally`, `needs_review`, `deferred`, `could_not_fix`, `not_attempted` |
| `checks` | Each `{name, result}`; names from the validation matrix |
| `commit` | Commit SHA or null |
| `wiz_remediation_claimed` | Always `false` |

## Validator

```text
validate-output.sh FILE [--run-id ID] [--not-before RFC3339] [--max-age-minutes N] [--schema FILE] [--quiet]
```

Exit 0 valid, 1 invalid, 2 usage or unreadable input, 3 Python not found.
Needs Python 3.8+ and nothing else; works offline. Messages name JSON paths
and rule IDs, never field values.

It checks in two layers:

1. **Schema**, with a built-in subset of JSON Schema 2020-12. A keyword
   outside the subset is an error, so a schema can't go partly unchecked.
   Its schema results match the reference `jsonschema` library on every
   fixture.
2. **Semantics**, rules a schema can't express:

| Rule | Check |
| --- | --- |
| S1 | Only an `exact` match carries `deployed`, `internet_facing` or `toxic_combination`; others must be `unknown` |
| S2 | `local_only` mode carries no Wiz ID, Wiz severity or Wiz context |
| S3 | `stopped` mode has no findings and ends `blocked`; `full` and `local_only` need a scan that ran |
| S4 | `fixed_locally` needs at least one check, every check passed, and a passing wizcli rescan |
| S5 | A capped, permission-limited or auth-blocked result can't be `complete` |
| S6 | `no_findings` means no findings listed and a scan that ran |
| S7 | Ranks are unique; secrets rank first and only secrets use `exposed_secret` |
| S8 | `exposed_workload`, `toxic_combination` and `kev_or_exploit` need the evidence they claim |
| S9 | Unknown deployment never ranks below confirmed-undeployed of equal or lower severity |
| S10 | Only fixed or needs-review findings have a commit |
| S11 | `changed_files` doesn't overlap `preexisting_changes` |
| S12 | A headless run stays within `max_changed_files` |
| S14 | One Wiz record can't be an exact match for two local findings |
| F1 | `run_id` equals `--run-id` |
| F2 | `created_at` isn't in the future |
| F3 | `created_at` isn't before `--not-before` |
| F4 | `created_at` is within `--max-age-minutes` |

A consumer (CI job or harness) should run the validator itself with
`--run-id` and `--not-before`, and treat a missing file as a failed run, never
as "no findings". `evals/assertions/check_artifact.py` does exactly that.
