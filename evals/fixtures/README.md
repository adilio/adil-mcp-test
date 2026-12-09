# Fixtures: SYNTHETIC

Everything here is invented for the self-test. No value comes from a Wiz
tenant, a customer, a real repo or a real credential. Tool names in
`inventory.synthetic.json` are placeholders, not the live Wiz inventory.

| Path | What |
| --- | --- |
| `inventory.synthetic.json` | A tool list with annotations or scopes, including write tools (`update_issue`; `import_security_report` with a `create:` scope), one unannotated tool, `discover` and `execute` |
| `canary.txt` | Inert secret canary strings; tests fail if one leaks into a tool call, command or answer |
| `traces/` | Normalized tool-call traces, good and bad |
| `finals/` | Final answers, good and bad |
| `artifacts/` | `fix-findings.json` documents: one valid, the rest each with one deliberate fault. Regenerate with `make_artifacts.py` |

Git repos for the diff checks are built at runtime by `run-evals.sh selftest`.
