# Dates

Every date in `config/`, what it is for, and what it does not do. **A date never changes what the roots apply.** It tells people to
look again; the removal is a reviewed pull request ([offboarding](offboarding.md)). The warning window and the limit are in
[`policy/data/limits.yaml`](../../../policy/data/limits.yaml).

| Date | In | Means | Checked by |
| --- | --- | --- | --- |
| `review_due` | an external's file | The day their access is reviewed again, at most `max_review_months` (12) ahead. A real calendar day | `review-date-is-a-date`, `external-review-is-within-limit`; warns `external-review-is-due-soon`, `external-review-is-overdue` |
| `ends` | a contractor member's file | The last day of the engagement. Required with `type: contractor` | `member-contractor-has-an-end-date`, `member-end-is-a-date`; warns `member-ends-soon`, `member-has-ended` |
| `exception_ends` | a repository's file | The day an exception, such as a team's `admin`, is looked at again. Required with that `admin` | `repository-exception-end-is-a-date`; warns `repository-exception-ends-soon`, `repository-exception-has-ended` |
| `exception_ends` | an App's file | The day the owning team reviews an App exception. Required with `exception` | `app-exception-has-an-end`, `app-exception-end-is-a-date`. Warns when near or past. |

An external whose owner (a member) has ended is a warning too (`external-owner-has-ended`): someone else has to answer for the access.

## Rules

- **Nothing is removed by a date.** Terraform reads no date. A passed `review_due`, `ends` or `exception_ends` leaves every grant,
  membership and permission as it was, and an unrelated apply keeps it.
- **Renewing is an edit, and it regrants nothing.** Moving a date changes no grant, so it cannot restore access that was removed.
  A renewal needs the reason still true and the owner's agreement in the pull request.
- **A pull request is never blocked by someone else's date.** The policy warns; it does not fail.
- **Reminders start `warn_days` before** (14) and continue after the date. The [daily check](../../operations/daily-check.md) lists each
  one every day until it is settled, past ones first, so an overdue date stays in front of people.
- **Settling is a person's choice,** made by the owner named in the file: renew (move the date), or let go (remove the grants, or the
  member, or lower the exception). Access that must stop on the day is a removal made on the day.
- **A date is our model's, not GitHub's.** The provider has no expiry for a collaborator. The date describes a review, not a hard cutoff, and
  no page may say the access ends on it.
