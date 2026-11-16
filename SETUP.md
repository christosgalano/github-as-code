# Setting up this repository

A one-time checklist to make this baseline an organisation's own. Work through it in order, then delete this file and
its link in `README.md`. Nothing else in the repository refers to it.

The checks (`checks.yml`) already pass with no setup. The pipeline (`terraform.yml`) stays off until step 7.

## Before you start

**Who**: an organisation Owner (for the GitHub Apps and the first team), and someone who can create a storage bucket and
identities in AWS or Azure. **Plan**: read the requirements at the top of
[pipeline setup](docs/operations/pipeline.md#set-it-up-once): some controls need GitHub Team or Enterprise.

**Tools** for the local checks (`task check`): `task`, `terraform` (the version in `.terraform-version`), `tflint`, `opa`,
`regal`, `conftest`, `check-jsonschema`, `jq`, `shellcheck`, `actionlint`; and `gh`, logged in, for the export in step 6.
`pre-commit` runs the same file checks as CI. The versions CI uses are at the top of `.github/workflows/checks.yml`.

**Words used here**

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

## 1. Get the repository

- Create an empty private repository in the organisation, for example `github-as-code`, and push this one to it. Keep it
  private: `config/` names every member and external collaborator.
- Run `task check`: it passes before any change.

## 2. Name the organisation

- Replace `acme` with the organisation's login. `rg -l '\bacme\b' -g '!**/tests/**' -g '!*_test.rego' -g '!examples/**'` lists
  the files. The tests and the examples use `acme` as made-up data and can stay.
- Pick the team that runs this repository; the docs call it "the platform team". If it does not exist, an Owner creates it
  (the organisation's **Teams**, **New team**) and adds its people. Give it **Write** on this repository (the repository's
  **Settings**, **Collaborators and teams**). In `.github/CODEOWNERS`, replace `@acme/platform-admins` with
  `@<org>/<its slug>`.

## 3. Decide the conventions

Each item below is a starting point with ideas in a comment next to it. Change what does not fit, then run `task check`.

| What | Where | Decide |
| --- | --- | --- |
| Team roles and repository workloads | `policy/data/naming.yaml` | the last word of a team slug and of a repository name; `[]` switches the check off |
| Name patterns and length | `policy/github/{repository,team}/*.rego` (`name_pattern`, `slug_pattern`, `max_name_length`) | if names are not `<product>-<workload>` and `<domain>-<role>` |
| What every repository grants | `config/templates/repo.yaml` | a platform team as `admin`, a security team as `pull`, or only the owner team |
| New repository settings | `terraform/repo-create/variables.tf` (`defaults`) | merge methods, Actions policy, forking, topics; `default_branch` must match the organisation's **Settings**, **Repository**, **Repository default branch** |
| Organisation Owners | `policy/data/owners.yaml` | the logins that may be Owners (add them with their member files) |
| External collaborator expiry | `policy/data/limits.yaml` | how far ahead `expires` may be |

Update `docs/design/conventions/naming.md` to match the policy if the naming changes.

## 4. Decide the organisation baseline

`config/org/` is what `terraform/org` applies to the organisation and every repository:

- `organization.yaml`: `membership` is `files` (members and team memberships come from this repository) or
  `identity-provider` (Enterprise Managed Users: the identity provider owns them, and a team names an `idp_group`). Keep
  `files` unless the organisation is in an EMU enterprise, and read the EMU note in
  [pipeline setup step 3](docs/operations/pipeline.md#3-the-github-apps) first. Its
  `settings` and `actions` sections are commented out, so they are not managed. Turn one on only from the exporter's
  output (step 6): a field left out takes the provider's default.
- `properties/`: `secret_scanning`, `owner_team`, `branch_protection`. Delete one only together with the rulesets and repository
  files that use it.
- `rulesets/branch-protection.yaml`: a pull request with a code owner's approval on every default branch. On an organisation
  with existing repositories, consider `enforcement: evaluate` first. Read the rule insights, then switch to `active`.
- `rulesets/branch-protection-strict.yaml`: the opt-in tier, for repositories with `branch_protection: strict`.
- `rulesets/secret-scan.yaml`: point `required_workflows` at the organisation's scan workflow, or delete the file. The
  comment in it explains both. Without the workflow it still blocks force pushes and deletion where `secret_scanning` is true.

## 5. Set up the pipeline

Follow [pipeline setup](docs/operations/pipeline.md) steps 1 to 5:

- the state store;
- the three cloud identities (plan, plan-main, apply);
- the two GitHub Apps, with the permissions listed there;
- the environments and variables;
- the branch ruleset of this repository.

Leave `TF_BACKEND` unset for now.

## 6. Describe what already exists

On an organisation that already has people, teams and repositories, write their files before the first apply. Members and
team memberships are authoritative, so anything missing from the files is removed.

- Export the organisation as it is (read-only, ideally with an Owner's token: with less, the settings, Actions,
  organisation roles and rulesets are left out):

  ```sh
  scripts/export-org.sh <org> /tmp/<org>-export
  ```

  It writes `config/`, `policy/data/legacy.yaml` (names that break the conventions) and `policy/data/owners.yaml`, and
  `REPORT.md`: what needs a person to decide (repositories with no owner team, empty teams, externals without a reason, owner
  and expiry, members granted a repository directly, rulesets it could not convert) and what the first apply would change.
- Read the report, copy the files over this repository's, and settle each item in the files. `task check` passes once
  they are settled.
- Merge it in two pull requests. A pull request is checked with the policy of `main`, not its own (so it cannot loosen the
  rules that judge it), so the export's `policy/data/owners.yaml` and `policy/data/legacy.yaml`, and any convention changed
  in step 3, go first, alone. Then the adoption pull request, with `config/` and the import blocks below; leave it open
  until step 7.
- Generate import blocks so that the first apply adopts what exists instead of recreating it:
  - `scripts/gen-imports.sh access <org> > terraform/access/imports.tf`
  - `scripts/gen-imports.sh org <org> > terraform/org/imports.tf`

  Remove them in the next pull request. To see the result before any backend exists, run `terraform init -backend=false`
  and `GITHUB_TOKEN=$(gh auth token) terraform plan -var organization=<org>` in `terraform/access`: it reads the
  organisation and changes nothing.

A new, empty organisation skips this step.

## 7. Turn it on

- Set the repository variable `TF_BACKEND` (`s3` or `azurerm`).
- Push to the adoption pull request again so it plans (on a new organisation, open a pull request that changes
  `config/`). Every line of `plan (access)` should read "will be imported" or be a change you meant.
- Merge it. `plan (org)` runs only on `main`: read its plan in the run before approving `apply (org)`, then approve the other
  applies. Then do [pipeline setup step 6](docs/operations/pipeline.md#6-prove-it).

## 8. Clean up

- Delete this file and its link in `README.md`.
- From now on, every change is a pull request. [`docs/operations/`](docs/operations/README.md) has the everyday flows.
