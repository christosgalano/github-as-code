# Organisation members: one resource per member file. With membership from the identity provider, none: it owns accounts.
resource "github_membership" "this" {
  for_each = local.membership_from_files ? local.members : {}

  username = each.key
  role     = each.value.role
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
  # The provider needs at least one member; a team without members is a broken rule (see checks.tf).
  for_each = local.membership_from_files ? { for slug, members in local.team_members : slug => members if length(members) > 0 } : {}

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

# With membership from the identity provider, a team takes its members from the group its file names. The groups are read
# only when a team names one: the lookup needs an Enterprise Managed Users organisation.
data "github_external_groups" "this" {
  count = length(local.team_idp_groups) > 0 ? 1 : 0
}

locals {
  idp_group_ids = { for g in try(data.github_external_groups.this[0].external_groups, []) : g.group_name => g.group_id }
}

resource "github_emu_group_mapping" "this" {
  # An unknown group is a broken rule (see checks.tf); lookup keeps the plan going so every broken rule is reported.
  for_each = local.membership_from_files ? {} : { for slug, group in local.team_idp_groups : slug => group if contains(keys(local.idp_group_ids), group) }

  team_slug = github_team.this[each.key].slug
  group_id  = local.idp_group_ids[each.value]
}

# Repository access: the teams a repository file grants, and the external collaborators who name it.
# The repository itself is created before the apply (a script), so it is referenced by name.
resource "github_repository_collaborators" "this" {
  for_each = local.repos

  repository = each.key

  dynamic "team" {
    for_each = each.value.access

    content {
      team_id    = try(github_team.this[team.key].slug, team.key)
      permission = team.value
    }
  }

  dynamic "ignore_team" {
    for_each = local.ignored_teams

    content {
      team_id = ignore_team.value
    }
  }

  dynamic "user" {
    for_each = local.repo_externals[each.key]

    content {
      username   = lower(user.key)
      permission = user.value
    }
  }
}

resource "github_repository_custom_property" "this" {
  for_each = local.repo_properties

  repository    = each.value.repository
  property_name = each.value.property
  # lookup, not an index: an undefined property is reported by terraform_data.rule, not as an index error
  property_type  = lookup(local.property_types, each.value.property, "string")
  property_value = [each.value.value]
}
