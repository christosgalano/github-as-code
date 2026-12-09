# A backstop, not the policy. The policy for these files lives in policy/github/access/ and runs before a
# plan, fast and without a provider. These rules only guard what Terraform itself cannot survive: a file
# whose name is not its key, a team the provider cannot create, a team slug that does not exist.
# Each rule is its own resource, so one plan reports every broken rule and not just the first.
locals {
  raw = module.config.raw

  rule_violations = {
    "file-name-is-the-key" = concat(
      [for _, v in local.raw.members : "members/${v._name}.yaml says login ${try(v.login, "(none)")}" if try(v.login, null) != v._name],
      [for k, v in local.raw.teams : "teams/${k}.yaml says slug ${try(v.slug, "(none)")}" if try(v.slug, null) != k],
      [for _, v in local.raw.externals : "externals/${v._name}.yaml says login ${try(v.login, "(none)")}" if try(v.login, null) != v._name],
    )

    # The provider needs at least one member to manage a team's members. This reads the files, so a team of pending invitees is
    # fine. With membership from the identity provider, its group fills the team; with team synchronization, the team's groups.
    "team-has-members" = local.membership_from_files ? [
      for slug, members in module.config.team_members : slug if length(members) == 0 && !contains(keys(local.team_sync_groups), slug)
    ] : []

    # A team takes an identity provider group only when the identity provider owns membership, and the group exists.
    "idp-group-needs-identity-provider" = local.membership_from_files ? keys(local.team_idp_groups) : []

    # A team takes team synchronization groups only when the organisation uses team synchronization (team_sync: true, with files).
    "team-sync-needs-team-sync" = local.team_sync ? [] : keys(local.team_sync_groups)

    "idp-group-is-known" = local.membership_from_files ? [] : [
      for slug, group in local.team_idp_groups : "${slug} names ${group}" if !contains(keys(local.idp_group_ids), group)
    ]

    "member-joins-known-teams" = flatten([
      for login, m in local.members : [for t in keys(m.teams) : "${login} joins ${t}" if !contains(local.team_slugs, t)]
    ])

    # A role GitHub does not have would be refused in the middle of an apply.
    "organisation-roles-are-known" = [
      for key, r in merge(local.team_org_roles, module.config.user_org_roles) : key if !contains(keys(local.org_role_ids), r.role)
    ]

    # An ignored team reaches repositories by another route, so no repository grants it, and it says why it is ignored. Its
    # members can still be managed here with a file in teams/.
    "ignored-team-is-valid" = concat(
      flatten([for slug, _ in local.raw.ignored : [for name, r in module.config.repos : "${slug} is ignored, but ${name} grants it" if contains(keys(r.access), slug)]]),
      [for slug, v in local.raw.ignored : "ignored-teams/${slug}.yaml needs a reason" if try(trimspace(v.reason), "") == ""],
      [for slug, v in local.raw.ignored : "ignored-teams/${slug}.yaml says slug ${try(v.slug, "(none)")}" if try(v.slug, null) != slug],
    )
  }
}

resource "terraform_data" "rule" {
  for_each = local.rule_violations

  lifecycle {
    precondition {
      condition     = length(each.value) == 0
      error_message = "${each.key}: ${join("; ", each.value)}"
    }
  }
}
