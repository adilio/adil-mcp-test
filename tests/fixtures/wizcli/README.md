# Fake wizcli: SYNTHETIC

Test fixtures for `tests/wizcli-scan.sh` and `tests/wizcli-scan.ps1`. Nothing
here comes from real wizcli, a tenant or a credential.

**The help text is a guess.** Each form under `forms/` is written from what
the scan scripts look for (a `path` or `director` mention, `--json-output-file`,
`-o`, `--format`, `--no-publish`), not from captured wizcli output. Replace it
with help text captured by `scripts/spike/wizcli_capture.sh` when the spike
results come in (verify).

| Form | Help text the fake has | The scripts should pick |
| --- | --- | --- |
| `scan-first-json-output-file` | `scan dir`, `--json-output-file`, `--no-publish` | scan-first, `--json-output-file`, `--no-publish` |
| `scan-first-json-output-file-publishes` | same, no `--no-publish` | no `--no-publish` |
| `scan-first-format` | `scan dir`, `--format`, `--no-publish` | `--format json`, JSON from stdout |
| `scan-first-o-only` | `scan dir`, `-o`, `--no-publish` | no JSON flag (`-o` is for type-first only): exit 5 |
| `type-first-json-output-file` | `dir scan`, `--json-output-file`, `--no-publish` | type-first, `--json-output-file` |
| `type-first-o` | `dir scan`, `-o`, `--no-publish` | `-o FILE,json` |
| `type-first-o-publishes` | same, no `--no-publish` | no `--no-publish` |
| `type-first-format` | `dir scan`, `--format`, `--no-publish` | `--format json` |
| `type-first-all-flags` | `dir scan`, all three JSON flags | `--json-output-file` first |
| `both-forms` | `scan dir` and `dir scan` | scan-first |
| `scan-first-v1-docs` | `scan dir` with the v1 flags docs.wiz.io lists (`--by-policy-hits`, `--json-output-file`, `--no-publish`, ...) | scan-first, `--json-output-file`, `--by-policy-hits DISABLED`, `--no-publish` |
| `unrecognized` | neither; unknown commands print the root help and exit 0 | exit 4 |

Files in a form: `root.txt` (`wizcli --help`), `scan-dir.txt`
(`wizcli scan dir --help`), `dir-scan.txt` (`wizcli dir scan --help`). A
missing file means "unknown command" (exit 1), unless the form has
`unknown-exits-zero`.

`fake-wizcli.sh` and its Windows twin `fake-wizcli.cmd` print that help,
write a small SYNTHETIC JSON result where the chosen output flag says, and
append each call's arguments to `FAKE_WIZCLI_LOG`. They read only their
`FAKE_WIZCLI_*` variables, never credentials. The tests copy them to a temp
folder as `wizcli` / `wizcli.cmd`.
