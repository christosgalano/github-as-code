# External collaborators

Flows: [new external collaborator](../../operations/new-external-collaborator.md),
[external access to a repository](../../operations/external-access-to-repository.md).

An external is a GitHub account that is not a member of the organisation and has a direct grant on named repositories: a vendor,
an agency, an auditor, a short contract. GitHub teams hold members only, so an external cannot be in a team; this is the one
case of a direct user grant.

## Who is external, not a member

External when the person works for another company on named repositories, for weeks or a few months, or when they should never
see the organisation's other repositories and teams. Member (`type: contractor`, with `ends`) when they work inside a team as one
of its people for months. An external who would need more than a handful of repositories should be a member.

## Rules

| Rule | Enforced by |
| --- | --- |
| `reason`, `owner` (a member) and `expires` are required | schema, `external-has-reason-owner-and-expiry`, `external-owner-is-a-member` |
| Never `admin` | `external-is-not-admin` |
| At most `push`; `maintain` needs a reason in the file | policy |
| `expires` is a real date, at most `max_expiry_months` ahead (12, in [`policy/data/limits.yaml`](../../../policy/data/limits.yaml)); there is no access without an end date | `expiry-is-a-date`, `external-expiry-is-within-limit`, `limits-are-set` (judged on the day of the check, so a file that passed keeps passing) |
| Every repository named has a file | `external-names-known-repositories` |
| A member is never also an external | `external-is-not-a-member` |
| The owner answers for the access: they confirm it at renewal, and on leaving hand it over in the same pull request | review, `external-owner-is-a-member` |

On a private repository an outside collaborator takes a paid seat. What the pull request, Terraform and GitHub do, including the
per-repository invitations, is in the [external collaborator lifecycle](../lifecycles/external-collaborator.md).

## Ending

- **The grant ends on its date.** `terraform/access` leaves out an external whose `expires` has passed, so the next apply
  removes the access without anyone editing a file.
- **The policy warns, it does not block**: 14 days before the date (the owner renews or lets it go) and after it (delete the
  file). A pull request is never blocked by someone else's expiry.
- **A daily run** plans `terraform/access` and keeps one issue listing what expires soon and what has expired. The removal is
  applied behind the usual approval; the daily run does not apply.

Renewal is an edit of `expires`, with the reason still true, approved by the owner in the pull request. A different piece of work
gets its own reason.
