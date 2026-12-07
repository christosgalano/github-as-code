# Team changes

A group needs a team, an existing person joins another team, or a team goes. The teams' rules: [teams](../design/permissions-model/teams.md).
Each flow ends with the same step: merge, then approve the apply ([the same path](README.md#the-same-path)).

## New team

A team is never created empty, so its first member comes with it.

1. A pull request adds `config/teams/<slug>.yaml`, copied from `config/templates/team.yaml` with its `leads:` (a member of the team),
   and names the team under `teams:` in at least one member's file.
2. The plan shows the team created and its members; nothing existing changes. A member who has not yet accepted their invitation
   joins on the first run after they do ([roots](../design/roots.md#identity)).
3. Access to repositories is a separate change ([team access](team-access-to-repository.md)).

The slug is `<domain>-<role>` and equals the file name; the role is one of the `team_roles` in `policy/data/naming.yaml`
([naming](../design/conventions/naming.md#teams)). A team file never lists members: members name their teams in their own files.

With `membership: identity-provider` the team names its group (`idp_group:`) instead, and has no member to bring: its members are
the group's ([members](../design/permissions-model/members.md#enterprise-managed-users)). Joining and leaving a team then happen
in the identity provider.

## Add a member to a team

An existing person joins another team. The change is in the person's file, never in the team's. The team's whole reach comes with
it, so choose the team first as in [access requests](access-request.md#before-choosing).

1. A pull request adds `<team>: member` under `teams:` in `config/members/<login>.yaml`. The team's lead (`leads:` in
   `config/teams/<team>.yaml`) confirms it. `maintainer` is for Owners only, and an Owner always joins as `maintainer`.
2. The plan shows one team gaining one member; the organisation membership is unchanged.

To take someone out of a team: [remove from a team](remove-from-team-and-offboarding.md#remove-from-a-team).

## Remove a team

Deleting a team deletes its grants on every repository at once, and `identity` applies before `repos`. So the team leaves in
stages, each merged and applied before the next:

1. Replace the team wherever it is a repository's owner team (`team:`) or an environment reviewer. As an owner team, follow the
   [owner handoff](team-access-to-repository.md): the new team's grant first, then the CODEOWNERS change in the repository, and the old
   team's grant stays until that is merged. Merge and apply, and check that the `repos` apply ran: a rejected or cancelled apply leaves
   GitHub with the old team, and the change check in step 3 sees only the merge.
   `gh api repos/acme/<repo>/environments/<env> --jq '.protection_rules'` names the reviewer teams live.
2. Move every remaining repository grant and member away, so no file names the team (`repository-grants-known-teams` fails until
   then). This may share a pull request with step 1 only where the team is neither an owner team nor a reviewer.
3. Delete `config/teams/<slug>.yaml`. The change check `staged-team-removal` refuses this while `main` still has the team as an owner
   team or a reviewer, because deleting it in the same pull request would leave that environment or owner review unprotected until
   `repos` applies ([checks](checks.md#change-checks)).

The plan of the last pull request shows only the team going. A team's last member cannot be removed while the team stays
([limits](known-limitations.md#sole-member-team)); a rename is not supported in place, so create the new team, move members and
grants, and delete the old one ([limits](known-limitations.md#team-rename-and-nesting)).
