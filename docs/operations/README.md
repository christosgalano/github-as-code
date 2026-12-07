# Operating the repository

How to make each change here. Every change is a pull request that adds or edits files under `config/`. Before opening it, run
`pre-commit run --all-files` and `scripts/check-config.sh`, and write its [change record](#every-change-explains-itself). Why the
organisation is set up this way: [`../design/`](../design/README.md).

## Make a change

| Page | For |
| --- | --- |
| [Someone asks for access to a repository](access-request.md) | pick the change: join a team, grant a team, or a product team |
| [New user](new-user.md) | someone joins the organisation |
| [Team changes](team-changes.md) | a group needs a team, an existing person joins one, a team goes |
| [Remove a member from a team, and offboarding](remove-from-team-and-offboarding.md) | someone leaves a team or the organisation |
| [New external collaborator](new-external-collaborator.md) | someone outside the organisation needs a repository, or gains or loses one |
| [New repository](new-repository.md) | a team needs a repository |
| [Give a team access to a repository](team-access-to-repository.md) | a team gains or loses a repository |
| [Rename a repository](rename-a-repository.md) | a repository gets a new name |
| [Archive a repository](archive-a-repository.md) | a repository is no longer used |
| [Release from state](release-from-state.md) | hand environments to a team, or clean the state of a repository that is gone |
| [Actions](actions.md) | allow or stop an action; let a repository run Actions |
| [Required checks](required-checks.md) | add repository-specific CI checks, adopt a ruleset, move a check to a group, or protect this repository |
| [Groups](groups.md) | a rule shared by a set of repositories: join or leave a group, add, change or retire one |
| [Dependabot](dependabot.md) | alerts and security updates per repository; the pins Dependabot keeps current |
| [Ignores, legacy names and exceptions](ignore-and-exceptions.md) | the policy blocks something that has to stay: how the lists work and when to add |

## Run the pipeline

| Page | For |
| --- | --- |
| [Review and approve a change](review-and-approve.md) | what to read in a plan, and the approvals after a merge |
| [Checks and what to do when one fails](checks.md) | a policy rule, a change check or a plan gate refuses something |
| [The daily check](daily-check.md) | triage the issue that lists failing policy, review dates and live drift |
| [Stale repositories](stale-repositories.md) | triage the weekly issue of repositories with no recent push |
| [Mirror the organisation into `config/`](sync-from-live.md) | write back what GitHub's pages changed |
| [State and saved plans](state.md) | where they live, a stuck lock, a damaged state |
| [Pipeline setup](pipeline.md) | set up once (state store, cloud sign-in, the two GitHub Apps, environments, variables), rotate, respond to a leaked key (an Owner and the platform team) |
| [Adopt the organisation](adopt-the-organisation.md) | bring an existing organisation under management: write its state into `config/`, then turn the pipeline on |
| [Known limitations](known-limitations.md) | what stays manual, and the step for each |

## The same path

1. A pull request adds or edits files. A file is named after the thing it declares and says what it joins, so adding something
   is adding a file: copy its template from [`config/templates/`](../../config/templates/).
2. CI checks the files and the change, and plans `identity` and `repos` as an App that can only read. A change to `config/org/`, or a
   repository turning Actions on or off, shows the files and the policy result: `org` plans after the merge
   ([pipeline](../design/pipeline.md#one-run)).
3. A reviewer reads the files, then the plan ([what to look for](review-and-approve.md#on-the-pull-request)).
4. **Merge and follow the run.** Affected roots run in the order `identity`, `repos`, `org`. In reviewed mode, approve each
   saved plan in its environment. [Review and approve](review-and-approve.md#after-the-merge).

Updating and removing are a person's edit. Automation only adds ([config](../../config/README.md#adding-and-changing)).

## Every change explains itself

A plan says what changes, not why. So every pull request's description carries a change record
([`.github/pull_request_template.md`](../../.github/pull_request_template.md)), and the reviewer holds the plan against it:

| Field | Says |
| --- | --- |
| Request | Who asked, for what, with a link (ticket, or a message from the owner team's lead) |
| Confirmed by | Who confirmed it, with a link, as [who confirms a request](../design/permissions-model/README.md#who-confirms-a-request) says for each kind of change |
| Effect | In plain words, each person or team that gains, loses or changes access: what, on which repositories, at which permission. Each new resource: a team, a repository, an invitation, a role |
| Rule | The page and case that decided it, such as [access requests](access-request.md) case 4. An exception names its reason and end date |
| Considered | When a simpler change was not taken, which and why, such as "not `web-readonly`: it reaches every web repository" |
| Review date | The date temporary access is reviewed again, and who reviews it; or "permanent". A date only reminds ([dates](../design/permissions-model/dates.md)) |

The rules do not bend for urgency or seniority:

- Granting has no fast path. Every grant is a reviewed pull request with a record. Only removal has one, the
  [emergency path](../design/permissions-model/offboarding.md#emergency-path).
- A plan line the record does not explain stops the change until the record or the files are fixed.
- Nobody approves their own grant, and nobody approves a change to their own access.
- The [permissions model's principles](../design/permissions-model/README.md#principles) hold in every case. When a request does not
  fit them, the answer is a different change, or a decision recorded in `docs/design/` first, never an exception added to pass the
  check.

## What runs it

- `.github/workflows/checks.yml` runs the static checks of every change; `.github/workflows/terraform.yml` plans and applies, as two
  GitHub Apps: one reads and plans, one applies after an approval ([pipeline](../design/pipeline.md), [pipeline setup](pipeline.md)).
- `.github/workflows/daily-check.yml` runs every day and keeps one issue up to date: the policy and the dates ([the daily check](daily-check.md)).
- `.github/workflows/stale-repos.yml` runs every Monday and keeps one issue of stale repositories up to date, from the report of the
  nightly drift job ([stale repositories](stale-repositories.md)).
- `.github/dependabot.yml` keeps the action and provider pins current ([Dependabot](dependabot.md)).

What a failing check means and the fix: [checks](checks.md). Run the same checks locally with the
[commands](checks.md#run-checks-locally). Each file's shape: [`config/README.md`](../../config/README.md).
