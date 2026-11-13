# External collaborator lifecycle

The rules behind each step are in [externals](../permissions-model/externals.md); the pull request to
open is in [`../operations/`](../../operations/README.md).

An external collaborator is a GitHub account that is not a member: a vendor, an agency, an auditor. GitHub teams hold members
only, so an external gets a direct grant on named repositories. Everything about them is one file,
`config/externals/<login>.yaml`: `reason`, `owner` (a member), `expires`, and `repos:`. `terraform/access` turns it into a `user`
entry in each named repository's `github_repository_collaborators`, which is authoritative.

## States

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Requested: pull request adds the external file
  Requested --> Invited: merged, approved, applied
  Invited --> Collaborator: accepts within 7 days
  Invited --> Lapsed: 7 days pass
  Lapsed --> Invited: next apply invites again
  Collaborator --> Collaborator: repository added or removed, expires renewed
  Collaborator --> Expiring: 14 days before expires
  Expiring --> Collaborator: expires renewed
  Expiring --> Expired: the date passes
  Expired --> [*]: grant dropped, file deleted
  Collaborator --> [*]: pull request deletes the file
```

| State | In GitHub | In the next plan |
| --- | --- | --- |
| Requested | nothing | each named repository `~ github_repository_collaborators`, gaining one user |
| Invited | one invitation per repository | no change: the provider reads pending invitations with the collaborators |
| Lapsed | nothing: the invitations expired | the user added again |
| Collaborator | an outside collaborator on exactly those repositories (a paid seat on a private one) | no change |
| Expiring | as Collaborator | no change; the policy warns the owner |
| Expired | see below | see below |

## Joining

```mermaid
sequenceDiagram
  autonumber
  actor Own as Owner (a member)
  participant PR as Pull request and CI
  actor Dev as platform team
  participant Pipe as Pipeline (the App)
  participant GH as GitHub
  actor X as External

  Own->>PR: adds externals/<login>.yaml: reason, owner, expires, repos
  PR->>PR: schema, policy (owner is a member, not admin, not expired), plan
  Dev->>PR: reads the reason, owner and date in the file, then the plan, merges
  Pipe->>Pipe: plans again on main, waits on the apply environment
  Dev->>Pipe: approves (not the author)
  loop each repository in repos:
    Pipe->>GH: add collaborator with the permission
    GH-->>X: repository invitation
  end
  X->>GH: accepts each within 7 days
```

The plan shows only the repositories gaining a user. The reason, owner and date are not in it: the reviewer reads them in the file.

## Expiry

| | What happens |
| --- | --- |
| 14 days before the date | the policy warns; the daily run lists it in one issue, for the owner to renew or let go |
| After the date | `terraform/access` leaves the user out of the plan, so the next approved apply ends the access; the policy warns until the file is deleted |
| Renewal | edit `expires`, at most `max_expiry_months` ahead ([`policy/data/limits.yaml`](../../../policy/data/limits.yaml)), approved with the owner in the pull request |

The rules are in [external collaborators](../permissions-model/externals.md).

## Ending early, or when the owner leaves

Deleting the file removes the user from every repository it named, and cancels a pending invitation. When the owner leaves the
organisation, the same pull request that removes them names a new owner (`external-owner-is-a-member` fails otherwise), who
confirms the access is still needed.

## Becoming a member

One pull request deletes the external file and adds `config/members/<login>.yaml` with teams that grant the same repositories
(`external-is-not-a-member` refuses both at once). On apply the direct grants go and the organisation invitation is sent, so the
person has no access between the apply and accepting the invitation. Plan it for a quiet moment.
