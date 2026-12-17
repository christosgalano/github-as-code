# Pipeline

How a change gets from a pull request to the organisation, and what guards it on the way. The apply workflow is
`.github/workflows/terraform.yml` and the checks are `.github/workflows/checks.yml`; both are built from the composite actions in
`.github/actions/`, so what a job runs is in this repository and changes by pull request. Who the Apps are and what their tokens may
do: [Apps, tokens and deploy keys](permissions-model/apps-and-tokens.md). How to set it up and keep it running:
[pipeline setup](../operations/pipeline.md). The roots themselves: [roots](roots.md).

## One run

The diagram shows the default reviewed mode. [Deployment modes](../operations/pipeline.md#deployment-modes).

```mermaid
flowchart LR
  PR["Pull request<br/>checks, change checks,<br/>read-only plan"] --> M["Merge to main"]
  M --> I["identity<br/>plan, gate, approve, apply"] --> R["repos<br/>plan, gate, approve, apply"] --> O["org<br/>approve plan, plan, gate,<br/>approve apply, apply"]
```

- Every pull request reports `checks` without secrets. A pull request from a branch in the configured deployment repository
  also previews affected `identity` and `repos` roots with the read-only App (`identity` only with member files, below). In a run
  that saves a plan, the plan gate checks its JSON before the apply approval.
- A push to `main` selects each root against the latest main commit where that root finished a clean plan or applied successfully.
  Without a usable baseline, the root plans. A change to `identity` also plans `repos`. Each selected root waits for prior roots to
  finish, including their applies. A clean plan means there is no apply to approve.
- `org` plans only on `main`. Listing its rulesets needs organisation administration write. In reviewed mode the plan itself
  waits for approval. Each `org` plan runs as the elevated App, so `org` plans only on what it reads or what decides its plan (`scripts/changed-roots.sh`): `config/org/`,
  `terraform/org/`, its plan gate `policy/github/plan/org/`, the actions its jobs use, `terraform.yml` and `.terraform-version`;
  from the repository files only the Actions selection, so `config/repos/` plans `org` when the set of files that say
  `actions: true` changes. A grant, a new repository without Actions, a team, a policy, schema or script change asks for no
  `org-plan` approval.
- With `membership: identity-provider` (Enterprise Managed Users) or `team_sync: true` (team synchronization), GitHub requires
  organisation Members write even to read the identity provider's groups and a team's link to them, so `identity` plans as `org`
  does: on `main` only, as the elevated App, in `identity-apply`, which in reviewed mode asks for an approval before the plan and
  again before the apply. The mode decides it, not whether a team names a group, because the state can hold a link from an
  earlier file: the mode at the head, at a pull request's base and at the last commit `identity` applied all count, so a change
  that leaves the mode plans with the elevated App until it is applied. A pull request does not preview `identity` and its
  overview says it is planned after the merge; a drift run reports it as not checked. `repos` plans as with member files.
- The `identity` and `repos` plans, previews and the saved plans on `main` alike, read GitHub with the provider's new client
  (`GITHUB_LEGACY_CLIENT=false`), which sends requests in parallel and handles the rate limits itself. An apply applies exactly the
  saved plan, so the client changes only how the plan reads; the applies, which write, and the `org` plan keep the legacy client,
  one request at a time.
- To reconcile a change that started outside the files, such as a member accepting an invitation, dispatch a standard run on
  `main`. It refreshes `identity` and `repos` and selects `org` against its last successful baseline. A standard run on another branch
  produces a preview. Select the drift input to make a read-only run on any branch, including `main`.
- One overview job reports every root the run planned, from the status records the plans upload (`terraform-overview`); it applies
  nothing.
- Until the repository variables `TF_BACKEND` and `GH_ORGANIZATION` are set, every job of the workflow is skipped and only the checks
  run, so a fork or a new copy of this repository changes nothing by accident.

Each root has its own state key (`identity.tfstate`, `repos.tfstate`, `org.tfstate`), so a plan reads and locks only its own root
([state and saved plans](../operations/state.md)).

| Environment | Used by | Branches | Reviewers |
| --- | --- | --- | --- |
| `identity-plan` | the read-only plan of `identity`, on pull requests and `main` | all | none |
| `repos-plan` | the read-only plan of `repos`, on pull requests and `main` | all | none |
| `identity-apply` | applies `identity`; with `membership: identity-provider` or `team_sync: true` also plans it, with the elevated App | `main` | the platform team |
| `repos-apply` | applies `repos` | `main` | the platform team |
| `org-plan` | plans `org` with the elevated App | `main` | the platform team |
| `org-apply` | applies the plan `org-plan` saved | `main` | the platform team |

In reviewed mode, the workflow checks for required reviewers and **Prevent self-review** before planning a deployment and
again before each privileged job signs in. During setup, turn off administrator bypass in the four privileged environments.
The reviewer reads the saved plan for that commit. [Review and approve](../operations/review-and-approve.md).

Each environment holds its own cloud identity and its own App credentials under the same names, so what a job can reach comes from
the environment it runs in, not from the workflow file
([the tokens](permissions-model/apps-and-tokens.md#what-each-jobs-token-asks-for)).

## The saved plan

What an approval means:

- **The plan is the apply.** The plan job stores the binary plan next to the state, under `plans/`, and records its location and
  SHA-256 with the commit, run, tool versions, lock-file hash and directory. The apply fetches exactly that object and does not
  plan again. A missing, expired, changed or mismatched plan is refused with the reason and the recovery, which is a new run and a new
  approval ([state and saved plans](../operations/state.md#saved-plans)).
- **Newest-run check.** Before the privileged sign-in, `terraform-newest-run` refuses a re-run of an old run when a newer run exists,
  and fails closed when it cannot read the run list. A re-run therefore never restores older intent.
- **Nobody approves their own change.** Prevent self-review stops only whoever started the run, and on `main` that is whoever
  merged. So in reviewed mode each job that waited for an approval checks, before it signs in, who approved it
  (`scripts/approval-guard.py`). It refuses when one of them took part in a change the job deploys: every commit since the root
  was last in sync, not only the newest, because a change still waiting goes out with the next one. Taking part is authoring or
  committing a commit, a `Co-authored-by` trailer, opening the merged pull request, or, for a pull request a bot opened, being
  assigned to it. Accounts are compared by id. Every approval in the run counts, so a re-run cannot clear a refusal, and a read
  that fails refuses too.
- **One deployment at a time.** Main deployment runs serialize in the workflow-level `main` group. Each pull request can cancel its
  superseded previews. Drift runs have their own queue and cannot supersede a deployment. `scripts/tests/plan-apply-test.sh` exercises
  the queue and privilege conditions.
- **State moved.** Terraform refuses a saved plan made against a state that has since changed; the answer is a new plan and a new
  approval.
- **Read back.** After each apply, the same job plans its root again, refreshing from GitHub with its own token and its plan's
  inputs, and the read-back fails when that plan still proposes a change to a resource (changes to outputs alone pass). GitHub can
  accept a request and keep less than it was sent: a role the provider leaves out on create, a grant or a setting something else
  overrides. The read-back shows it in the run that caused it, instead of in the next plan. It sees what the roots reconcile
  (memberships, grants, properties, environments, rulesets, the organisation's settings), not what a root ignores on purpose,
  such as a repository's settings after creation. A plan that still differs, or fails, is made once more after a pause, because
  GitHub settles some writes a moment later. It takes no lock and saves nothing. A failed read-back does not stop the next roots:
  the apply job stays green and the `read back` job turns the run red, and what it lists is what the next plan would propose. The
  repository variable `TF_READBACK=false` turns it off ([read-back failed](../operations/known-limitations.md#read-back)).
- **What is not promised.** An approved plan is not "current `main` at the moment of approval". A run waiting for approval can apply
  its older plan while a newer run pends; at most one run pends and a newer one replaces it, and the plan summary shows how far
  `main` is ahead. A change made in GitHub's pages need not move the state, so the guards do not see it. The three roots are not one
  transaction. For each: [approval semantics](../operations/known-limitations.md#approval-semantics),
  [org live drift](../operations/known-limitations.md#org-live-drift),
  [non-atomic multi-root apply](../operations/known-limitations.md#non-atomic-multi-root-apply).

## What runs

`checks.yml` runs on every pull request and every push to `main`, without secrets. Its one required status check is `checks`, which
passes when the mandatory jobs pass and each selected expensive job passes. Terraform, Trivy and action tests run when files they
exercise change. A manual run or unknown comparison base selects every job.

| On a pull request | From |
| --- | --- |
| `pre-commit run --all-files` checks YAML, JSON Schema, Rego formatting and workflows | `.pre-commit-config.yaml` |
| The policy over every file and across files: `scripts/check-config.sh` | this repository |
| The change checks: `scripts/check-change.py` compares the base branch's `config/` with the pull request's (skipped when the base branch has no `check-change.py`, which only the pull request that brought them in had) | `.github/scripts/change-checks.sh` |
| The policy runs from the base branch's copy of `policy/`, so a pull request cannot loosen the rules it is judged by | `.github/scripts/base-policy.sh` |
| `regal lint policy`, the policy tests, `scripts/check-fixtures.sh` | this repository |
| `scripts/check-providers.sh`: no provider but `integrations/github`; each plan and apply job runs it again before `init` | this repository |
| `scripts/tests/*.sh`, `plan-apply-test.sh` among them: the concurrency group, the newest-run check before each apply's sign-in, the root order | this repository |
| `terraform fmt`, `validate`, tflint and `terraform test`, per root | `terraform-lint-and-test` |
| The org plan with the pinned provider and a loopback GitHub API | `tests/github-api/plan.py` |
| Each root applied with the pinned provider to a fake GitHub API on loopback, then the read-back (`readback.sh`): a refreshing plan proposes no change | `tests/github-api/converge.py` |
| Trivy over `terraform/` (HIGH and CRITICAL fail) | `terraform-trivy` |
| `tests/actions/run.sh`: the actions' scripts against real Terraform and stub `aws` and `az` commands, with no cloud account | `tests/actions/` |
| ShellCheck over the scripts | `checks.yml` |
| The plans of affected `identity` and `repos` roots as comments (`identity` only with member files: [one run](#one-run)) | `terraform-plan`, as the read-only App |
| What a plan must know from GitHub: the active members for `identity` (`TF_VAR_active_members`), the live environments and their branch policies for `repos`; each script fails closed | `scripts/active-members.sh`, `scripts/existing-envs.sh` |

Each plan job also runs its root's **plan gate** (`policy/github/plan/<root>/`) with conftest, inside `terraform-plan` as its
`plan-check-command`: for `identity` and `repos` on a pull request as a preview, and for all three on `main` before an approval is
asked. A refused plan is never saved and the run's overview reports it as "Policy failed", so nothing is offered for approval. A
refusal stops that root and every root after it; a root before it may already have applied. The next run catches up from each root's own successful baseline. The rules, the change checks and the gate, with what to do
for each: [checks](../operations/checks.md).

A new repository is created by `repos` from the template repository when the organisation has one; the apply then opens the owner
team's pull request (`scripts/bootstrap-owner-pr.sh`), and does nothing of the sort without a template
([new repository](../operations/new-repository.md)). That pull request opens before `org` lets the repository run Actions, so the
organisation's required workflows do not start on it; the `org` apply closes and reopens it, which starts them, because events made
with an App's token start workflows.

Validation keeps this repository in the organisation's Actions selection and in a ruleset that requires its checks by their real
context names (`control-repository-runs-actions`, `control-repository-has-required-checks`), so an Actions-policy change cannot
switch off the control plane unnoticed. An Owner's recovery route is in
[known limitations](../operations/known-limitations.md#actions-self-disable-recovery).

## Hygiene

A workflow, `daily-check.yml`, that runs when the nightly drift run completes and daily in any case, is read-only: it applies nothing, commits nothing, opens no pull request and reads no secret
value. It writes the organisation's hygiene report: the policy over all of `config/`, the dates ([dates](permissions-model/dates.md)),
and, with live drift on, the night's drift and live checks. One issue (label `daily-check`) is kept up to date with it; a separate
job with `issues: write` writes it, so the check never holds that permission. The report fails on what breaks the model (a failing
policy, drift, a repository list the live checks cannot read, a check that could not run) and asks for a look at the rest; a
read the token is refused is reported as not read, never as clean. What a person keeps on purpose (a quiet repository,
self-review off production) is listed for information and never keeps the issue open
([the hygiene report](../operations/daily-check.md)).

Rulesets and organisation settings are not readable with the read-only App, so `org` drift appears only when `org` inputs change and
`org-plan` runs.

### Live drift

A drift run takes unlocked, read-only plans of `identity` and `repos`; with `membership: identity-provider` or `team_sync: true` it does not plan
`identity`, whose plan needs the elevated App, and its report says `identity` was not planned. A root whose apply waits for
approval on `main` (reviewed mode) has changes that are that apply, not drift: the report says they are pending approval. It compares the active ruleset rules on the default branch
of each visible, unarchived repository with the previous snapshot on that branch. The report is available in the run summary
and as an artifact. Enable the night schedule with `TF_DRIFT_ENABLED=true` to include the report in the
[daily check](../operations/daily-check.md#live-drift).

The same job, with the same read-only App, runs the live checks of the hygiene report (`scripts/hygiene-live.py`, artifact
`hygiene`): what GitHub has against the files, beside the plans and in a form a person acts on. Repositories with no file or no owner team,
direct and outside collaborators and team grants the files do not hold, Owners against `policy/data/owners.yaml`, and the
repositories with no push in `STALE_REPOS_DAYS` days (default 180; `scripts/stale-repos.sh`). Each check makes only calls the
read-only App can make (`scripts/check-app-permissions.py` holds them to it), reads every page, and is reported as not read when
GitHub refuses a call, rate limits the run or the run's time for them ends. A run that cannot finish only warns, and the daily check reports it as a check that could not run. Nothing
is changed: the owner team archives a repository, a pull request records a grant.
