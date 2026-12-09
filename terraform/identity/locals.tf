# The files are read once by the shared config module. This root adds the one thing only GitHub can say: who has accepted the
# invitation. Organisation membership is created for every member file (that is the invitation); the teams and organisation
# roles wait until the person is active, because an entitlement set on a pending invitation cannot be withdrawn reliably, and an
# organisation role for someone who has not joined fails. The next approved run after the person accepts adds them.
#
# How people join comes from org/organization.yaml: files (the member files are applied) or identity-provider (Enterprise Managed
# Users: the identity provider owns accounts and membership, so member files are records only and a team takes its members from
# an identity provider group, idp_group in its file). With files, team_sync: true lets a team take its members from identity
# provider groups instead (team synchronization, team_sync_groups in its file); the member files still make the organisation's
# members.
locals {
  organization          = try(yamldecode(file("${path.module}/${var.data_dir}/org/organization.yaml")).organization, {})
  membership            = try(local.organization.membership, "files")
  membership_from_files = local.membership != "identity-provider"
  team_sync             = local.membership_from_files && try(local.organization.team_sync, false) == true

  members    = module.config.members
  externals  = module.config.externals
  teams      = module.config.teams
  team_slugs = keys(local.teams)

  # Teams linked to an identity provider group, by group name.
  team_idp_groups = { for slug, t in local.teams : slug => t.idp_group if t.idp_group != null }

  # Teams that name team synchronization groups. GitHub manages their members, so no github_team_members is planned for them,
  # with team_sync or without (a team that names groups without it is a broken rule, see checks.tf).
  team_sync_groups = { for slug, t in local.teams : slug => t.team_sync_groups if length(t.team_sync_groups) > 0 }

  # Logins in lowercase, as the organisation's member list returns them: pending invitees are not in it. The plan job passes the list
  # (scripts/active-members.sh), so it is known at plan time and depends on nothing this root manages.
  active_logins = toset([for l in var.active_members : lower(l)])

  # Only the active members of a team. A team whose members are all pending keeps its github_team and has no github_team_members:
  # the provider needs at least one member to manage a team's members.
  active_team_members = {
    for slug, members in module.config.team_members : slug => {
      for login, role in members : login => role if contains(local.active_logins, lower(login))
    }
  }

  # Organisation roles, held by a team (its file) or a person (theirs). The role list is read when any file names a role, pending
  # or not, so a role no file can find is still reported; only an active person is assigned.
  team_org_roles = module.config.team_org_roles
  user_org_roles = { for key, r in module.config.user_org_roles : key => r if contains(local.active_logins, lower(r.login)) }
  org_roles_used = length(module.config.team_org_roles) + length(module.config.user_org_roles) > 0

  org_role_ids = { for r in try(data.github_organization_roles.this[0].roles, []) : r.name => r.role_id }

  # A file with an id is checked against GitHub's, keyed <kind>/<file name> so a message can name the file.
  bound_identities = merge(
    { for key, m in local.members : "members/${m.login}" => m.id if m.id != null },
    { for key, x in local.externals : "externals/${x.login}" => x.id if x.id != null },
  )
}
