# One file per thing, as everywhere: org/properties/<name>.yaml is a custom property of the organisation, and
# org/rulesets/<name>.yaml is an organisation ruleset. A ruleset applies to all repositories (minus some), to those whose
# name matches, or to those with a custom property value (a repository joins by setting the property, not by carrying its
# own ruleset).
locals {
  root = "${path.module}/${var.data_dir}/org"

  raw_properties = { for f in fileset(local.root, "properties/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }
  raw_rulesets   = { for f in fileset(local.root, "rulesets/*.yaml") : trimsuffix(basename(f), ".yaml") => yamldecode(file("${local.root}/${f}")) }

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
      all_repos   = try(r.repositories.all, false)
      names       = try(r.repositories.names, null)
      exclude     = try(r.repositories.exclude, [])
      property    = try(r.repositories.property, null)
      rules       = try(r.rules, {})
      workflows   = try(r.rules.required_workflows, [])
      bypass      = try(r.bypass, [])
    }
  }

  # Accounts that may bypass a ruleset: a GitHub App or a team, named by slug and looked up once for their id.
  bypass_apps  = toset(flatten([for r in local.rulesets : [for b in r.bypass : b.app if try(b.app, null) != null]]))
  bypass_teams = toset(flatten([for r in local.rulesets : [for b in r.bypass : b.team if try(b.team, null) != null]]))

  # Repositories that hold a workflow a ruleset requires: looked up once for their id.
  workflow_repos = toset(flatten([for r in local.rulesets : [for w in r.workflows : w.repository]]))

  rule_violations = {
    "ruleset-property-exists" = [
      for name, r in local.rulesets : "${name} uses ${r.property.name}"
      if r.property != null && !contains(keys(local.properties), r.property.name)
    ]
  }
}
