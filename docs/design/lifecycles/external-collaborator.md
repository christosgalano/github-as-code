# External collaborator lifecycle

The rules behind each step are in [externals](../permissions-model/externals.md); the pull request to
open is in [operations](../../operations/README.md).

An external collaborator is a GitHub account that is not a member: a vendor, an agency, an auditor. GitHub teams hold members
only, so an external gets a direct grant on named repositories. Two kinds of file carry it: `config/externals/<login>.yaml` says who
they are (`id`, `reason`, `owner`, `review_due`), and each repository file they reach lists them under `users:`. The `repos` root turns
each `users:` entry into a `user` in that repository's `github_repository_collaborators`, which is authoritative.

## States

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Requested: pull request adds the external file and users lines
  Requested --> Invited: merged, approved, applied
  Invited --> Collaborator: accepts within 7 days
  Invited --> Lapsed: 7 days pass
  Lapsed --> Invited: next apply invites again
  Collaborator --> Collaborator: repository added or removed, review_due moved
  Collaborator --> [*]: pull request removes the lines and the file
```

| State | In GitHub | In the next plan |
| --- | --- | --- |
| Requested | nothing | each named repository `~ github_repository_collaborators`, gaining one user |
| Invited | one invitation per repository | no change: the provider reads pending invitations with the collaborators |
| Lapsed | nothing: the invitations expired | the user added again |
| Collaborator | an outside collaborator on exactly those repositories (a paid seat on a private one) | no change, even after `review_due` ([dates](../permissions-model/dates.md)) |

## Joining

```mermaid
sequenceDiagram
  autonumber
  actor Own as Owner (a member)
  participant PR as Pull request and CI
  actor Dev as platform team
  participant Pipe as Pipeline (the elevated App)
  participant GH as GitHub
  actor X as External

  Own->>PR: adds externals/<login>.yaml (id, reason, owner, review_due) and users: <login> in each repository
  PR->>PR: schema, policy (owner is a member, not admin, a real date, key spelled as the file), read-only plan
  Dev->>PR: reads the reason, owner and date in the file, then the plan, merges
  Pipe->>Pipe: plans repos on main, waits on repos-apply
  Dev->>Pipe: approves (not the author)
  loop each repository with the user
    Pipe->>GH: add collaborator with the permission
    GH-->>X: repository invitation
  end
  X->>GH: accepts each within 7 days
```

The plan shows only the repositories gaining a user. The reason, owner and date are not in it: the reviewer reads them in the file.
The `id` is looked up before the pull request (`gh api users/<login>`), so a plan fails if the login is later released and taken by
someone else ([roots](../roots.md#identity)).

## Review and ending

`review_due` reminds, it does not end anything ([dates](../permissions-model/dates.md)). When it comes, the owner decides:

| Decision | Pull request |
| --- | --- |
| Keep | move `review_due`, at most 12 months ahead, with the reason still true and the owner's agreement |
| End, or the owner leaves | remove the person from `users:` in every repository and delete their file; the removal cancels a pending invitation. When the owner leaves the organisation, the same pull request names a new owner, who confirms the access is still needed |

Moving a date regrants nothing, so renewal after access was removed does not bring it back.

## Becoming a member

One pull request deletes the external file and the `users:` lines and adds `config/members/<login>.yaml` with teams that grant the
same repositories (`external-is-not-a-member` refuses both at once). The direct grants go and the organisation invitation is sent, so
the person has no access between the apply and accepting the invitation, and no team until then. Plan it for a quiet moment.
