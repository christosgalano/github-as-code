# github-as-code

GitHub for the organisation (`acme`) as code, run by the platform team. `README.md` has the model; `docs/design/roots.md` and
`docs/design/pipeline.md` say how it runs. This file is rules and routing.

## Where things are

- `config/` is the only place to edit data: one YAML file per thing, named after it (`config/README.md` lists the kinds and their
  schemas in `schemas/`; `config/templates/` has a starting file for each). Logins and repository names are committed, because files are
  keyed by them; an email only in a member's `email` field.
- `terraform/` has the roots that read `config/` (`identity`, `repos`, `org`) and the module that reads it for
  `identity` and `repos` (`terraform/modules/config`). `terraform/tests/fixtures/` (shared by `identity`, `repos` and the policy check) and
  `terraform/*/tests/fixtures/` are made-up data with no real names. Each root has a `README.md`.
- `policy/` has the Rego rules and their data (`owners.yaml`, `limits.yaml`, `naming.yaml`, `maintainers.yaml`, and the debt lists `legacy.yaml` and
  `ignores.yaml`, which only shrink). `docs/design/conventions/naming.md` must say what the policy says. `examples/` are made-up files
  the per-file policy is tested against.
- `scripts/` (`scripts/README.md`), `.github/` (the workflows, the composite actions in `.github/actions/`, CODEOWNERS), `docs/` (below).
  Scripts in actions are called as `"$GITHUB_ACTION_PATH/x.sh"`, and inputs reach them through `env:`, never `${{ }}` inside `run:`.
  The pipeline runs as two GitHub Apps (one read-only for plans) with no ruleset bypass, and signs in to the state store with OIDC
  (`docs/operations/pipeline.md`).

## Route

| Task | Read |
| --- | --- |
| Any change to who can do what (access, member, team, external, repository, org setting) | the `github-change` skill (`.claude/skills/github-change/SKILL.md`, which any agent can read and follow): explain the effect, write no file in `config/` until the person confirms. Then `docs/operations/README.md` and the flow page for the request |
| "A needs X" | `docs/operations/access-request.md`: a team only if A should reach all of it, else a product team. Never a direct grant for a member, a broad team for one repository, or a higher permission for a whole team |
| A policy rule, change check or plan gate refuses something | `docs/operations/checks.md` |
| Rename, archive, release a repository or its environments | `docs/operations/rename-a-repository.md`, `archive-a-repository.md`, `release-from-state.md` |
| Something stays manual, or recovery | `docs/operations/known-limitations.md`, `state.md`, `adopt-the-organisation.md` |
| A change to who may do what | start in `docs/design/`; schemas, policy and `operations/` follow it |

Every pull request carries the change record (`docs/operations/README.md#every-change-explains-itself`). A change adopters notice adds
a line to `CHANGELOG.md` under **Unreleased**, and under **Upgrade** when they must change their configuration.

## Docs

`operations/` is how to make each change, and `design/` the model written as if it already holds (`roots.md`, `pipeline.md`,
`permissions-model/`, `lifecycles/`, `conventions/`). Say each fact once, in one home, and link to it. Every file, comments in
`config/` and `policy/` included, describes the model as it works, standalone: no counts, read dates or "today". Link to a root's
README (`terraform/<root>/README.md`) only for what that root does.

## Commands

```sh
pre-commit install --install-hooks       # once: enable and prepare the commit hooks
pre-commit run --all-files               # YAML, JSON Schema, Markdown, actionlint, zizmor, Rego format and config policy
scripts/check-config.sh                  # the policy over the real files in config/
python3 scripts/check-change.py <base-config> config \
  --base-policy-data <base-policy-data> --head-policy-data policy/data   # the change checks against the base branch
scripts/check-fixtures.sh                # the cross-file policy over the Terraform fixtures
scripts/check-examples.sh                # the per-file policy over examples/
scripts/check-providers.sh               # no provider but integrations/github in the Terraform roots
for t in scripts/tests/*.sh; do "$t"; done        # the tests of the scripts and the schemas, as CI runs them
tests/actions/run.sh                     # the tests of the actions (real terraform, stub aws and az), as CI runs them
shellcheck -x -S warning scripts/*.sh scripts/tests/*.sh .github/actions/*/*.sh .github/scripts/*.sh
python3 scripts/sync-from-live.py --check  # does config/ still match GitHub? read-only; exit 1 on drift
opa test policy                          # the policy tests
regal lint policy                        # the Rego linter, with .regal/config.yaml
terraform -chdir=terraform/<root> test   # the root's tests, against a mocked provider
task github-api                          # the org plan against a stub GitHub API
task check                               # the full local suite, without live credentials
```

These are what CI runs ([local checks](docs/operations/checks.md#run-checks-locally)). The plan to review is the pull request's CI plan:
a local `terraform plan` lacks the state backend and the live inputs. After a change, fix the file, not the policy; never add to
`legacy.yaml` or `ignores.yaml` to pass.

## Rules

- Never print, log, or commit a token, key, or secret. Do not open `.env*`, keys, or state files.
- A `terraform plan` against the real organisation is read-only and only that: the token goes in the command's environment
  (`GITHUB_TOKEN="$(gh auth token)"`), never in a file. Compare a change with the pull request's CI plan, which has the live inputs.
- Do not apply, destroy, import, or run state commands. The pipeline applies changes. In reviewed mode, every write waits for
  approval on the root's `-apply` environment.
  See `docs/operations/pipeline.md#deployment-modes`.
- A change to `policy/` or the Terraform needs a test: a Rego test next to the rule, a fixture and an entry in
  `terraform/tests/fixtures/expected.txt`, or a `terraform test` run.
- Rego: a missing field is undefined, so `not f(input.x)` on a missing `x` is undefined, not true. Read it with
  `object.get(input, "x", null)` and compare. Do not name a helper `violation` or `deny_*`; conftest treats those as failures.
- GitHub returns team members in lowercase and treats logins and repository names as case-insensitive; the provider does not, so files
  use the canonical spelling.
- Commits are atomic: one logical change each, `type(area): description` with `feature`, `fix`, `docs`, or `chore`. Ask before committing
  or pushing. No `Co-Authored-By` trailers and no "Generated with" lines.
