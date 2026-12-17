# The hygiene report

A pull request checks the files once, on the day it is opened. Time and hands in GitHub's pages can break them afterwards: a
review date passes, the policy changes under files nobody touched, someone grants access by hand, a repository goes quiet. So every
day `.github/workflows/daily-check.yml` writes the organisation's hygiene report, and **one issue**, labelled `daily-check`, is kept
up to date with it. It is read-only: nothing is applied, committed or opened as a pull request, and no secret is read. Why it is
shaped this way: [pipeline](../design/pipeline.md#hygiene).

## How to read it

The issue starts with a verdict and why, then a count of what was checked, of the findings and of the sections that could not be
read, then a note that the report is read-only, with a link to the run:

| Verdict | When |
| --- | --- |
| **Failed** | the policy fails, a Terraform root has drift, the repository list of the live checks could not be read (most live sections rest on it), or a check could not run at all (its section says "Could not run" and why). The run is red |
| **Needs a look** | any other finding, including changes whose apply waits for approval, or a section the token could not read (it says "Not read" and why). The run stays green |
| **Passed** | every check ran and found nothing. An open issue closes with a comment |

Two sections are partly or wholly **for information**: they list what a person decided on purpose, which would otherwise keep the
issue open for good. Their lists come under "For information, not counted as findings", are counted apart in the headline, and
never change the verdict:

- **Stale repositories**: every repository listed is for information; a repository can stay quiet on purpose.
- **Environments that allow self-review**: one whose name looks like production is a finding; the others are a decision in the
  file, listed for information.

Each section starts with one sentence of what it compares, then `None.` or `All match.`, a list of findings, or the reason it was
not read. A section that was not read is counted as unreadable and never as clean. Sections are ordered by severity: what fails
the report first, then what needs a look, then what is clean; within each group the order is the one below. A long list folds
into a "more" toggle, a very long one is cut with a count, and a report too long for an issue keeps the heading of each section
that does not fit. Every live finding is in the `hygiene` artifact (`hygiene.json`) of the drift run.

There is never more than one issue open. Do not edit its body (the next run rewrites it) or remove its label (the check finds it by
it; the first run creates the label).

## The sections

From the files, every day:

| Section | Finding | Do |
| --- | --- | --- |
| Policy | a failing rule ([checks](checks.md)) | fix the file in a pull request; never `legacy.yaml` or `ignores.yaml` |
| Access reviews and end dates | a `review_due`, `ends` or `exception_ends`, App exceptions included, within `warn_days` (`policy/data/limits.yaml`) or past; overdue first ([dates](../design/permissions-model/dates.md)) | the owner named in the file renews (moves the date, the reason still true) or lets go ([external](new-external-collaborator.md), [offboarding](remove-from-team-and-offboarding.md), lower the exception) |

With [live drift](#live-drift) on, from the drift job of the night before:

| Section | Finding | Do |
| --- | --- | --- |
| Terraform drift | a root whose read-only plan has changes: GitHub differs from the files. A root not planned at night says so | read the plan in the linked run; find who changed it (the audit log), then restore it in GitHub or record it in a pull request |
| Branch rules | a default branch whose rules changed since the run before | the same: restore the rule, or record the change |
| Repositories with no file | a repository that is not archived and has no file in `config/repos/` | bring it into the files ([new repository](new-repository.md), [sync](sync-from-live.md)), or archive it |
| Repositories with no owner team | its `owner_team` property is unset on GitHub (only when `config/org/properties/owner_team.yaml` defines it) | set `properties.owner_team` in its file; with a file that already says it, the `repos` apply sets it |
| Direct collaborators | a person with a direct grant on a repository that has a file, whom its `users:` does not name. The role is not compared: GitHub reports a person's highest role from all their grants, teams and the base role included | access goes through teams: move the person to a team ([access request](access-request.md)) and remove the grant, or record it with a reason |
| Outside collaborators with no file | an outside collaborator with no file in `config/externals/` | add the file with an owner and a `review_due` ([external](new-external-collaborator.md)), or remove the person |
| Team grants that differ from the files | a team on a repository that its `access:` does not name, or at another permission (a custom role by its name), or a grant in the file that GitHub does not have; teams in `config/ignored-teams/` and enterprise teams (managed at the enterprise) are left out | as for drift: restore GitHub, or record the grant in a pull request ([team access](team-access-to-repository.md)) |
| Secret scanning and push protection | a repository with a file whose secret scanning or push protection is off on GitHub while its file leaves it on (the default). Only where GitHub offers them: public repositories, and all of them with `secret_protection: true` in `config/org/organization.yaml` | an admin of the repository, or an Owner, turns it on in **Settings**, **Advanced Security**; or set it `false` under `settings:` in the file with the reason in the pull request ([secret scanning](../design/permissions-model/org-baseline.md#secret-scanning)) |
| Members in no team | a member file that names no team (with `membership: files`, and not with `team_sync: true`, where a team's members are not in the files) | add the member to a team, or offboard them |
| Owners | an Owner on GitHub not in `policy/data/owners.yaml`, or a login listed there that is not an Owner | add the login in a pull request with the member file's `role: admin`, or remove the Owner role in GitHub |
| Environments that allow self-review | an environment with `allow_self_review: true` whose name looks like production (`naming.production_environments` in `policy/data/naming.yaml`); the others are listed for information | never on production: remove the line. For the others, nothing to do unless the decision changed |
| Stale repositories | for information: a repository that is not archived and has had no push in `STALE_REPOS_DAYS` days (default 180), oldest first, with its owner team from the files | see [below](#stale-repositories) |

Merge the fix. The next run updates the issue, or closes it; to see it sooner, **Run workflow** on the Actions tab (it reads the
last night's live checks; run `terraform` with the drift input first for fresh ones).

A passed date does not turn the run red, so unrelated pull requests are never blocked. It is also not a deadline: it does not end the
access, so access that must stop on a day is removed on that day
([offboarding](../design/permissions-model/offboarding.md#emergency-path)).

### Not read and could not run

| The section says | Likely cause | Do |
| --- | --- | --- |
| Not read: GitHub answered `HTTP 403` to a call | the read-only App does not hold the permission the call needs ([what it holds](pipeline.md)) | give the App the permission the table lists, or accept the gap; it stays "Not read" until then |
| Not read: GitHub answered an empty list, or fewer repositories than the organisation's public ones | the App is not installed on all repositories, or the token cannot see them. This fails the report: most live sections rest on the list | install the read-only App on all repositories ([pipeline](pipeline.md)) |
| Not read: rate limited | the App's installation ran out of calls; every later call is skipped | wait for the next night; if it repeats, see the cost [below](#how-it-runs) |
| Not read: out of time | the live checks read for at most eight minutes and stopped | the same; a GitHub that is slow that night catches up the next |
| Not read: the repository list sent no `security_and_analysis` | GitHub shows a repository's security settings only to a token that administers it, and the read-only App's token was not given them | accept the gap, or read them by hand as an Owner (`gh api orgs/<org>/repos --jq '.[].security_and_analysis'`) |
| Not read: another answer, or a count of reads | GitHub failed (a failure other than a 4xx is tried once more), or a repository went away during the run | wait for the next night |
| Could not run: the nightly drift check, or the live checks, did not report | the drift job did not run, failed before its report, or the live checks stopped | open the last scheduled `terraform` run; its warning says why |
| Could not run: a plan did not finish | the plan job of that root failed | read that job's log in the run |
| Terraform drift: changes pending approval | in reviewed mode, a run on `main` waits for approval on `<root>-apply`; the plan shows what it will apply (and any drift on top of it, which cannot be told apart until it is settled) | approve or reject the waiting run |

### Stale repositories

For each repository, ask its owner team (the lead in `config/teams/<team>.yaml`) whether to archive it. When nobody claims the
repository, ask the platform team's channel with a date, and archive what nobody claims by then.

- **Archive it:** follow [archive a repository](archive-a-repository.md). Archived repositories stay readable and can be
  unarchived.
- **It stays:** nothing to do. A repository that stays quiet on purpose, such as an exercise, keeps showing in the list, for
  information only: it never keeps the issue open.

Who made the last commit, and whether that person is still a member, needs repository Contents read, which the read-only App does
not hold ([what it holds](../design/permissions-model/apps-and-tokens.md#what-it-may-do)). An Owner who needs them runs
`scripts/stale-repos.sh <org> <days>` with their own `gh` sign-in; it only reads.

## How it runs

- The `check` job reads the files and the drift job's artifacts with the workflow's token, and writes the report with
  `scripts/daily-check.sh` and `scripts/hygiene-render.py`. The `issue` job has `issues: write` and calls `scripts/daily-issue.sh`.
- The live sections are read at night by the drift job of `terraform.yml` with the read-only App (`scripts/hygiene-live.py`,
  artifact `hygiene`; [pipeline](../design/pipeline.md#hygiene)). A section the org does not use (no `owner_team` property,
  membership from an identity provider) is left out.
- Cost: about three calls per repository (its properties, its direct collaborators, its teams), plus a page of the repository
  list, the outside collaborators and the Owners each, eight calls at a time, on the read-only App's installation rate limit
  (at least 5,000 calls an hour, shared with the branch rules the same job reads, about one call per repository). The live checks
  read for at most eight minutes, and each call waits at most a minute; a rate limit or the end of that time leaves the sections
  still to read "Not read", so the job never times out on them.
- When it runs: when a scheduled or manual run of `terraform.yml` on `main` completes, with live drift on, so a drift run that
  starts late or runs long is still read the same morning; and every day at 06:17 UTC in any case. The reports are those of the
  newest scheduled or manual run within 26 hours, so the fallback reads the night before's when tonight's is not done; a pull
  request's run never counts. None within 26 hours: "Could not run".
- A scheduled workflow, and one started by another workflow, run the default branch: a change to it takes effect once merged. A
  schedule is paused by GitHub after sixty days without repository activity; **Run workflow** starts it again. With issues
  disabled, the report goes to the job summary only, with a warning.
- Tests: `scripts/tests/daily-check-test.sh` and `scripts/tests/hygiene-live-test.sh`, against a stub `gh`.

## Live drift

Set the repository variable `TF_DRIFT_ENABLED=true` once the plan environments work. The Terraform workflow runs drift at
04:47 UTC, and the daily check reads its reports as soon as that run completes ([how it runs](#how-it-runs)). Use **Run workflow** on `terraform` and
choose **Run a read-only drift check** to run it immediately.

The first run establishes a branch rules baseline. Later runs compare the rules actually applied to each repository's default
branch and show any proposed changes from the read-only plans. If the report shows drift, inspect the linked run and its plan.
Use the audit log to determine whether to restore the live setting or record an intentional change in a pull request. A missing
report (none within 26 hours) fails the hygiene report until a successful one is available.
