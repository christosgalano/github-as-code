# Setting up this repository

A one-time checklist for deploying this baseline in your organisation. Keep the guide for reference when upgrading the
template or setting up another organisation.

The checks (`checks.yml`) already pass with no setup. The pipeline (`terraform.yml`) stays off until step 7.

## Before you start

**Who**: an organisation Owner (for the GitHub Apps and the first team), and someone who can create a storage bucket and
identities in AWS or Azure. **Plan**: read the requirements at the top of
[pipeline setup](docs/operations/pipeline.md): some controls need GitHub Team or Enterprise.

**Tools** for the local checks (`task check`): `task`, `terraform` (the version in `.terraform-version`), `tflint`, `opa`,
`regal`, `conftest`, `check-jsonschema`, `jq`, `shellcheck`, `actionlint`; and `gh`, logged in, for the export in step 6.
`pre-commit` runs the same file checks as CI. The versions CI uses are at the top of `.github/workflows/checks.yml`.

### Words used here

| Word | Meaning |
| --- | --- |
| Owner | the organisation role that can change everything, including billing and settings |
| team slug | a team's name as it appears in its URL: `https://github.com/orgs/<org>/teams/<slug>` |
| ruleset | a set of rules on branches (pull request required, no force push) that the organisation applies to many repositories |
| custom property | a field the organisation defines for every repository (here the owner team, for example), which rulesets can select on |
| GitHub App | an identity that is not a person, with its own permissions; the pipeline acts as one |
| environment | a named set of secrets and variables in a repository, released to a job only from allowed branches and after approval |
| OIDC | how a workflow proves to AWS or Azure which repository and environment it runs for, so no cloud key is stored |
| Enterprise Managed Users (EMU) | an enterprise whose accounts are created by the identity provider; single sign-on (SAML) alone is not EMU |
| team synchronization | with SAML single sign-on through Entra ID or Okta, GitHub fills a team from identity provider groups; not EMU |

## 1. Get the repository

- Clone the template and push a copy to a new, empty **private** repository in your organisation. Keep upstream as a
  separate remote if you want to review future updates: each release is a tag, and [CHANGELOG.md](CHANGELOG.md) says what
  changed and what an update needs from you. Use a public fork for upstream contributions and keep the live
  `config/`, including member and collaborator records, in your private copy.
- Run `task check`: it passes before any change.

## 2. Name the organisation

- Replace `acme` with the organisation's login. `rg -l '\bacme\b' -g '!**/tests/**' -g '!*_test.rego' -g '!examples/**'` lists
  the files. The tests and the examples use `acme` as made-up data and can stay.
- Pick the team that runs this repository; the docs call it "the platform team". If it does not exist, an Owner creates it
  (the organisation's **Teams**, **New team**) and adds its people. Give it **Write** on this repository (the repository's
  **Settings**, **Collaborators and teams**). In `.github/CODEOWNERS`, replace `@acme/platform-admins` with
  `@<org>/<its slug>` on the commented example line and uncomment it.

## 3. Decide the conventions

Each item below is a starting point with ideas in a comment next to it. Change what does not fit, then run `task check`.

| What | Where | Decide |
| --- | --- | --- |
| Team roles and repository workloads | `policy/data/naming.yaml` | the last word of a team slug and of a repository name; `[]` switches the check off |
| Name patterns and length | `policy/github/{repository,team}/*.rego` (`name_pattern`, `slug_pattern`, `max_name_length`) | if names are not `<product>-<workload>` and `<domain>-<role>` |
| Platform team for repository administration | `config/templates/repo.yaml`, `policy/github/access/inputs.rego`, `terraform/repos/locals.tf` | The default slug is `platform-admins`. If you choose another slug, set the same value in both `admin_team` definitions and use it in new repository files. |
| New repository settings | `terraform/repos/variables.tf` (`defaults`) | merge methods, forking, topics, secret scanning; a repository file overrides one under `settings:` with a reason. `default_branch` must match the organisation's **Settings**, **Repository**, **Repository default branch** |
| Template repository (optional) | `config/template-repository.yaml`, from `config/templates/template-repository.yaml` | whether new repositories are created from a template repository (code, CODEOWNERS, workflows) or empty with an initial commit. Without the file there is none, and nothing else changes ([roots](docs/design/roots.md#repositories)) |
| Organisation Owners | `policy/data/owners.yaml` | the logins that may be Owners (add them with their member files) |
| Review dates | `policy/data/limits.yaml` | how far ahead an external's `review_due` may be (`max_review_months`), and the days before an end date that the policy warns (`warn_days`) |
| Control repository | `policy/data/limits.yaml` | `control_repository`, the repository this configuration lives in (it must have a file in `config/repos/` with `actions: true`), and `control_checks`, the status checks a ruleset must require on it (`checks`) |

Optionally set role ceilings and reserve the manager suffix in `policy/data/naming.yaml`. Keep the named maintainer exceptions empty
unless an Owner approves an exception for a particular team. [Team roles](docs/design/permissions-model/teams.md#optional-role-ceilings).

Update `docs/design/conventions/naming.md` to match the policy if the naming changes.

## 4. Decide the organisation baseline

`config/org/` is what `terraform/org` applies to the organisation and every repository:

- `organization.yaml`: `membership` is `files` (members and team memberships come from this repository) or
  `identity-provider` (Enterprise Managed Users: the identity provider owns them, and a team names an `idp_group`). Keep
  `files` unless the organisation is in an EMU enterprise ([members](docs/design/permissions-model/members.md#enterprise-managed-users)).
  With `identity-provider`, `config/members/` is not applied. `team_sync` is `true` only with `files` on an organisation that uses
  team synchronization (SAML single sign-on with Entra ID or Okta): a team can then name the identity provider groups GitHub fills
  it from, and `identity` plans with the elevated App, on `main` only
  ([team synchronization](docs/design/permissions-model/members.md#team-synchronization)). `secret_protection` is `true` only
  when the organisation has GitHub Secret Protection or Advanced Security for private repositories; without it GitHub refuses
  secret scanning there
  ([secret scanning](docs/design/permissions-model/org-baseline.md#secret-scanning)).
- `settings.yaml`: the organisation's settings, shipped with the defaults in the
  [org baseline](docs/design/permissions-model/org-baseline.md#settings). **Set `billing_email` before the first apply** (a placeholder
  ships) and review every other field against the live organisation (`scripts/export-org.sh`, step 6): the first apply writes all of
  them. Delete the file to leave the settings unmanaged.
- `actions.yaml`: the Actions policy: GitHub's and verified creators' actions, SHA pinning, a read-only default token, and no pull
  request approval by workflows. Add reviewed third-party actions to `patterns_allowed`. The `org` plan refuses it until at least one
  repository file says `actions: true`, so add the control repository's file (`config/repos/<control_repository>.yaml`, from
  `config/templates/repo.yaml`) before the first `org` plan. Delete the file to leave Actions unmanaged.
- `repository-roles/`: none ships; add a custom role from `config/org/templates/org-repository-role.yaml` only if the organisation has
  GitHub Enterprise Cloud and a team needs one.
- `properties/`: `secret_scanning`, `owner_team`, `branch_protection`. Delete one only together with the rulesets and repository
  files that use it.
- `rulesets/branch-protection.yaml`: a pull request with a code owner's approval on every default branch. On an organisation
  with existing repositories, consider `enforcement: evaluate` first. Read the rule insights, then switch to `active`.
- `rulesets/branch-protection-strict.yaml`: the opt-in tier, for repositories with `branch_protection: strict`.
- `rulesets/secret-scan.yaml`: point `required_workflows` at the organisation's scan workflow, or delete the file. The
  comment in it explains both. Without the workflow it still blocks force pushes and deletion where `secret_scanning` is true.
- `rulesets/release-tags.yaml`: `v*` tags cannot be moved or deleted; Owners bypass. Delete it if the organisation does not tag releases.
- `rulesets/signed-commits.yaml`: signed commits on every default branch. It starts in `evaluate`: once the ruleset insights show
  no push it would block, set `enforcement: active`.

## 5. Set up the pipeline

Follow [pipeline setup](docs/operations/pipeline.md), up to turning it on:

- the state store (S3 bucket or Azure blob container);
- the cloud identities: a plan one that reads the state, and an apply one that reads and writes it;
- the two GitHub Apps: one read-only, used by the plans of `identity` and `repos` on pull requests, and an elevated one for the
  applies and the `org` plan (an Owner creates them);
- the six environments, `identity-plan`, `repos-plan`, `identity-apply`, `repos-apply`, `org-plan` and `org-apply`: the plan
  ones for pull requests and the others from `main` only;
- the [deployment mode](docs/operations/pipeline.md#deployment-modes). The default requires environment reviewers. Choose
  `TF_APPLY_MODE=on-merge` only if pull request review should authorise the apply;
- the repository variables, with `TF_BACKEND` set last;
- the branch ruleset of this repository, requiring `checks` (the `control_checks` of step 3).
  [Manage this protection in configuration after adoption](docs/operations/required-checks.md#protect-the-control-repository).

Leave `TF_BACKEND` unset for now.

## 6. Describe what already exists

On an organisation that already has people, teams and repositories, write their files before the first apply. Members and
team memberships are authoritative, so anything missing from the files is removed.

- Export the organisation as it is (read-only, ideally with an Owner's token: with less, the settings, Actions,
  organisation roles and rulesets are left out), into a new directory outside this repository:

  ```sh
  scripts/export-org.sh <org> ../<org>-export
  ```

  It writes `config/` (with the membership mode in `organization.yaml`, and the settings and Actions files when it could read
  them: they replace the shipped defaults with what the organisation has, to be tightened later in their own pull requests), `policy/data/legacy.yaml` (names that break the conventions) and `policy/data/owners.yaml`, and `REPORT.md`: what needs a
  person to decide (repositories with no owner team, empty teams, externals without a reason, owner and review date, members granted
  a repository directly, rulesets it could not convert) and what the first apply would change.
- Read the report, copy the files over this repository's, and settle each item in the files. Then `python3
  scripts/sync-from-live.py --org <org>` fills the `id` of every member, external and repository, and `--check` must exit 0.
  `task check` passes once they are settled. `sync-from-live.py` also keeps `config/` in step with GitHub later
  ([sync from live](docs/operations/sync-from-live.md)).
- Merge it in two pull requests. A pull request is checked with the policy of `main`, not its own (so it cannot loosen the
  rules that judge it), so the export's `policy/data/owners.yaml` and `policy/data/legacy.yaml`, and any convention changed
  in step 3, go first, alone. Then the adoption pull request, with `config/` and the import blocks below; leave it open
  until step 7.
- Generate import blocks so that the first apply adopts what exists instead of recreating it:
  - `scripts/gen-imports.sh identity <org> > terraform/identity/imports.tf`
  - `scripts/gen-imports.sh repos <org> > terraform/repos/imports.tf`
  - `scripts/gen-imports.sh org <org> > terraform/org/imports.tf`

  Remove them in the next pull request. To see the result before any backend exists, run `terraform init -backend=false`
  and `GITHUB_TOKEN=$(gh auth token) terraform plan -var organization=<org>` in a root: it reads the organisation and changes
  nothing. The whole adoption, with its checks: [adopt the organisation](docs/operations/adopt-the-organisation.md).

A new, empty organisation skips this step.

## 7. Turn it on

- Set the repository variable `TF_BACKEND` (`s3` or `azurerm`).
- Push to the adoption pull request again so it plans (on a new organisation, open a pull request that changes
  `config/`). Every line of the `identity` and `repos` plans should read "will be imported" or be a change you meant; an
  adoption changes nothing in GitHub.
- Merge it. The roots run on `main` in order, `identity`, `repos`, then `org`. In reviewed mode, approve `org-plan` before it
  runs and review each saved plan before approving its apply. Finish the [pipeline verification](docs/operations/pipeline.md#6-prove-it).

## 8. Clean up

- Remove temporary import blocks after adoption. Keep a record of any changes you made to the starter defaults.
- From now on, every change is a pull request. [`docs/operations/`](docs/operations/README.md) has the everyday flows.
