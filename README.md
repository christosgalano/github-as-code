# github-as-code

A baseline for managing a GitHub organisation (here called `acme`) as code: people, teams, repository access, new
repositories, and organisation settings (custom properties and rulesets) are files in this repository. To adopt it, replace
`acme` with the organisation's login in `.github/CODEOWNERS` and the docs, set up the pipeline
([pipeline setup](docs/operations/pipeline.md)), and start adding files. Everything else (the checks, the policy, the
workflows and their actions) is already here and needs no other repository.

## How it works

- **One file per thing, named after it.** A file says what it joins: a person lists their teams, a repository lists the
  teams it grants, an outside collaborator lists their repositories. Adding something is adding a file, so two people never
  edit the same one, and nothing else needs editing.
- **Shape and rules are checked separately.** A JSON Schema per kind of file checks its shape (a pre-commit hook, so a typo
  fails on commit). A policy in Rego, run with `conftest`, checks what a schema cannot: names, ownership, expiry, and the
  rules across files.
- **Internal access goes through teams.** Anything else is an exception with an owner, a reason and an expiry.
- **A new repository is one file.** Merging it creates the repository with the organisation's settings, then gives it its
  custom properties and team access, so the organisation rulesets that key on those properties apply from the first minute.
  What goes in it (code, CODEOWNERS, workflows) is the owner team's first pull request.
- **Plan on the pull request, apply a saved plan behind an approval.** Nothing changes the organisation except the pipeline,
  and the pipeline applies only the exact plan that a person approved.

## How a change flows

1. A pull request adds or edits files under `config/`.
2. `checks` validates it: the schemas, the policy over `config/` (with the policy of the base branch, so a change cannot
   loosen the rule that judges it), and the Terraform checks (fmt, validate, tflint, tests, Trivy).
3. `terraform` plans each root read-only and posts the plan as a sticky comment. A reviewer reads the files, then the plan.
   Every `-` and `~` line matters, because team members and repository collaborators are authoritative.
4. After the merge each root is planned again, the plan is stored next to its state, and the apply waits for an approval on
   the `apply` environment. Then exactly that stored plan is applied.

The step-by-step version of each everyday change is in [`docs/operations/`](docs/operations/README.md).

## Layout

```text
config/         the YAML people edit (the only place to edit data)
  members/        <login>.yaml   a person and their teams
  teams/          <slug>.yaml    a team (its members come from the member files)
  repos/          <name>.yaml    a repository: owner team, visibility, grants, properties
  externals/      <login>.yaml   someone outside the organisation: reason, owner, expiry, repositories
  ignored-teams/  <slug>.yaml    a team whose repository grants come from elsewhere (security manager role)
  org/            properties/ and rulesets/: the organisation's custom properties and rulesets
  templates/      a starting file for each kind to copy and fill in (org/templates/ for the organisation files); nothing reads them
schemas/        a JSON Schema for each kind of file in config/: the reference for their shape
terraform/      the roots that read config/
  access/         members, teams, repository access, properties (with state)
  repo-create/    creates repositories that do not exist yet (no state)
  org/            organisation properties and rulesets (with state)
policy/         Rego rules and their tests, plus the lists of known debt (data/)
examples/       valid, invalid and legacy files the policy is tested against
docs/           operations/ (how to make each change, and the pipeline setup), design/ (the permissions model, lifecycles
                and naming)
scripts/        what the checks and the pipeline call
.github/
  workflows/      checks.yml (static checks, every pull request) and terraform.yml (plan and apply)
  actions/        the composite actions the workflows use: setup, plan, apply, report, cloud sign-in, App token, linters
  scripts/        helpers of checks.yml
.pre-commit-config.yaml   yamllint and the schema check for each kind of file, on every commit
```

`members/`, `teams/`, `repos/`, `externals/` and `ignored-teams/` start empty: each is filled one file at a time, by pull
request, starting from `config/templates/`. `config/org/` holds the baseline organisation properties and rulesets. Made-up
entries for the tests are in `terraform/*/tests/fixtures/`.

## The pipeline

| Workflow | Runs | Needs |
| --- | --- | --- |
| [`checks.yml`](.github/workflows/checks.yml) | every pull request and push to `main`: Terraform fmt, validate, tflint and tests; Trivy; OPA fmt, regal, tests and conftest over `config/`; pre-commit; script tests; shellcheck; actionlint. One gate job, `checks`, to require in the branch ruleset. | nothing: no cloud, no organisation access |
| [`terraform.yml`](.github/workflows/terraform.yml) | plans on a pull request; on `main` plans, stores the plan, and applies behind an approval | a state store and identities ([setup](docs/operations/pipeline.md)); skipped until `TF_BACKEND` is set |

The state lives in a store the organisation already has: an S3 bucket (AWS) or an Azure Storage blob container. Both are
reached with GitHub's OIDC token, so no cloud secret is stored. Each root declares no backend in code: the workflow writes it
from repository variables, so the store is chosen without editing the Terraform. Planning and applying use separate
identities, in the cloud and on GitHub. Another backend is one case in three scripts
([adding a backend](docs/operations/pipeline.md#adding-another-backend)).

## More

- The shape of every file: [`config/README.md`](config/README.md).
- Naming: [`docs/design/conventions/naming.md`](docs/design/conventions/naming.md).
- Who reaches what and why: [`docs/design/`](docs/design/README.md), starting with the
  [permissions model](docs/design/permissions-model/README.md).
- Local checks: `task check` (see `Taskfile.yml`).
