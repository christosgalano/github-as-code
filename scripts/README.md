# scripts/

Small scripts the pipelines call, and some for a person to run by hand. All but `bootstrap-owner-pr.sh` and `daily-issue.sh` only read GitHub. Each script's header says how to run it; the runbook for a
script is linked where there is one.

| Script | What it does |
| --- | --- |
| `existing-envs.sh` | Read-only; needs `conftest`, which decodes the repository files. Prints, as a JSON list, the environments the repository files declare that already exist on GitHub (`"<repo>/<env>"`), for the repos plan's `live_environments`; with `--policies`, a JSON object from `"<repo>/<env>/<pattern>"` to the provider's import id `<repo>:<env>:<policy id>` for the declared branch policies that exist live, for `live_deployment_policies`; any read error exits 2 and prints nothing |
| `active-members.sh` | Read-only. Prints, as a JSON list on one line, the logins of the organisation's active members, lowercased and sorted (`GET orgs/<org>/members`; a pending invitee is not in it), for the identity plan's `active_members`; any read error, or an empty list, exits 2 and prints nothing |
| `changed-roots.sh` | Selects roots against the pull request base or each root's last successful main commit, and the App `identity` plans with (elevated with `membership: identity-provider` or `team_sync: true` at the head, the pull request base or `identity`'s last applied commit, which holds `identity` back where that App is not reached) |
| `org-mode.sh` | No network. Prints `membership=` and `team_sync=` from `config/org/organization.yaml`, read one way for `changed-roots.sh`, `gen-imports.sh` and `check-app-permissions.py`: block style only; any other form exits 2 rather than read as the default |
| `check-apply-mode.sh` | Reads required reviewer settings before a deployment and before each privileged job signs in |
| `synced-commit.sh` | Finds the latest main deployment that successfully planned or applied a root |
| `effective-rules.sh` and `rules-diff.py` | Snapshot active ruleset rules on default branches and compare snapshots |
| `rules-snapshot.sh` | Read-only. Prints, as one JSON list, what protects the default branch and every release and hotfix branch, at any depth, of the named repositories (other prefixes with `BRANCH_PREFIXES`): each rule with the ruleset that gives it, and classic protection. Taken before and after a branch rule change, and the two compared; any read error exits 2 and prints nothing |
| `latest-artifact.sh` and `drift-report.sh` | Read an earlier run's artifact and report drift from plans and rule snapshots |
| `gen-imports.sh` | Read-only. Prints a complete `imports.tf` for `identity`, `repos` or `org`: the `import` blocks that adopt what already exists (not environments and their policies: the `repos` root imports those from `existing-envs.sh`) ([adopt the organisation](../docs/operations/adopt-the-organisation.md)). What it cannot read is a `# UNREADABLE` line and exit 3, never a silent skip |
| `export-org.sh` (with `export-org.jq`) | Read-only. Writes an organisation as it is into a new directory: `config/`, the legacy names and Owners for `policy/data/`, and a `REPORT.md` of what needs a decision. The first write of `config/` when adopting ([adopt the organisation](../docs/operations/adopt-the-organisation.md)) |
| `sync-from-live.py` | Read-only on GitHub. Writes the live organisation into `config/`, fills `id`, keeps what only people know ([sync](../docs/operations/sync-from-live.md)); `--check` exits 1 on drift |
| `bootstrap-owner-pr.sh` | The one writer besides `daily-issue.sh`. Opens the pull request that sets a new repository's owner team in its CODEOWNERS (the first of `.github/`, the root and `docs/`, where GitHub looks); runs in the repos apply job only. Does nothing when the repository has no template, when the owner is set or when an open pull request exists; finishes a run that stopped partway (the branch exists) |
| `check-config.sh` | Runs the policy over the real files in `config/`, per file and across files ([checks](../docs/operations/checks.md)) |
| `check-change.py` | Read-only. The change checks, comparing the base branch's `config/` with the pull request's ([checks](../docs/operations/checks.md#change-checks)) |
| `check-fixtures.sh` | Runs the cross-file policy over the Terraform fixtures: valid sets pass, each invalid set fails on its own rule |
| `check-examples.sh` | Runs the per-file policy over `examples/`: valid and legacy examples pass, each invalid one fails |
| `check-providers.sh` | Refuses any provider but `integrations/github` in the Terraform roots; no Terraform and no network |
| `daily-check.sh` | Read-only. The daily check: the policy, the dates ([dates](../docs/design/permissions-model/dates.md)), and a Markdown report |
| `daily-issue.sh` | Keeps the one issue labelled `daily-check` in step with that report ([daily check](../docs/operations/daily-check.md)); the weekly stale-repositories check uses it with its own label |
| `stale-repos.sh` | Read-only. Repositories not archived with no push in a number of days: owner team, and, with a token that reads contents, last committer and whether still a member; a repository or member list it cannot read exits 2 and prints nothing ([stale repositories](../docs/operations/stale-repositories.md)) |
| `check-app-permissions.py` (with `app-permissions.json`) | No network. For each job of the workflows, compares the permissions its tokens hold (the job's `permissions:`, the App token's inputs, the Apps in `docs/operations/pipeline.md`) with what each GitHub call it makes needs, Terraform's included, for the jobs and steps that run with this repository's files (the membership mode decides which App `identity` plans with); exit 1 on a missing permission or a call the data does not know, a warning for a permission no call needs. The data says where each permission comes from |
| `owner-read.sh` | Read-only, for an Owner, not a pipeline. Collects what a member's token cannot see (privileges, 2FA, roles, rulesets, Apps) into one archive to keep out of git |

`tests/` tests the scripts against a stub `gh` or made-up roots and files (`daily-issue.sh` inside `daily-check-test.sh`; `check-config.sh`,
`check-fixtures.sh` and `check-examples.sh` run in CI themselves, and `owner-read.sh` has none), the JSON Schemas, the workflows
(`plan-apply-test.sh` for `terraform.yml`, `daily-check-workflow-test.sh` for the two issue workflows) and
the lifecycle guards of the roots (`repos-lifecycle-test.sh`, `org-lifecycle-test.sh`); `scripts/tests/*.sh` runs them all.
