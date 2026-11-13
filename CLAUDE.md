# github-as-code

GitHub for the organisation (`acme`) as code. Read `README.md` for how it works and `docs/design/` for the model. This file says how to work in the repo.

## Layout

- `config/` is the only place to edit data: one YAML file per thing, `members/<login>.yaml`, `teams/<slug>.yaml`,
  `repos/<name>.yaml`, `externals/<login>.yaml`, `ignored-teams/<slug>.yaml`, and the organisation's `org/organization.yaml`, `org/properties/` and `org/rulesets/`. The
  shape of each is a JSON Schema in `schemas/`; `config/README.md` lists them.
- `terraform/` has the units that read `config/`: `access` (members, teams, repository access, properties; state),
  `repo-create` (creates repositories that do not exist yet; no state), and `org` (organisation settings, Actions, properties and rulesets;
  state). Each has a `README.md`.
- `policy/` holds the Rego rules (`github.repository`, `github.team`, `github.access`, `github.ruleset`,
  `github.property`) and their data (`policy/data/legacy.yaml`, `ignores.yaml`). `docs/design/conventions/naming.md` must say what the
  policy says.
- `terraform/*/tests/fixtures/` are made-up data for the tests. They contain no real names.
- `schemas/` holds a JSON Schema per kind of file; `config/templates/` holds a starting file for each. Real logins and emails are never
  committed.
- `docs/` has `operations/` (how to make each change in this repository, and the pipeline setup) and `design/`: the model
  (`permissions-model/`, `lifecycles/`, `conventions/`) written as it works. A change to who may do what starts in `design/`; the
  schemas, the policy and `operations/` follow it. Say each fact once. Every file, comments in `config/` and `policy/` included,
  describes the model as it works, standalone: no counts, read dates or "today".
- `.github/` has CODEOWNERS, the workflows (`checks.yml`: static checks; `terraform.yml`: plan and apply) and the composite
  actions they use (`.github/actions/`). Scripts are called as `"$GITHUB_ACTION_PATH/x.sh"`, inputs reach them through `env:`,
  never `${{ }}` inside `run:`. The pipeline runs as one GitHub App with no ruleset bypass, and signs in to the state store with
  OIDC (`docs/operations/pipeline.md`).

## Adding something

Adding is adding a file named after the thing. A file says what it joins, so nothing else needs editing:

- A person: `config/members/<login>.yaml` with `role` (`member` or `admin`) and `teams: {<slug>: member|maintainer}`. `admin` makes
  an organisation Owner and also needs the login in `policy/data/owners.yaml`.
- A team: `config/teams/<slug>.yaml`. It lists no members; members name the team in their own file.
- A repository: `config/repos/<name>.yaml` with `team` (the owner), `visibility`, and `access: {<slug>: <permission>}`
  that includes the owner team. Grant by the team's role as `docs/design/permissions-model/teams.md` describes, and keep
  what `config/templates/repo.yaml` grants on every repository.
- Someone outside the organisation: `config/externals/<login>.yaml` with `reason`, `owner` (a member), `expires`
  (a date), and `repos: {<name>: <permission>}`. Never `admin`.

The file name is the key and must equal the `login`, `slug`, or `name` inside it. Names follow `docs/design/conventions/naming.md`.
Updating or removing is a normal edit by a person. By convention automation only adds, or appends at the end of a file.

After adding, run `pre-commit run --all-files` and `scripts/check-config.sh`. Fix the file, not the policy. Never add to `legacy.yaml` or `ignores.yaml` to make a new file pass; those lists only shrink.

## Creating a repository

Copy `config/templates/repo.yaml` to `config/repos/<name>.yaml`, fill it in, and merge. The pipeline creates the repository with the
default settings (`terraform/repo-create`), then applies its properties and team access (`terraform/access`). Give the file a `team` (the owner) and a `description`,
`secret_scanning: true` (required for a new repository) and `branch_protection`. Override a default under `settings:` only with a
reason. Do not add `github_repository` resources to `terraform/access`: removing a file there removes access, never the repository.

## Commands

```sh
pre-commit install                       # once: yamllint and the schema check run on every commit
pre-commit run --all-files               # yamllint, and the shape (JSON Schema) of every config file
scripts/check-config.sh                  # the policy over the real files in config/
scripts/check-access-fixtures.sh         # the cross-file policy over the Terraform fixtures
scripts/tests/*.sh                       # the tests of the scripts and the schemas
opa test policy                          # the policy tests
terraform -chdir=terraform/<unit> test   # the unit's tests, against a mocked provider
task check                               # all of the above, plus tflint, actionlint and shellcheck
```

`terraform plan` against the real organisation needs a token. Use `GITHUB_TOKEN="$(gh auth token)"` in the command's
environment only, never in a file, and only plan. Never apply from a laptop.

## Rules

- Never print, log, or commit a token, key, or secret. Do not open `.env*`, keys, or state files.
- Do not apply, destroy, import, or run state commands. The pipeline applies, and every change that adds, updates, or
  removes waits for an approval on the `apply` environment.
- A change to `policy/` or the Terraform needs a test: a Rego test next to the rule, a fixture and an entry in
  `terraform/access/tests/fixtures/expected.txt`, or a `terraform test` run.
- Rego: a missing field is undefined, so `not f(input.x)` on a missing `x` is undefined, not true. Read it with
  `object.get(input, "x", null)` and compare. Do not name a helper `violation` or `deny_*`; conftest treats those
  as failures.
- GitHub returns team members in lowercase and treats logins and repository names as case-insensitive.
- Commits are atomic: one logical change each, `type(area): description` with `feature`, `fix`, `docs`, or
  `chore`. Ask before committing or pushing. No `Co-Authored-By` trailers and no "Generated with" lines.
