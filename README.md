# github-as-code

A baseline for managing a GitHub organisation (here called `acme`) as code: people, teams, repository access, environments, new
repositories, and the organisation's settings, custom properties, rulesets, custom repository roles and Actions policy are
files in this repository. The checks, the policy, the workflows and their actions are all here and need no other repository.

To adopt it, follow [`SETUP.md`](SETUP.md) once, then delete it.

## How it works

- **One file per thing, named after it.** A person lists their teams; a repository lists every grant on it, teams and people; an
  outside collaborator says who they are and who answers for them. Adding something is adding a file, so two people rarely edit
  the same one.
- **Checked before planned.** A JSON Schema checks the shape of every file (a pre-commit hook, so a typo fails on commit), a
  policy (Rego, run with `conftest`) checks names, ownership, review dates and the rules across files, and change checks compare
  the pull request with its base.
- **Access goes through teams.** Organisation roles are declared in the team's file (`all_repo_admin` only per person); anything else
  is an exception with an owner, a reason and a review date.
- **A new repository is one file.** Merging it creates the repository with its settings, access, environments and the
  organisation's rulesets from the first minute. What goes in it (code, CODEOWNERS, workflows) is the owner team's first pull request.
- **Plan on the pull request, apply a saved plan behind an approval.** Nothing changes the organisation except the pipeline,
  and the pipeline applies only the exact plan that a person approved.

## How a change flows

A pull request edits `config/`. `checks` validates it, and the plans of `identity` and `repos` run with a GitHub App that can only
read. A reviewer reads the files and the plan. After the merge each of three roots, `identity`, `repos` and `org`, plans in turn,
saves the plan, waits for a platform team approval, and an elevated App applies that saved plan. Neither App bypasses a ruleset.
Every `-` and `~` line in a plan matters, because team members and repository collaborators are authoritative. The detail:
[pipeline](docs/design/pipeline.md).

## Make a change

1. Copy the template for the kind of thing from [`config/templates/`](config/templates/) into `config/`, named after it, and fill it in.
2. Run the [local checks](docs/operations/checks.md#run-checks-locally) (`task check` runs them all). Fix the file, not the policy.
3. Open a pull request. A platform team member other than you reviews it; the approvals after the merge are in
   [review and approve](docs/operations/review-and-approve.md).

Each kind of change step by step: [`docs/operations/`](docs/operations/README.md).

## Layout

```text
config/         the YAML people edit: the only place to edit data (shapes: config/README.md)
  members/ teams/ repos/ externals/ apps/ ignored-teams/   one file per person, team, repository, outside collaborator,
                  installed GitHub App (a record only) and team whose grants come from elsewhere
  org/            organization.yaml (membership mode), settings.yaml, actions.yaml, properties/, rulesets/ and
                  repository-roles/ (the baseline ships the first five; roles are optional)
  template-repository.yaml   the template new repositories are created from (optional)
  templates/      a starting file for each kind (org/templates/ for the organisation files); nothing reads them
schemas/        a JSON Schema for each kind of file in config/: the reference for their shape
terraform/      the roots that read config/: identity, repos, org (docs/design/roots.md)
policy/         Rego rules and their tests, and their data (data/: naming word lists, limits, Owners, known debt)
examples/       valid, invalid and legacy files the policy is tested against
docs/           operations/ (how to make each change, set up and run the pipeline), design/ (the permissions model, roots,
                pipeline, lifecycles and naming)
scripts/        what the checks and the pipeline call, and the adoption tools (export-org.sh, sync-from-live.py, gen-imports.sh)
.github/
  workflows/      checks.yml (static checks, every pull request), terraform.yml (plans and applies) and daily-check.yml (the daily check)
  actions/        the composite actions the workflows use: setup, plan, apply, report, cloud sign-in, App token, linters
  scripts/        helpers of checks.yml
.pre-commit-config.yaml   yamllint and the schema check for each kind of file, on every commit
```

`terraform/` holds the three roots, `identity`, `repos` and `org`, and `modules/config`, which reads `config/` for the first two.
`members/`, `teams/`, `repos/`, `externals/`, `apps/` and `ignored-teams/` start empty: each is filled one file at a time, by pull
request, starting from `config/templates/`; `config/org/` holds the baseline organisation properties and rulesets. Made-up entries
for the tests are in `terraform/tests/fixtures/` and `examples/`. The repository root also holds the hook and lint configuration:
`.pre-commit-config.yaml`, `.yamllint.yaml`, `.tflint.hcl`, `trivy.yaml` and `.regal/`, all run by the checks.

## The files mirror the organisation

`config/` is written from the live organisation by [`scripts/export-org.sh`](scripts/export-org.sh) the first time and kept in step
with it by [`scripts/sync-from-live.py`](scripts/sync-from-live.py) ([sync from live](docs/operations/sync-from-live.md)), so the
first apply adopts what exists ([adopt the organisation](docs/operations/adopt-the-organisation.md)). What is live but outside the
model, such as a direct grant to a member, is in the files as it is and listed as known debt in `policy/data/`: the policy warns on
it and fails on anything new, and those lists only shrink.

## The pipeline

| Workflow | Runs | Needs |
| --- | --- | --- |
| [`checks.yml`](.github/workflows/checks.yml) | every pull request and push to `main`: Terraform fmt, validate, tflint and tests; Trivy; OPA fmt, regal, tests and conftest over `config/`; pre-commit; script tests; shellcheck; actionlint. One gate job, `checks`, to require in the branch ruleset. | nothing: no cloud, no organisation access |
| [`terraform.yml`](.github/workflows/terraform.yml) | plans on a pull request; on `main` plans each root in turn, stores the plan, and applies behind an approval | a state store, identities and two GitHub Apps ([setup](docs/operations/pipeline.md)); skipped until `TF_BACKEND` is set |
| [`daily-check.yml`](.github/workflows/daily-check.yml) | every day: the policy over `config/` and the review and end dates; keeps one issue up to date ([daily check](docs/operations/daily-check.md)) | nothing: read-only, no cloud, no organisation access |

The state lives in a store the organisation already has: an S3 bucket (AWS) or an Azure Storage blob container. Both are
reached with GitHub's OIDC token, so no cloud secret is stored. Each root declares no backend in code: the workflow writes it
from repository variables, so the store is chosen without editing the Terraform. Planning and applying use separate
identities, in the cloud and on GitHub. Another backend is one case in three scripts
([adding a backend](docs/operations/pipeline.md#adding-another-backend)).

## Documentation

| | |
| --- | --- |
| [`docs/operations/`](docs/operations/README.md) | how to make each change, run the pipeline, set it up and recover |
| [`docs/design/`](docs/design/README.md) | the permissions model, roots, pipeline, lifecycles and conventions |
| [`config/README.md`](config/README.md) | each kind of file and its schema |
| [`docs/design/conventions/naming.md`](docs/design/conventions/naming.md) | naming |
| [`policy/`](policy/README.md), [`scripts/`](scripts/README.md), [`terraform/org/`](terraform/org/README.md) | each part |

Local checks: `task check` (see `Taskfile.yml`).
