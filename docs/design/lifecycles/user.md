# User lifecycle

The rules behind each step are in the [permissions model](../permissions-model/README.md); the pull
request to open is in [operations](../../operations/README.md).

A user is a member of the organisation: an employee, or a contractor who works inside a team. Everything about them is one file,
`config/members/<login>.yaml`, applied by the `identity` root with two resources: `github_membership` (in the organisation, and the
role) and `github_team_members` (one per team, authoritative). It lists no repository: grants are in the repository files ([roots](../roots.md)). For someone outside the organisation, see the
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
| Requested | nothing | `+ github_membership` (the teams follow once the person is active) |
| Invited | an invitation to the organisation (by login, to the account's email); no team yet | the teams are not planned until the person accepts: `identity` gives teams and roles to active members only |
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
  participant Pipe as Pipeline (the elevated App)
  participant GH as GitHub
  actor P as New user

  Req->>PR: adds members/<login>.yaml (and a team file if the team is new)
  PR->>PR: schema, policy, plan: + membership, ~ teams
  Dev->>PR: reviews the file and the plan, merges
  Pipe->>Pipe: plans identity on main, waits on identity-apply
  Dev->>Pipe: approves (not the author)
  Pipe->>GH: set organisation membership (role)
  GH-->>P: invitation
  P->>GH: accepts within 7 days
  Pipe->>GH: the next approved run adds the person to each team
  GH-->>P: member, in their teams
```

- The provider invites by login only. The file's `email` is for people and the policy, not for GitHub. The file's `id` is the check
  that the login is still the same account ([members](../permissions-model/members.md#identity)).
- `role: admin` makes an Owner; the same pull request adds the login to `policy/data/owners.yaml`
  ([Owners](../permissions-model/org-owners.md)).
- A team that does not exist is added in the same pull request; it needs this member to exist (`team-has-members`).

## While a member

| Change | Edit | Plan |
| --- | --- | --- |
| Join or leave a team | a line under `teams:` | that team `~` only |
| Become a team's lead | the login under `leads:` in `config/teams/<slug>.yaml` | nothing (a lead is a member in GitHub) |
| Become or stop being an Owner | `role:` and `policy/data/owners.yaml` | `~ github_membership` in place |
| Contractor end date | `ends:` | nothing: [dates](../permissions-model/dates.md) |

A change made in GitHub's pages (an Owner adding someone to a team by hand) is reverted by the next apply.

## Leaving

Leaving lasts from the pull request that deletes the file until its apply. The steps are in
[offboard a member](../../operations/remove-from-team-and-offboarding.md#offboard-a-member); the rules, the
[emergency path](../permissions-model/offboarding.md#emergency-path) and what else to revoke are in
[offboarding](../permissions-model/offboarding.md).

## Becoming an external collaborator

Someone who leaves but keeps working on a few repositories for a vendor: first the pull request that deletes the member file,
applied; then a second one that adds `config/externals/<login>.yaml` and the `users:` lines. Not one pull request: a member and
an external file for one login are refused (`external-is-not-a-member`), and the membership must be gone first.
