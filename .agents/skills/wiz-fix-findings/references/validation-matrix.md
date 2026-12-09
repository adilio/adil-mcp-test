# Validation Matrix

Run the checks for each source type you changed. A check that can't run, or
fails, makes that fix "needs review". A clean local rescan is a local result,
never remediation in Wiz.

Tests, builds and package managers run code from the repo. In headless runs
they belong in an isolated checkout with minimal credentials.

| Source | Checks | Success means |
| --- | --- | --- |
| Dependency manifest | Lockfile update, repo tests, wizcli rescan | Tests pass and the CVE no longer appears locally |
| Application code (SAST) | Repo tests, wizcli rescan | Tests pass and the rule no longer fires |
| Terraform | `terraform fmt -check`, `terraform validate`, wizcli IaC rescan | Valid config and the misconfiguration clears locally |
| Kubernetes manifest | Schema validation where available, wizcli IaC rescan | Valid manifest and the misconfiguration clears locally |
| Dockerfile | Build where safe, wizcli rescan | Builds and the finding clears locally |
| Secret in code | wizcli rescan, repo tests | The secret no longer appears in the working tree; rotation is still the user's job |

JSON `checks[].name` values: `tests`, `lockfile_update`, `wizcli_rescan`,
`terraform_fmt`, `terraform_validate`, `k8s_schema`, `docker_build`, `other`.

## Finding the Test Command

Use what the repo documents first (README, CONTRIBUTING, Makefile, CI config).
Otherwise:

| Marker | Command |
| --- | --- |
| `package.json` with a `test` script | `npm test` (or `pnpm test`, `yarn test` per lockfile) |
| `pyproject.toml`, `pytest.ini`, `tests/` | `pytest` |
| `go.mod` | `go test ./...` |
| `pom.xml` | `mvn -q test` |
| `build.gradle*` | `./gradlew test` |
| `Cargo.toml` | `cargo test` |
| `Gemfile` with specs | `bundle exec rspec` |

No test command found means `tests: not_run` and "needs review". Don't write
new tests just to get a pass.

## Lockfile Updates

Update the lockfile with the ecosystem's own tool, without running install
scripts where the tool allows it:

| Ecosystem | Command |
| --- | --- |
| npm | `npm install --package-lock-only --ignore-scripts <pkg>@<version>` |
| pnpm | `pnpm install --lockfile-only --ignore-scripts` |
| Yarn | `yarn up <pkg>@<version>` (Berry) |
| pip-tools | `pip-compile --upgrade-package <pkg>==<version>` |
| Poetry | `poetry lock` after the constraint change |
| Go | `go get <module>@<version> && go mod tidy` |
| Maven, Gradle | edit the version; no lockfile unless the repo uses one |
| Bundler | `bundle lock --update <gem>` |

A transitive dependency: prefer bumping the direct parent. Use an override or
resolution entry only if the repo already uses that pattern, and mark it
"needs review".

## Never

- Add a suppression, ignore file entry or inline ignore comment.
- Loosen a policy, threshold or scanner config.
- Widen IAM, network or public access to make a check pass.
- Commit generated build output or credentials.
