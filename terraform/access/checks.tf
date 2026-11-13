# A backstop, not the policy. The policy for these files lives in policy/github/access/ and runs before a
# plan, fast and without a provider. These rules only guard what Terraform itself cannot survive: a file
# whose name is not its key, a team the provider cannot create, a team slug that does not exist.
# Each rule is its own resource, so one plan reports every broken rule and not just the first.
locals {
  team_slugs = keys(local.teams)

  rule_violations = {
    "file-name-is-the-key" = concat(
      [for k, v in local.raw_members : "members/${k}.yaml says login ${try(v.login, "(none)")}" if try(v.login, null) != k],
      [for k, v in local.raw_teams : "teams/${k}.yaml says slug ${try(v.slug, "(none)")}" if try(v.slug, null) != k],
      [for k, v in local.raw_repos : "repos/${k}.yaml says name ${try(v.name, "(none)")}" if try(v.name, null) != k],
      [for k, v in local.raw_externals : "externals/${k}.yaml says login ${try(v.login, "(none)")}" if try(v.login, null) != k],
    )

    # The provider needs at least one member to manage a team's members. With membership from the identity provider, its group
    # fills the team.
    "team-has-members" = local.membership_from_files ? [for slug, members in local.team_members : slug if length(members) == 0] : []

    # A team takes an identity provider group only when the identity provider owns membership, and the group exists.
    "idp-group-needs-identity-provider" = local.membership_from_files ? keys(local.team_idp_groups) : []

    "idp-group-is-known" = local.membership_from_files ? [] : [
      for slug, group in local.team_idp_groups : "${slug} names ${group}" if !contains(keys(local.idp_group_ids), group)
    ]

    "repository-grants-known-teams" = flatten([
      for name, r in local.repos : [for t in keys(r.access) : "${name} grants ${t}" if !contains(local.team_slugs, t)]
    ])

    # An ignored team reaches repositories by another route, so no repository grants it, and it says why it is ignored. Its
    # members can still be managed here with a file in teams/.
    "ignored-team-is-valid" = concat(
      flatten([for slug, _ in local.raw_ignored : [for name, r in local.repos : "${slug} is ignored, but ${name} grants it" if contains(keys(r.access), slug)]]),
      [for slug, v in local.raw_ignored : "ignored-teams/${slug}.yaml needs a reason" if try(trimspace(v.reason), "") == ""],
      [for slug, v in local.raw_ignored : "ignored-teams/${slug}.yaml says slug ${try(v.slug, "(none)")}" if try(v.slug, null) != slug],
    )

    # A property the organisation does not define would fail the whole plan with an index error, not a message.
    "repository-properties-are-defined" = flatten([
      for name, r in local.repos : [for p in keys(r.properties) : "${name} sets ${p}" if !contains(keys(local.property_types), p)]
    ])

    # A value the property does not allow would be refused by GitHub in the middle of an apply, after other resources changed.
    "repository-property-values-are-allowed" = flatten([
      for name, r in local.repos : [
        for p, v in r.properties : "${name} sets ${p} to ${v}" if contains(keys(local.property_defs), p) && (
          local.property_defs[p].type == "true_false" ? !contains(["true", "false"], tostring(v)) :
          local.property_defs[p].allowed != "" && !contains(split(",", local.property_defs[p].allowed), tostring(v))
        )
      ]
    ])

    "member-joins-known-teams" = flatten([
      for login, m in local.members : [for t in keys(m.teams) : "${login} joins ${t}" if !contains(local.team_slugs, t)]
    ])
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
