# github-as-code

Manage a GitHub organisation through reviewed YAML changes. The baseline covers members, teams, repository access and
settings, environments, rulesets, custom properties, and Actions policy. It includes the Terraform, policy and workflows
needed to run it in your own organisation with AWS or Azure.

Here is a repository entry. Its owner team can push, and the repository runs GitHub Actions.

```yaml
name: acme-frontend
description: Customer-facing web application for Acme
team: acme-web-developers
visibility: private
actions: true
properties:
  secret_scanning: true
access:
  acme-web-developers: push
```

- **Try it locally.** Install Conftest, then run `scripts/check-examples.sh` in a clone. It checks fictional
  [examples](examples/README.md) with the same Rego rules as CI.
- **Adopt it.** Create a private copy for your organisation's live configuration, then follow the [setup guide](SETUP.md).
- **Contribute upstream.** Open a pull request from a fork with a fix, feature or documentation update.
  The checks work with sample data and no organisation credentials. See [contributing](CONTRIBUTING.md).

**Status: 0.x.** The template is tested against a simulated GitHub, with the real Terraform provider, and no organisation has
reported a full live run of it yet. Start with a test organisation or a read-only plan, and send a
[field report](https://github.com/christosgalano/github-as-code/issues/new?template=field-report.yml): it tells the next one what
holds. People join through member files, the path the template is built around; Enterprise Managed Users and SAML team sync are
experimental. [Members](docs/design/permissions-model/members.md).

Private deployments need GitHub Enterprise for required environment reviewers. On GitHub Team, set
`TF_APPLY_MODE=on-merge` explicitly if you want the approved pull request to be the approval for applying.
[Deployment modes](docs/operations/pipeline.md#deployment-modes).

## How it works

- **One file per thing, named after it.** A person lists their teams; a repository lists every grant on it, teams and people; an
  outside collaborator says who they are and who answers for them. Adding something is adding a file, so two people rarely edit
  the same one.
- **Checked before planned.** The commit hooks check the shape of each file and run the policy across `config/`. The policy
  checks names, ownership, review dates and references between files. CI also compares the pull request with its base.
- **Access goes through teams.** Organisation roles are declared in the team's file (`all_repo_admin` only per person); anything else
  is an exception with an owner, a reason and a review date.
- **A new repository is one file.** Merging it creates the repository with its settings, access, environments and the
  organisation's rulesets from the first minute. What goes in it (code, CODEOWNERS, workflows) is the owner team's first pull request.
- **Preview on the pull request, apply a saved plan.** The pipeline plans again on `main` after the merge. In the default
  mode, a reviewer approves that saved plan before its apply.

## How a change flows

A pull request edits `config/`. The `checks` job validates it. In a configured private copy, pull requests from branches
in that repository preview affected `identity` and `repos` roots with a read-only GitHub App. After merge, affected roots
run in order. Each apply uses its saved plan. Review every removal or permission change because these
files are authoritative for team membership and repository collaborators. [Pipeline design](docs/design/pipeline.md).

## Change your organisation

1. Copy the template for the kind of thing from [`config/templates/`](config/templates/) into `config/`, named after it, and fill it in.
2. `git add` the file, then run the [local checks](docs/operations/checks.md#run-checks-locally) with `task check`: the hooks check only
   files git knows.
3. Open a pull request. A platform team member other than you reviews it; the approvals after the merge are in
   [review and approve](docs/operations/review-and-approve.md).

Each kind of change step by step: [`docs/operations/`](docs/operations/README.md).

## Repository layout

```text
config/
├── members/          Organisation members and memberships
├── teams/            Teams and organisation roles
├── repos/            Repositories, access and settings
├── externals/        External collaborator records
├── apps/             GitHub App records
├── ignored-teams/    Teams with separately managed grants
├── org/              Organisation settings and rulesets
└── templates/        Starter YAML files

terraform/
├── identity/         Members, teams and role assignments
├── repos/            Repositories and their resources
├── org/              Organisation-wide resources
└── modules/config/   Shared YAML loader

policy/               Rego rules, tests and policy settings
schemas/              JSON Schemas for configuration
scripts/              Adoption and validation tools
examples/             Sample configuration and test cases
docs/                 Design and runbooks
.github/              Workflows, actions and CI helpers
```

The starter configuration has empty member, team, repository, collaborator and App directories. Use the templates to add
entries or export an existing organisation as part of adoption. The tests use fictional data from `terraform/tests/fixtures/`
and `examples/`. [Configuration reference](config/README.md).

## The files mirror the organisation

`config/` is written from the live organisation by [`scripts/export-org.sh`](scripts/export-org.sh) the first time and kept in step
with it by [`scripts/sync-from-live.py`](scripts/sync-from-live.py) ([sync from live](docs/operations/sync-from-live.md)), so the
first apply adopts what exists ([adopt the organisation](docs/operations/adopt-the-organisation.md)). What is live but outside the
model, such as a direct grant to a member, is in the files as it is and listed as known debt in `policy/data/`: the policy warns on
it and fails on anything new, and those lists only shrink.

## The pipeline

| Workflow | Runs | Needs |
| --- | --- | --- |
| [`checks.yml`](.github/workflows/checks.yml) | Validates every pull request, including forks, and pushes to `main` | GitHub Actions |
| [`terraform.yml`](.github/workflows/terraform.yml) | Previews affected roots and applies saved plans on `main` | [State, cloud identities and two GitHub Apps](docs/operations/pipeline.md) |
| [`daily-check.yml`](.github/workflows/daily-check.yml) | Keeps one issue with the [hygiene report](docs/operations/daily-check.md): policy, review dates and, with live drift on, drift, grants the files do not hold, Owners and stale repositories | GitHub Actions |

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

Run `task check` locally with fictional data and no GitHub organisation or cloud account. [Tool requirements](CONTRIBUTING.md#run-the-checks).

[MIT license](LICENSE) · [Report a vulnerability](SECURITY.md)
