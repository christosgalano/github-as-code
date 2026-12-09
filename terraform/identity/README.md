# terraform/identity/

Who is in the organisation: memberships, teams and their members, and organisation roles held by people and teams. It reads
`members/`, `teams/`, `ignored-teams/` and `externals/` of `config/` through `../modules/config`. The first root to apply:
`identity`, then `repos`, then `org` ([roots](../../docs/design/roots.md)).

State file `identity.tfstate` ([state and saved plans](../../docs/operations/state.md)). The root declares no backend: the pipeline
writes it from the repository's variables, and the tests and checks run with `terraform init -backend=false`. `.terraform.lock.hcl`
is committed.

## What it does

- **Active members only.** A member file always plans the membership, which is the invitation. The team membership and the
  organisation roles of that person wait until they appear in `var.active_members`, the organisation's member list. The first approved run after they accept adds them. A team whose members are all pending keeps its
  `github_team` and has no `github_team_members` until one is active.
- **Membership mode.** `organization.membership` in `config/org/organization.yaml` is `files` (the default: the member files are
  applied) or `identity-provider` (Enterprise Managed Users). With `identity-provider` the root creates no `github_membership` and no
  `github_team_members`: the identity provider owns accounts and team membership, member files are records, and a team that names an
  `idp_group` is linked to that group with `github_emu_group_mapping` (the group is found by name with
  `data.github_external_groups`, which is read only when a team names one). `idp-group-needs-identity-provider` (a group with
  `files`) and `idp-group-is-known` (a group the identity provider does not list) are backstop rules.
- **Team synchronization.** With `files` and `team_sync: true` in `config/org/organization.yaml`, a team that names
  `team_sync_groups` is linked to them with `github_team_sync_group_mapping`, each group sent as the file writes it, and has no
  `github_team_members`: GitHub fills it from the groups and refuses changes to its members. The link is made after any
  `github_team_members` it loses in the same apply is removed. `team-sync-needs-team-sync` (groups without `team_sync: true`) is a
  backstop rule.
- **Ids.** A member or external file with `id` is checked against `data.github_user` for its login. A mismatch fails the plan and
  names the file; a login that no longer resolves fails the read. A file without `id` is not checked.
- **Backstop rules** (`checks.tf`): the file name is the key, a team has a member file (with `files`, unless it names
  `team_sync_groups`), a member joins known teams, organisation roles exist, an ignored team has a reason and no repository grants
  it, and the three group rules above.

`active_members` has no default. The plan job sets it from `scripts/active-members.sh` (`TF_VAR_active_members`), a plain `GET
orgs/<org>/members`, which lists active members only and returns logins, not personal data. The provider's
`data.github_organization` was not used because its member list (`summary_only = false`) asks GitHub for every member's email, which
needs the `user:email` scope and puts personal data into the plan, and the saved plan is readable by anyone with read on the
repository. The variable refuses an empty list: an organisation always has members, so empty means they could not be read, and
believing it would plan the removal of every team membership and organisation role.

## Tests

`terraform -chdir=terraform/identity test` runs against a mocked provider. The fixtures are shared with `repos` and with the policy
check in `../tests/fixtures/` (`scripts/check-fixtures.sh`).
