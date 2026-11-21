# External collaborators

Flow: [new external collaborator](../../operations/new-external-collaborator.md).

An external is a GitHub account that is not a member of the organisation and has a direct grant on named repositories: a vendor,
an agency, an auditor, a short contract. GitHub teams hold members only, so an external cannot be in a team; this is the one
case of a direct user grant.

Two files carry it. The external's own file, `config/externals/<login>.yaml`, says who they are and who answers for them: `id`,
`company`, `reason`, `owner` (a member), `review_due`, and `exception` for `maintain`. The grants are in each repository's file, under
`users:`, so one file answers who reaches a repository ([roots](../roots.md)).

## Who is external, not a member

External when the person works for another company on named repositories, for weeks or a few months, or when they should never
see the organisation's other repositories and teams. Member (`type: contractor`, with `ends`) when they work inside a team as one
of its people for months. An external who would need more than a handful of repositories should be a member.

## Rules

| Rule | Enforced by |
| --- | --- |
| `reason`, `owner` (a member) and `review_due` are required; the owner is a member | `external-has-reason-owner-and-review`, `external-owner-is-a-member` |
| Never `admin` | `external-is-not-admin` |
| At most `push`; `maintain` needs a reason in the file (`exception`) | `external-maintain-needs-an-exception` |
| `review_due` is a real date, at most 12 months ahead ([dates](dates.md)) | `review-date-is-a-date`, `external-review-is-within-limit`, `limits-are-set` |
| Every login in a repository's `users:` is the exact name of a member or external file | `repository-user-is-known` |
| An external that no repository grants is a stale identity | `external-has-a-grant` (warns) |
| A member is never also an external | `external-is-not-a-member` |
| The owner answers for the access: they confirm it at each review, and on leaving hand it over in the same pull request | review, `external-owner-is-a-member`, `external-owner-has-ended` (warns) |

On a private repository an outside collaborator takes a paid seat. What the pull request and GitHub do, including the
per-repository invitations: [external collaborator lifecycle](../lifecycles/external-collaborator.md).

## Review and ending

`review_due` only reminds ([dates](dates.md)): the grant stays until a person removes it. The owner reviews the access when the date
comes: renew by moving `review_due` with the reason still true, or end it by removing the person's lines from `users:` in each
repository and their file (offboarding: [an external leaves](offboarding.md#an-external-leaves)). A different piece of work gets its own reason.
