# terraform/repos/

Each repository, and everything its file says about it: the team and user grants, custom property values, Dependabot alerts and
security updates, and environments with their deployment policies. It reads `repos/` of `config/` through `../modules/config`. The
second root to apply, after `identity` (which owns the teams) and before `org` (which selects repositories by id)
([roots](../../docs/design/roots.md)).

State file `repos.tfstate` ([state and saved plans](../../docs/operations/state.md)). The root declares no backend: the pipeline
writes it from the repository's variables, and the tests and checks run with `terraform init -backend=false`. `.terraform.lock.hcl`
is committed. No secret may go into a variable: the saved plan is a run artifact.

## The repository

`github_repository.this` has one instance per file and reconciles `name` and `archived` only. `ignore_changes` lists every other
attribute, so an adopted repository is never rewritten and a new one is created with its file's settings and the defaults in
`variables.tf`, but for the settings `config/org/settings.yaml` says the organisation enforces, which it does not send
([roots](../../docs/design/roots.md#repositories)). A new repository is created from the template named in `config/template-repository.yaml` (`repository: <name>`); without
that file it is created empty, with an initial commit (`auto_init`), and the owner pull request is not opened. `prevent_destroy` stops a plan that would delete a repository.
There is no `archive_on_destroy` and no default-branch resource, on purpose. `scripts/tests/repos-lifecycle-test.sh` keeps that list
whole.

A file with `id` is looked up by name and must resolve to that id. A file without one may be created.

## Environments

A declared environment that already exists in GitHub is imported, not created: the plan job passes the live ones as
`live_environments` (`scripts/existing-envs.sh`), and the import id is `<repository>:<environment>`. Declared branch patterns that
exist live are imported the same way from `live_deployment_policies` (`scripts/existing-envs.sh --policies`: key
`<repository>/<environment>/<pattern>`, id `<repository>:<environment>:<policy id>`). This root is the one owner of both imports;
`scripts/gen-imports.sh` emits neither. `released.tf` holds the standing
half of releasing environments from state ([release from state](../../docs/operations/release-from-state.md)).

## Tests

`terraform -chdir=terraform/repos test` runs against a mocked provider, with fixtures in `tests/fixtures/` and the shared ones in
`../tests/fixtures/`.

## Repository CI rulesets

A repository file's optional `merge` block manages one branch ruleset. `merge.ruleset_id` imports an existing ruleset by
`<repository>:<ruleset-id>`. Its bypass list is set at creation and ignored afterwards, because the read-only plan App reads it as
empty ([known limitations](../../docs/operations/known-limitations.md#merge-ruleset-bypass)). Follow the [required checks runbook](../../docs/operations/required-checks.md) for scope, review,
adoption and retirement.
