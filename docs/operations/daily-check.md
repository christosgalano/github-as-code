# The daily check

A pull request checks the files once, on the day it is opened. Time can break them afterwards: a review date passes, or the policy
changes under files nobody touched. So every day `.github/workflows/daily-check.yml` runs the policy over all of `config/` and checks
the dates, and **one issue**, labelled `daily-check`, is kept up to date with the latest status. It is read-only: nothing is applied,
committed or opened as a pull request, and no secret is read. Why it is shaped this way: [pipeline](../design/pipeline.md#hygiene).

## What it reports

- **The policy** over all of `config/` ([checks](checks.md)).
- **Dates**: each `review_due`, `ends` and `exception_ends` within the warning window (`warn_days` in `policy/data/limits.yaml`) or
  past, including App exceptions. The report lists dates with days left and puts overdue items first. They stay listed every day until settled
  ([dates](../design/permissions-model/dates.md)).

## The issue

| The run finds | The issue |
| --- | --- |
| The policy fails | "Daily check: the policy fails", with each failing rule. The run is red |
| A date due or past | "Daily check: access reviews or end dates are due", the passed dates first. The run is green |
| Neither | An open issue is closed with a comment |

There is never more than one open. Do not edit its body (the next run rewrites it) or remove its label (the check finds it by it; the
first run creates the label).

## What to do

| Finding | Do |
| --- | --- |
| The policy fails | fix the file in a pull request ([checks](checks.md)); never `legacy.yaml` or `ignores.yaml` |
| A date is past | the owner named in the file decides: renew (move the date, the reason still true) or let go ([external](new-external-collaborator.md), [offboarding](remove-from-team-and-offboarding.md), lower the exception). A date that is only near is the same choice, made early |

Merge. The next run closes the issue; to see it sooner, **Run workflow** on the Actions tab.

A passed date does not turn the run red, so unrelated pull requests are never blocked. It is also not a deadline: it does not end the
access, so access that must stop on a day is removed on that day
([offboarding](../design/permissions-model/offboarding.md#emergency-path)).

## How it runs

- Jobs. `check` has `contents: read` only and holds no App token. Only the `issue` job has `issues: write`, with the workflow's own
  token, and runs `scripts/daily-issue.sh`.
- A scheduled workflow runs the default branch: a change to it takes effect once merged. A schedule is paused by GitHub after sixty
  days without repository activity; **Run workflow** starts it again. With issues disabled, the report goes to the job summary only,
  with a warning.
- Tests: `scripts/tests/daily-check-test.sh`, against a stub `gh`.
