module "config" {
  source = "../modules/config"

  data_dir = "${path.module}/${var.data_dir}"
}

# Ids: a login can be renamed, released and taken by someone else. A file with an id says which account it means, and the plan fails
# when the login now resolves to another one, so no access passes to a new holder of the name. A login that no longer resolves
# fails the read.
data "github_user" "bound" {
  for_each = local.bound_identities

  username = element(split("/", each.key), 1)

  lifecycle {
    postcondition {
      condition     = self.id == tostring(each.value)
      error_message = "${each.key}.yaml says id ${each.value}, but the login now resolves to id ${self.id}. The account was renamed, or the login was released and taken by someone else. Check which, then re-bind the file to the right id in a reviewed pull request."
    }
  }
}

# Organisation members: one resource per member file. A file whose person has not accepted yet is the invitation. With membership
# from the identity provider, none: it owns accounts.
resource "github_membership" "this" {
  for_each = local.membership_from_files ? local.members : {}

  username = each.value.login
  role     = each.value.role

  # Nothing is planned for a login whose id no longer matches its file.
  depends_on = [data.github_user.bound]
}

# Teams: one resource per team file. Membership comes from the member files.
resource "github_team" "this" {
  for_each = local.teams

  name                 = each.value.name
  description          = each.value.description
  privacy              = "closed"
  notification_setting = each.value.notification_setting
}

resource "github_team_members" "this" {
  # The provider needs at least one member: a team whose members are all pending has none yet. A team with no member file at all
  # is a broken rule (see checks.tf).
  for_each = local.membership_from_files ? { for slug, members in local.active_team_members : slug => members if length(members) > 0 } : {}

  team_slug = github_team.this[each.key].slug

  dynamic "members" {
    for_each = each.value

    content {
      # GitHub returns team members in lowercase; a different case would show as a change on every plan.
      username = lower(members.key)
      role     = members.value
    }
  }

  depends_on = [github_membership.this]
}

# With membership from the identity provider, a team takes its members from the group its file names. The groups are read only
# when a team names one: the lookup needs an Enterprise Managed Users organisation.
data "github_external_groups" "this" {
  count = length(local.team_idp_groups) > 0 ? 1 : 0
}

locals {
  idp_group_ids = { for g in try(data.github_external_groups.this[0].external_groups, []) : g.group_name => g.group_id }
}

resource "github_emu_group_mapping" "this" {
  # An unknown group is a broken rule (see checks.tf); the filter keeps the plan going so every broken rule is reported.
  for_each = local.membership_from_files ? {} : { for slug, group in local.team_idp_groups : slug => group if contains(keys(local.idp_group_ids), group) }

  team_slug = github_team.this[each.key].slug
  group_id  = local.idp_group_ids[each.value]
}

data "github_organization_roles" "this" {
  count = local.org_roles_used ? 1 : 0
}

# Organisation roles, such as the security manager role. A role found live but named by no file is removed by no apply: a
# role's holders are not authoritative here, so removing a holder is removing the line from the file.
resource "github_organization_role_team" "this" {
  for_each = local.team_org_roles

  team_slug = github_team.this[each.value.team].slug
  # an unknown role is reported by terraform_data.rule, not as an index error
  role_id = lookup(local.org_role_ids, each.value.role, 0)

  depends_on = [github_team_members.this]
}

resource "github_organization_role_user" "this" {
  for_each = local.user_org_roles

  login   = each.value.login
  role_id = lookup(local.org_role_ids, each.value.role, 0)

  depends_on = [github_membership.this]
}
