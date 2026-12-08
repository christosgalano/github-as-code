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

With `team_sync: true` a team can name its identity provider groups (`team_sync_groups:`) instead of members, each written as
GitHub returns it ([team synchronization](../design/permissions-model/members.md#team-synchronization)). No member file names the
team, and its lead has a member file. The plan shows the team and its link to the groups; GitHub then fills it with the groups'
people who are members of the organisation. An existing team moves to its groups the same way: one pull request adds
`team_sync_groups:` and removes the team from its member files. The apply removes the team's members, then links the groups, and
the team is empty until GitHub's next synchronization fills it.

## Change a team's groups

A team filled from identity provider groups keeps its link in GitHub (`team_sync_groups:`, or `idp_group:` under Enterprise
Managed Users). The groups of an existing team are never changed by a plan: the provider makes some changes by replacing the
link (it clears the team's groups, then sets the new ones), and GitHub removes everyone it no longer finds in the team's groups
before the new groups fill it again (under Enterprise Managed Users, from the organisation too). So an Owner changes or removes
them in GitHub first, where it is one step, and a pull request records what GitHub holds. The identity plan gate refuses a plan
that would still change, replace or remove a link while the team stays ([checks](checks.md#identity)).

With team synchronization (`team_sync_groups:`):

1. An Owner changes the link in GitHub, in the team's settings, or in one call that sends the whole new list, every group the
   team keeps included (`groups.json` holds `{"groups": [{"group_id": ..., "group_name": ..., "group_description": ...}]}`; an
   empty list removes the link):

   ```sh
   gh api -X PATCH 'orgs/acme/teams/<slug>/team-sync/group-mappings' --input groups.json
   ```

2. A pull request records what GitHub now holds, read with `gh api 'orgs/acme/teams/<slug>/team-sync/group-mappings'`, and
   changes nothing else (`group-change-alone`, [checks](checks.md#change-checks)).
   [`sync-from-live.py`](sync-from-live.md) writes it, and its `--check` finds groups changed in GitHub and never recorded.
3. After the merge, the `identity` plan on `main` shows no change to the link. Until then, a plan on `main` would put the old
   groups back, and the gate refuses it.

Removing the groups gives the team back to the member files: after the Owner sends the empty list, which empties the team, the
same pull request removes `team_sync_groups:` and names the team under `teams:` in its people's member files, with no other change
to them. The plan removes the link GitHub already holds empty, which the gate lets through, and fills the team from the files.
A plan made before the merge would link the groups again, which the gate also lets through (a link GitHub holds empty): until
the record is applied, approve no other `identity` apply.

Under Enterprise Managed Users (`idp_group:`), the provider cannot read a link that GitHub holds with another group than its
state: once the group changes in GitHub, every `identity` plan fails with `group id mismatch` until the link is taken out of the
state and imported again. So:

1. A pull request changes `idp_group:` to the new group's name, changes nothing else, and adds `terraform/identity/imports.tf`
   with the link's import, the new group's id first (`gh api 'orgs/acme/external-groups?display_name=<name>'` gives it). A pull
   request does not plan `identity` here ([pipeline](../design/pipeline.md#one-run)), so it is reviewed on the files.

   ```hcl
   import {
     to = github_emu_group_mapping.this["<slug>"]
     id = "<group id>:<slug>"
   }
   ```

2. Once it is approved, an Owner links the team to the new group in GitHub, in the team's settings or with
   `gh api -X PATCH 'orgs/acme/teams/<slug>/external-groups' -F 'group_id=<id>'`.
3. At once, a store administrator removes the old link from the state ([state commands](state.md#state-commands)):
   `terraform state rm 'github_emu_group_mapping.this["<slug>"]'`.
4. Merge. The `identity` plan on `main` imports the link and changes nothing; approve its apply, which records the import.
   Until then approve no other `identity` apply: a plan made before the merge would link the old group again. A later pull
   request deletes `imports.tf`.

Removing `idp_group:` needs no state command: once an Owner unlinks the team in GitHub, the provider drops the link from the state,
and the pull request that removes the line plans no change.

If the plan on `main` is still refused after the record is merged, the file and GitHub differ: compare the file with the `gh api`
call above, and fix whichever is wrong. The pinned provider can also read a team synchronization link from a cached answer and
see the groups as they were ([limits](known-limitations.md#team-synchronization)): when the file already matches GitHub, run the
workflow again later, or plan from a fresh runner.

Adding groups to a team that has none, or a new team with groups, replaces nothing: it is an ordinary pull request.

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
