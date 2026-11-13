# User lifecycle

The rules behind each step are in the [permissions model](../permissions-model/README.md); the pull
request to open is in [`../operations/`](../../operations/README.md).

A user is a member of the organisation: an employee, or a contractor who works inside a team. Everything about them is one file,
`config/members/<login>.yaml`, applied by `terraform/access` with two resources: `github_membership` (in the organisation, and the
role) and `github_team_members` (one per team, authoritative). For someone outside the organisation, see the
[external collaborator lifecycle](external-collaborator.md).

## States

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Requested: pull request adds the member file
  Requested --> Invited: merged, approved, applied
  Invited --> Member: accepts within 7 days
  Invited --> Lapsed: 7 days pass
  Lapsed --> Invited: next apply invites again
  Lapsed --> [*]: file deleted
  Member --> Member: teams or role edited
  Member --> Leaving: pull request deletes the file
  Leaving --> [*]: applied, out of the organisation
```

| State | In GitHub | In the next plan |
| --- | --- | --- |
| Requested | nothing | `+ github_membership`, each named team `~ github_team_members` |
| Invited | an invitation to the organisation (by login, to the account's email); team memberships pending | probably the teams again, until the person accepts (to confirm on the first real onboarding) |
| Lapsed | nothing: the invitation expired | `+ github_membership` again |
| Member | a member with a role, in their teams, reaching the repositories those teams are granted | no change |
| Leaving | as Member until the apply | each team `~` losing the person, `- github_membership` |

## Joining

```mermaid
sequenceDiagram
  autonumber
  actor Req as Requester
  participant PR as Pull request and CI
  actor Dev as platform team
  participant Pipe as Pipeline (the App)
  participant GH as GitHub
  actor P as New user

  Req->>PR: adds members/<login>.yaml (and a team file if the team is new)
  PR->>PR: schema, policy, plan: + membership, ~ teams
  Dev->>PR: reviews the file and the plan, merges
  Pipe->>Pipe: plans again on main, waits on the apply environment
  Dev->>Pipe: approves (not the author)
  Pipe->>GH: set organisation membership (role)
  GH-->>P: invitation
  Pipe->>GH: add to each team (pending until accepted)
  P->>GH: accepts within 7 days
  GH-->>P: member, in their teams
```

- The provider invites by login only. The file's `email` is for people and the policy, not for GitHub.
- `role: admin` makes an Owner; the same pull request adds the login to `policy/data/owners.yaml`
  ([Owners](../permissions-model/org-owners.md)).
- A team that does not exist is added in the same pull request; it needs this member to exist (`team-has-members`).

## While a member

| Change | Edit | Plan |
| --- | --- | --- |
| Join or leave a team | a line under `teams:` | that team `~` only |
| Become a team maintainer | `member` to `maintainer` on that line | that team `~` |
| Become or stop being an Owner | `role:` and `policy/data/owners.yaml` | `~ github_membership` in place |
| Contractor end date | `ends:` | nothing; the policy warns 14 days before and fails after |

A change made in GitHub's pages (a maintainer adding someone to a team) is reverted by the next apply.

## Leaving

One pull request deletes the file, gives any external the person owns a new `owner`, and removes the login from `owners.yaml` if
they were an Owner. On apply the provider removes the organisation membership, which ends every team membership and every
repository grant at once. Details, the emergency path and what else to revoke: [offboarding](../permissions-model/offboarding.md).

If an Owner removes the person by hand first, the file must go the same day: while it exists, the next apply invites them back.

## Becoming an external collaborator

Someone who leaves but keeps working on a few repositories for a vendor: first the pull request that deletes the member file,
applied; then a second one that adds `config/externals/<login>.yaml`. Not one pull request: in one apply the order of the
removal and the new grants is not fixed, so the result is not predictable.
