# Review and approve a change

The platform team reviews the files and preview on the pull request. In reviewed mode, the team also reviews the saved plan
after the merge. Team member, collaborator and environment lists are authoritative. Read every removal or update in the plan.

## On the pull request

1. **The change record.** The description has every field ([what each says](README.md#every-change-explains-itself)), the
   confirmation is from the owner team, and the rule fits the request: for access, check the case against what each team reaches
   ([access requests](access-request.md#before-choosing)), not only the diff. You are not the requester or the person gaining access.
2. **The files.** They say what the record and the title say, and `checks` is green, including the change checks ([checks](checks.md)). The
   reason, owner and review date of an external, and the login in `policy/data/owners.yaml` for an `admin` (an Owner approves it:
   [organisation Owners](../design/permissions-model/org-owners.md)), are in the file, not in the plan.
3. **The plan.** Open the comment of the plan job for `identity` and `repos`. Its summary line (`N to add, N to change, N to destroy`)
   must match what the files ask for. Look hardest at:

   | In the plan | It means |
   | --- | --- |
   | `github_membership` created, or `role` `admin` | an invitation; an organisation Owner |
   | `github_membership` destroyed | the person leaves the organisation |
   | `github_team_members` or `github_repository_collaborators` with `-` or `~` | someone loses, or changes, access |
   | `github_organization_role_*` | an organisation role (such as `security_manager`) for a person or a team |
   | `github_repository_environment` destroyed | the environment is deleted, its secrets with it. A handoff to a team must say "no longer managed", not destroyed ([release](release-from-state.md)) |
   | `github_repository` archived | only `archived` changes in that plan |
   | `github_repository` with no `id` in its file | created from the template; the owner pull request follows |
   | `github_repository_vulnerability_alerts` or `..._dependabot_security_updates` destroyed | the feature is switched off |
   | `must be replaced`, `forces replacement` | deleted and created again; check what is lost meanwhile. The repos plan gate refuses this for environments, collaborators, property values and deployment policies ([checks](checks.md#repos)) |
   | A line no file explains | the organisation changed in GitHub's pages: [write it back](sync-from-live.md), or let the apply undo it |

   `org` is not planned on a pull request, nor is `identity` with `membership: identity-provider` or `team_sync: true` (the overview says so); read
   the team files then. For a change to `config/org/` read the files: a ruleset's `enforcement`, `bypass` and
   conditions, the organisation settings, and `patterns_allowed` (each pattern is code the organisation's workflows may then
   run: [Actions](actions.md)).
4. **Approve the pull request** only when the record, the files and the plan agree.

## After the merge

In on-merge mode, follow the run in Actions. The pipeline applies the saved plans as the jobs pass their policy gates and any
configured environment rules. The steps below describe reviewed mode. [Deployment modes](pipeline.md#deployment-modes).

Each root with something to do waits in its environment, in the order `identity`, `repos`, `org`. Open the run in the Actions tab and
choose **Review deployments**. The plan you approve is the saved plan of that commit, and the apply consumes exactly it, so read it
there: the summary shows how far `main` is ahead, and an older approved run can still apply while a newer one waits
([pipeline](../design/pipeline.md#the-saved-plan)). A plan with no changes asks for nothing. `org-plan` waits before it plans, so read its
plan once it has run, then approve `org-apply`. With `membership: identity-provider` or `team_sync: true`, `identity-apply` does the same for `identity`:
it waits before the plan, then again before the apply. An administrator cannot bypass it. The approver took part in none of the
changes the job deploys: not its pull request's author, nor anyone who wrote or co-wrote a commit of it or of a change still
waiting since the root last applied. Otherwise the job stops before it signs in, with `approval-guard` naming who and why:
reject the run, then have another reviewer approve a new one (**Run workflow** on `main`)
([pipeline](../design/pipeline.md#the-saved-plan)).

| The change | Approvals |
| --- | --- |
| A member, a team, or an external's file | `identity-apply` for a member or team; `repos-apply` for the external's `users:` lines |
| A repository's file | `repos-apply`; `org-plan` too when the change turns `actions: true` on or off |
| A new repository | `repos-apply`; `org-plan` too when the file says `actions: true` |
| A file in `config/org/`, `terraform/org/` or `policy/github/plan/org/`, an action the `org` jobs use, `terraform.yml`, `.terraform-version` | `org-plan` ([what plans `org`](../design/pipeline.md#one-run)) |

- **Reject** a plan nobody can explain. Nothing is applied; fix forward with a new pull request.
- **A run that was cancelled, rejected or failed** is caught up by the next run on `main`, which plans from the real state. A re-run of
  an old run is refused when a newer one exists.
- **A refusal by a plan gate, an expired plan, or a changed state:** that root and the roots after it apply nothing (a root before it
  may already have applied); the next run plans again ([checks](checks.md#plan-gates), [state and saved plans](state.md#saved-plans)).
- **A failed apply, a stuck lock, a damaged state:** [state and saved plans](state.md#when-something-goes-wrong).
- **What the Apps did:** filter the organisation audit log by `actor:<org>-github-as-code[bot]`, with the name of your elevated App.
