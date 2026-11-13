# Teams

Flows: [new team](../../operations/new-team.md),
[add a member to a team](../../operations/add-member-to-team.md).

A team is the only way a member reaches a repository. It is named for what its members do, `<domain>-<role>`
([`docs/design/conventions/naming.md`](../conventions/naming.md)), never for a person or a single repository.

## Target

- **Roles map to permissions.** The usual grant per role suffix: `-developers` and `-engineers` `push`, `-leads` and
  `-maintainers` `maintain`, `-qa`, `-release` and `-readonly` `pull`, `-approvers` and `-reviewers` `pull` (they approve through
  CODEOWNERS and rulesets). This is a starting point: the roles are in `policy/data/naming.yaml`, and the grants in each repository's file.
- **Closed teams, no nesting.** A child team inherits its parent's access, which makes a grant hard to read from one file.
- **A team has members.** The policy (`team-has-members`) and the provider both need at least one.
- **Maintainers are a point of contact.** In GitHub's pages a maintainer can add or remove members, but team membership is
  authoritative here, so such a change is reverted on the next apply. Membership changes are pull requests.

## Add, change, remove

| Change | Pull request | Checked by |
| --- | --- | --- |
| New team | `config/teams/<slug>.yaml` and at least one member file naming it | naming policy, `team-has-members` |
| New member | a line in the member's file | `member-joins-known-teams` |
| Rename | not supported in place: create the new team, move members and grants, delete the old one | - |
| Remove a team | first move every repository grant and member away, then delete the file | `repository-grants-known-teams` fails while a repository still grants it |

Deleting a team deletes its grants on every repository at once. The policy blocks that while any repository file still names the
team, so the plan of a removal shows only the team going.
