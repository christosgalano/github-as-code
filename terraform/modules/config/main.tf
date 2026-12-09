# Reads config/ once and returns it normalised, so the roots that need it (identity, repos) read the same thing the same way.
# No provider: nothing here talks to GitHub. A root decides what a value means; this only says what the files say.
#
# One file per thing, named after the thing: members/<login>.yaml, teams/<slug>.yaml, repos/<name>.yaml and
# externals/<login>.yaml. A file declares what it joins: a member lists the teams they are in, a repository lists the
# teams it grants and the people it grants (`users`, by login). So adding something is adding a file and never editing another
# one. The inversion below turns that into what the GitHub resources need (members of a team).
locals {
  root = var.data_dir

  # Every key is the lowercased file name, and every name a file refers to is lowercased before it is looked up: GitHub treats
  # logins, team slugs and repository names as case-insensitive, so renaming a file only to change its case must not destroy
  # and recreate anything. GitHub is still sent the name as the file spells it (login, name).
  raw_members   = { for f in fileset(local.root, "members/*.yaml") : lower(trimsuffix(basename(f), ".yaml")) => merge(yamldecode(file("${local.root}/${f}")), { _name = trimsuffix(basename(f), ".yaml") }) }
  raw_teams     = { for f in fileset(local.root, "teams/*.yaml") : lower(trimsuffix(basename(f), ".yaml")) => yamldecode(file("${local.root}/${f}")) }
  raw_repos     = { for f in fileset(local.root, "repos/*.yaml") : lower(trimsuffix(basename(f), ".yaml")) => merge(yamldecode(file("${local.root}/${f}")), { _name = trimsuffix(basename(f), ".yaml") }) }
  raw_externals = { for f in fileset(local.root, "externals/*.yaml") : lower(trimsuffix(basename(f), ".yaml")) => merge(yamldecode(file("${local.root}/${f}")), { _name = trimsuffix(basename(f), ".yaml") }) }
  raw_ignored   = { for f in fileset(local.root, "ignored-teams/*.yaml") : lower(trimsuffix(basename(f), ".yaml")) => yamldecode(file("${local.root}/${f}")) }

  # What the resources need, with defaults filled in so the rest of the code can index without try(). The other fields of a file
  # (email, type, company, reason, owner, review_due) are for people and for the policy, not for Terraform. `id` is GitHub's
  # numeric id, which the roots compare with what the login or name resolves to now.
  members = {
    for key, m in local.raw_members : key => {
      login = m._name
      id    = try(m.id, null)
      role  = try(m.role, "member")
      teams = { for slug, role in try(m.teams, {}) : lower(slug) => role }
    }
  }

  # An external has no GitHub resource of its own: a repository file grants them. Only the login and id are read, to bind the id.
  externals = {
    for key, x in local.raw_externals : key => {
      login = x._name
      id    = try(x.id, null)
    }
  }

  teams = {
    for slug, t in local.raw_teams : slug => {
      name                 = try(t.name, null)
      description          = try(t.description, "")
      notification_setting = try(t.notifications, "notifications_enabled")
      idp_group            = try(t.idp_group, null)
      # The identity provider groups GitHub fills the team from with team synchronization, as the provider names their fields.
      team_sync_groups = [for g in try(t.team_sync_groups, []) : {
        group_id          = tostring(g.id)
        group_name        = g.name
        group_description = try(g.description, "")
      }]
    }
  }

  # users keep the login as the file spells it: GitHub returns collaborators with the login's own case, unlike team members.
  repos = {
    for key, r in local.raw_repos : key => {
      name         = r._name
      id           = try(r.id, null)
      archived     = try(r.archived, false)
      description  = try(r.description, "")
      visibility   = try(r.visibility, "private")
      team         = try(r.team, "")
      actions      = try(r.actions, false)
      settings     = try(r.settings, {})
      access       = { for slug, permission in try(r.access, {}) : lower(slug) => permission }
      users        = try(r.users, {})
      properties   = try(r.properties, {})
      environments = try(r.environments, {})
      dependabot   = try(r.dependabot, {})
      merge        = try(r.merge, null)
    }
  }

  # Teams the collaborators resource must leave alone: they reach repositories by another route (a security manager
  # role), so a grant here would be wrong and their absence from the grants must not remove them.
  ignored_teams = toset(keys(local.raw_ignored))

  # The repositories that opt in to each Dependabot feature with `dependabot:`. One that does not is left alone, so what it has stays.
  dependabot_alerts           = toset([for key, r in local.repos : key if try(r.dependabot.alerts, false) == true])
  dependabot_security_updates = toset([for key, r in local.repos : key if try(r.dependabot.security_updates, false) == true])

  # The repositories whose file has `merge:`, with its defaults filled in: one repository ruleset each.
  repo_merge = {
    for key, r in local.repos : key => {
      repository = r.name
      checks     = [for c in try(r.merge.required_checks, []) : { context = c.context, app = try(c.app, "") }]
      up_to_date = try(r.merge.up_to_date, false)
      branches   = try(r.merge.branches, ["~DEFAULT_BRANCH"])
      ruleset_id = try(r.merge.ruleset_id, null)
    } if r.merge != null
  }

  # Inversion: the members each team's files name, by login.
  team_members = {
    for slug, _ in local.teams : slug => {
      for _, m in local.members : m.login => m.teams[slug] if contains(keys(m.teams), slug)
    }
  }

  # Custom properties are set per repository. Their type and allowed values come from the organisation's own property files
  # (org/properties/), so a new property needs no edit here. Data without those files (the test fixtures) falls back to the
  # table. allowed is the allowed values joined with commas, empty when any value will do.
  raw_org_properties = { for f in fileset(local.root, "org/properties/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  fallback_property_types = {
    secret_scanning   = "true_false"
    branch_protection = "single_select"
  }

  property_defs = merge(
    { for name, type in local.fallback_property_types : name => { type = type, allowed = "" } if length(local.raw_org_properties) == 0 },
    { for name, p in local.raw_org_properties : name => { type = try(p.type, "string"), allowed = join(",", try(p.allowed_values, [])) } },
  )

  # Organisation roles, held by a team (its file) or a person (theirs), keyed <role>/<team or login>.
  team_org_roles = merge([for slug, t in local.raw_teams : { for role in try(t.org_roles, []) : "${role}/${slug}" => { role = role, team = slug } }]...)
  user_org_roles = merge([for key, m in local.raw_members : { for role in try(m.org_roles, []) : "${role}/${key}" => { role = role, login = m._name } }]...)

  # The organisation's own settings, as written (org/settings.yaml), or null without the file. The org root sets them; repos reads
  # what the organisation enforces on every repository.
  org_settings = fileexists("${local.root}/org/settings.yaml") ? yamldecode(file("${local.root}/org/settings.yaml")) : null

  # The permissions a repository can grant: GitHub's, and the custom repository roles of org/repository-roles/ (the org root creates them).
  raw_repo_roles = { for f in fileset(local.root, "org/repository-roles/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  repo_permissions = concat(["pull", "triage", "push", "maintain", "admin"], keys(local.raw_repo_roles))

  # A repository's environments, keyed <repository>/<environment>. One its file does not list is left alone: a team that
  # manages its own environments holds a role that lets it, and its file lists none.
  repo_environments = merge([
    for name, r in local.repos : {
      for env, e in r.environments : "${name}/${env}" => {
        repo_key    = name
        repository  = r.name
        environment = env
        reviewers   = [for slug in try(e.reviewers, []) : lower(slug)]
        branches    = try(e.branches, null)
        # The person who started a run may approve it only where the file says so (a non-production environment).
        allow_self_review = try(e.allow_self_review, false)
      }
    }
  ]...)

  environment_branches = merge([
    for key, e in local.repo_environments : { for b in coalesce(e.branches, []) : "${key}/${b}" => { environment = key, pattern = b } }
  ]...)

  repo_properties = merge([
    for name, r in local.repos : {
      for property, value in r.properties : "${name}/${property}" => {
        repo_key   = name
        repository = r.name
        property   = property
        value      = tostring(value)
      }
    }
  ]...)
}
