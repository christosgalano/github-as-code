# One file per thing, named after the thing: members/<login>.yaml, teams/<slug>.yaml, repos/<name>.yaml and
# externals/<login>.yaml. A file declares what it joins: a member lists the teams they are in, a repository
# lists the teams it grants, an external collaborator lists the repositories they may reach. So adding
# something is adding a file and never editing another one. The inversions below turn that into what the
# GitHub resources need (members of a team, users of a repository).
locals {
  root = "${path.module}/${var.data_dir}"

  raw_members   = { for f in fileset(local.root, "members/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_teams     = { for f in fileset(local.root, "teams/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_repos     = { for f in fileset(local.root, "repos/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_externals = { for f in fileset(local.root, "externals/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_ignored   = { for f in fileset(local.root, "ignored-teams/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  # How people join, from org/organization.yaml: files (the member files are applied) or identity-provider (Enterprise Managed
  # Users: the identity provider owns accounts and membership, so member files are records only and a team takes its members
  # from an identity provider group, idp_group in its file).
  membership            = try(yamldecode(file("${local.root}/org/organization.yaml")).organization.membership, "files")
  membership_from_files = local.membership != "identity-provider"

  # Teams the collaborators resource must leave alone: they reach repositories by another route (a security manager
  # role), so a grant here would be wrong and their absence from the grants must not remove them.
  ignored_teams = toset(keys(local.raw_ignored))

  # What the resources need, with defaults filled in so the rest of the code can index without try(). The other fields of a file
  # (email, type, company, reason, owner, expires, the owner team) are for people and for the policy, not for Terraform.
  members = {
    for login, m in local.raw_members : login => {
      role  = try(m.role, "member")
      teams = try(m.teams, {})
    }
  }

  teams = {
    for slug, t in local.raw_teams : slug => {
      name                 = try(t.name, null)
      description          = try(t.description, "")
      notification_setting = try(t.notifications, "notifications_enabled")
      idp_group            = try(t.idp_group, null)
    }
  }

  repos = {
    for name, r in local.raw_repos : name => {
      access     = try(r.access, {})
      properties = try(r.properties, {})
    }
  }

  externals = {
    for login, e in local.raw_externals : login => {
      repos = try(e.repos, {})
    }
  }

  # Teams linked to an identity provider group, by group name.
  team_idp_groups = { for slug, t in local.teams : slug => t.idp_group if t.idp_group != null }

  # Inversions
  team_members = {
    for slug, _ in local.teams : slug => {
      for login, m in local.members : login => m.teams[slug] if contains(keys(m.teams), slug)
    }
  }

  repo_externals = {
    for name, _ in local.repos : name => {
      for login, e in local.externals : login => e.repos[name] if contains(keys(e.repos), name)
    }
  }

  # Custom properties are set per repository. Their type and allowed values come from the organisation's own property files
  # (org/properties/), so a new property needs no edit here. Data without those files (the test fixtures) falls back to the
  # table. allowed is the allowed values joined with commas, empty when any value will do.
  raw_org_properties = { for f in fileset(local.root, "org/properties/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  fallback_property_types = {
    secret_scanning   = "true_false"
    owner_team        = "string"
    branch_protection = "single_select"
  }

  property_defs = merge(
    { for name, type in local.fallback_property_types : name => { type = type, allowed = "" } if length(local.raw_org_properties) == 0 },
    { for name, p in local.raw_org_properties : name => { type = try(p.type, "string"), allowed = join(",", try(p.allowed_values, [])) } },
  )

  property_types = { for name, d in local.property_defs : name => d.type }

  repo_properties = merge([
    for name, r in local.repos : {
      for property, value in r.properties : "${name}/${property}" => {
        repository = name
        property   = property
        value      = tostring(value)
      }
    }
  ]...)
}
