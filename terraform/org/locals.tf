# One file per thing, as everywhere: org/properties/<name>.yaml is a custom property of the organisation,
# org/rulesets/<name>.yaml is an organisation ruleset, org/repository-roles/<name>.yaml is a custom repository role,
# org/actions.yaml is the Actions policy in the API's own fields, and org/settings.yaml holds the organisation's own settings. A ruleset
# applies to all repositories (minus some), to those whose name matches, or to those with a custom property value (a
# repository joins by setting the property, not by carrying its own ruleset). A repository joins Actions the same way: its own
# file says actions: true.
locals {
  root = "${path.module}/${var.data_dir}/org"

  raw_properties = { for f in fileset(local.root, "properties/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_rulesets   = { for f in fileset(local.root, "rulesets/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  raw_roles = { for f in fileset(local.root, "repository-roles/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

  # Absent until someone who can read the billing email fills it in; the settings are not managed until then.
  settings = fileexists("${local.root}/settings.yaml") ? yamldecode(file("${local.root}/settings.yaml")) : null

  # Without it Actions are not managed. Enabling them on selected repositories disables them on every other, so every
  # repository that runs Actions says so in its file first.
  actions = fileexists("${local.root}/actions.yaml") ? yamldecode(file("${local.root}/actions.yaml")) : null

  repos_root    = "${path.module}/${var.data_dir}/repos"
  actions_repos = local.actions == null ? toset([]) : toset([for f in fileset(local.repos_root, "*.yaml") : trimsuffix(f, ".yaml") if try(yamldecode(file("${local.repos_root}/${f}")).actions, false) == true])

  # A role's base in the files' words (those of a team's access), and in the API's.
  base_roles = { pull = "read", triage = "triage", push = "write", maintain = "maintain" }

  roles = {
    for name, r in local.raw_roles : name => {
      description = try(r.description, null)
      base_role   = lookup(local.base_roles, try(r.base, ""), "unknown")
      permissions = toset(try(r.permissions, []))
    }
  }

  properties = {
    for name, p in local.raw_properties : name => {
      value_type     = try(p.type, "string")
      required       = try(p.required, false)
      default_value  = try(p.default, null)
      description    = try(p.description, null)
      allowed_values = try(p.allowed_values, null)
      editable_by    = try(p.editable_by, "org_actors")
    }
  }

  rulesets = {
    for name, r in local.raw_rulesets : name => {
      name        = try(r.name, name)
      enforcement = try(r.enforcement, "active")
      target      = try(r.target, "branch")
      branches    = try(r.branches, ["~DEFAULT_BRANCH"])
      exclude_ref = try(r.branches_exclude, [])
      all_repos   = try(r.repositories.all, false)
      names       = try(r.repositories.names, null)
      exclude     = try(r.repositories.exclude, [])
      protected   = try(r.repositories.protected, false)
      property    = try(r.repositories.property, null)
      rules       = try(r.rules, {})
      workflows   = try(r.rules.required_workflows, [])
      checks      = try(r.rules.required_status_checks, null)
      paths       = try(r.rules.file_path_restriction, [])
      bypass      = try(r.bypass, [])
    }
  }

  # Accounts that may bypass a ruleset: a GitHub App or a team, named by slug and looked up once for their id.
  bypass_apps  = toset(flatten([for r in local.rulesets : [for b in r.bypass : b.app if try(b.app, null) != null]]))
  bypass_teams = toset(flatten([for r in local.rulesets : [for b in r.bypass : b.team if try(b.team, null) != null]]))

  # Repositories that hold a workflow a ruleset requires: looked up once for their id.
  workflow_repos = toset(flatten([for r in local.rulesets : [for w in r.workflows : w.repository]]))

  rule_violations = {
    "role-file-name-is-the-name" = [for name, r in local.raw_roles : "repository-roles/${name}.yaml says name ${try(r.name, "(none)")}" if try(r.name, null) != name]
    "role-base-is-known"         = [for name, r in local.roles : "${name} has base ${try(local.raw_roles[name].base, "(none)")}" if r.base_role == "unknown"]

    # Selected with no repository would switch Actions off everywhere.
    "actions-run-somewhere" = local.actions != null && try(local.actions.enabled_repositories, "") == "selected" && length(local.actions_repos) == 0 ? ["enabled_repositories is selected, and no repository file says actions: true"] : []

    "ruleset-property-exists" = [
      for name, r in local.rulesets : "${name} uses ${r.property.name}"
      if r.property != null && !contains(keys(local.properties), r.property.name)
    ]
    # A push ruleset applies to every push, so it names no branches; a file path restriction only exists on one.
    "ruleset-push-target" = flatten([
      for name, r in local.raw_rulesets : concat(
        try(r.target, "branch") == "push" && try(r.branches, null) != null ? ["${name} is a push ruleset with branches"] : [],
        try(r.target, "branch") != "push" && try(r.rules.file_path_restriction, null) != null ? ["${name} restricts file paths without the push target"] : [],
      )
    ])
  }
}
