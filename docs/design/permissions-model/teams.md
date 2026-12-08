# Teams

Flows: [team changes](../../operations/team-changes.md).

A team is the only way a member reaches a repository. It is named for what its members do, `<domain>-<role>`
([`docs/design/conventions/naming.md`](../conventions/naming.md)), never for a person. The domain is usually a group of
products (`web-frontend`); a product team (`checkout-developers`) is for a narrow audience that no domain team fits, and covers
the product's repositories ([access requests](../../operations/access-request.md#product-teams)).

Joining a team gives everything it reaches: every repository it is granted, and every repository an organisation role it holds covers. So a request for one repository is decided by what the team reaches, not by
whether it grants that repository ([access requests](../../operations/access-request.md)).

## Target

- **Roles map to permissions.** The usual grant per role suffix: `-developers` and `-engineers` `push`, `-leads` and
  `-maintainers` `maintain`, `-qa`, `-release` and `-readonly` `pull`, `-approvers` and `-reviewers` `pull` (they approve through
  CODEOWNERS and rulesets). This is a starting point: the roles are in `policy/data/naming.yaml`, and the grants in each repository's file.
- **Closed teams, no nesting.** A child team inherits its parent's access, which makes a grant hard to read from one file.
- **A team has members.** The policy (`team-has-members`) and the provider both need at least one. With membership from the
  identity provider ([members](members.md#enterprise-managed-users)) a team names an `idp_group` instead, and the group fills it
  (`idp-group-needs-identity-provider` refuses the field when the member files are the membership). With team synchronization
  ([members](members.md#team-synchronization)) a team can name `team_sync_groups` instead, and GitHub fills it from them.
- **Every team names its lead** in `leads:` in its team file. The lead confirms who joins the team and what it is granted
  ([who confirms a request](README.md#who-confirms-a-request)), and is one of its members (`team-lead-is-a-member`). The lead is
  ours, not a GitHub role: in GitHub the lead is a member like the others. A team filled from identity provider groups has no
  member files, so its lead is a member of the organisation, a member file.
- **Owners hold the GitHub maintainer role by default.** A maintainer can add and remove members and drop
  the team's repositories in GitHub's pages, outside a pull request. Membership changes only through this repository, so only an
  Owner can hold the role when their file says `role: admin`. An Owner can also approve an exception for one login on one team
  in `policy/data/maintainers.yaml` (`team-maintainer-is-an-owner`). GitHub needs no maintainer: a team
  with members only works. GitHub stores an Owner as maintainer of every team they join, so an Owner's file says `maintainer` for
  each of their teams (`team-owner-is-maintainer`); `member` would show as a change on every plan.

## Add, change, remove

| Change | Pull request | Checked by |
| --- | --- | --- |
| New team | `config/teams/<slug>.yaml` with its `leads:`, and at least one member file naming it | naming policy, `team-has-members`, `team-lead-is-a-member` |
| New member | a line in the member's file | `member-joins-known-teams` |
| Synchronized team (`team_sync: true`) | `team_sync_groups` in the team file, and no member file names the team; its groups change in GitHub first ([team changes](../../operations/team-changes.md#change-a-teams-groups)) | `team-sync-needs-team-sync`, `synced-team-takes-no-member-files`, `group-change-alone` and the identity plan gate |
| Rename | not supported in place: create the new team, move members and grants, delete the old one | - |
| Remove a team | first move every repository grant and member away, and replace it wherever it is an owner team or an environment reviewer; merge that; then delete the file | `repository-grants-known-teams` fails while a repository still grants it; `staged-team-removal` ([checks](../../operations/checks.md#change-checks)) |

Deleting a team deletes its grants on every repository at once. The policy blocks that while any repository file still names the
team, so the plan of a removal shows only the team going. The replacement goes in an earlier merged pull request because `identity`
applies before `repos`: deleting the team in the same pull request would leave its environment or owner review unprotected until
`repos` applies ([roots](../roots.md#order)).

## Optional role ceilings

Use `naming.team_role_ceilings` in `policy/data/naming.yaml` to bind selected team suffixes to a maximum repository grant. The map starts
empty. A typical map assigns `readonly` and `approvers` to 1 (pull), `triagers` to 2 (triage), `developers` to 3 (push) and `leads` to
4 (maintain). The ceiling applies to a custom role's base permission too. Admin grants follow the existing admin exception policy.
A ceiling of 0 for `managers` reserves those teams for organisation roles. With `restrict_environment_writers: true`, teams with
configured suffixes need a lead, maintainer or admin suffix to hold a custom role that can edit environments.
