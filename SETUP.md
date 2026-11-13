# Setting up this repository

A one-time checklist to make this baseline an organisation's own. Work through it in order, then delete this file and
its link in `README.md`. Nothing else in the repository refers to it.

The checks (`checks.yml`) already pass with no setup. The pipeline (`terraform.yml`) stays off until step 6.

## 1. Name the organisation

- Replace `acme` with the organisation's login. `rg -l '\bacme\b' -g '!**/tests/**' -g '!*_test.rego' -g '!examples/**'` lists
  the files. The tests and the examples use `acme` as made-up data and can stay.
- `.github/CODEOWNERS`: replace `@acme/platform-admins` with the team that runs this repository. That team needs write
  access here. The docs call it "the platform team".

## 2. Decide the conventions

Each item below is a starting point with ideas in a comment next to it. Change what does not fit, then run `task check`.

| What | Where | Decide |
| --- | --- | --- |
| Team roles and repository workloads | `policy/data/naming.yaml` | the last word of a team slug and of a repository name; `[]` switches the check off |
| Name patterns and length | `policy/github/{repository,team}/*.rego` (`name_pattern`, `slug_pattern`, `max_name_length`) | if names are not `<product>-<workload>` and `<domain>-<role>` |
| What every repository grants | `config/templates/repo.yaml` | a platform team as `admin`, a security team as `pull`, or only the owner team |
| New repository settings | `terraform/repo-create/variables.tf` (`defaults`) | merge methods, Actions policy, forking, topics |
| Organisation Owners | `policy/data/owners.yaml` | the logins that may be Owners (add them with their member files) |
| External collaborator expiry | `policy/data/limits.yaml` | how far ahead `expires` may be |

Update `docs/design/conventions/naming.md` to match the policy if the naming changes.

## 3. Decide the organisation baseline

`config/org/` is what `terraform/org` applies to every repository:

- `properties/`: `secret_scanning`, `owner_team`, `branch_protection`. Delete one only together with the rulesets and repository
  files that use it.
- `rulesets/branch-protection.yaml`: a pull request with a code owner's approval on every default branch. On an organisation
  with existing repositories, consider `enforcement: evaluate` first. Read the rule insights, then switch to `active`.
- `rulesets/branch-protection-strict.yaml`: the opt-in tier, for repositories with `branch_protection: strict`.
- `rulesets/secret-scan.yaml`: point `required_workflows` at the organisation's scan workflow, or delete the file. The
  comment in it explains both. Without the workflow it still blocks force pushes and deletion where `secret_scanning` is true.

## 4. Set up the pipeline

Follow [pipeline setup](docs/operations/pipeline.md) steps 1 to 5:

- the state store;
- the three cloud identities (plan, plan-main, apply);
- the GitHub Apps;
- the environments and variables;
- the branch ruleset of this repository.

Leave `TF_BACKEND` unset for now.

## 5. Describe what already exists

On an organisation that already has people, teams and repositories, write their files before the first apply. Members and
team memberships are authoritative, so anything missing from the files is removed.

- Add `config/members/`, `config/teams/`, `config/repos/` and `config/externals/` files from `config/templates/`.
- Put names that cannot follow the conventions yet in `policy/data/legacy.yaml`. Teams whose grants come from elsewhere,
  such as a security manager role, go in `config/ignored-teams/`.
- Generate import blocks so that the first apply adopts what exists instead of recreating it:
  - `scripts/gen-imports.sh access <org> > terraform/access/imports.tf`
  - `scripts/gen-imports.sh org <org> > terraform/org/imports.tf`

  Remove them in the next pull request.

A new, empty organisation skips this step.

## 6. Turn it on

- Set the repository variable `TF_BACKEND` (`s3` or `azurerm`).
- Open the adoption pull request. Every plan line should read "will be imported" or be a change you meant.
- Then do [pipeline setup step 6](docs/operations/pipeline.md#6-prove-it).

## 7. Clean up

- Delete this file and its link in `README.md`.
- From now on, every change is a pull request. [`docs/operations/`](docs/operations/README.md) has the everyday flows.
