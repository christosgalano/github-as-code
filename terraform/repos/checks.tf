# A backstop, not the policy. The policy for these files lives in policy/github/access/ and runs before a plan, fast and without a
# provider. These rules only guard what Terraform itself cannot survive: a file whose name is not its key, a name the files do not
# define, a value GitHub would refuse in the middle of an apply.
# Each rule is its own resource, so one plan reports every broken rule and not just the first.
locals {
  raw = module.config.raw

  # The people a repository can grant, spelled as their identity files spell them: a different case would add and remove one person.
  identity_names = toset(concat([for _, m in local.raw.members : m._name], [for _, x in local.raw.externals : x._name]))

  rule_violations = {
    "file-name-is-the-key" = [for _, v in local.raw.repos : "repos/${v._name}.yaml says name ${try(v.name, "(none)")}" if try(v.name, null) != v._name]

    "repository-grants-known-teams" = flatten([
      for name, r in local.repos : [for t in keys(r.access) : "${name} grants ${t}" if !contains(local.team_slug, t)]
    ])

    "repository-grants-known-users" = flatten([
      for name, r in local.repos : [for u in keys(r.users) : "${name} grants ${u}" if !contains(local.identity_names, u)]
    ])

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

    # A permission GitHub does not know would be refused in the middle of an apply.
    "permission-is-known" = flatten([
      for name, r in local.repos : concat(
        [for t, p in r.access : "${name} grants ${t} ${p}" if !contains(module.config.repo_permissions, p)],
        [for u, p in r.users : "${name} grants ${u} ${p}" if !contains(module.config.repo_permissions, p)],
      )
    ])

    # A reviewer the files do not define is a team GitHub would not find.
    "environment-reviewers-are-known-teams" = flatten([
      for key, e in module.config.repo_environments : [for t in e.reviewers : "${key} has reviewer ${t}" if !contains(local.team_slug, t)]
    ])

    # GitHub refuses security updates on a repository without alerts, in the middle of an apply.
    "dependabot-updates-need-alerts" = [for key in module.config.dependabot_security_updates : key if !contains(module.config.dependabot_alerts, key)]

    # The schema and policy check the same values before a plan.
    "merge-check-app-is-known" = flatten([
      for key, merge in module.config.repo_merge : [
        for check in merge.checks : "${key} requires ${check.context} from ${check.app}"
        if !contains(keys(local.check_apps), check.app)
      ]
    ])
    "merge-checks-are-unique" = [
      for key, merge in module.config.repo_merge : key if length(distinct([for check in merge.checks : check.context])) != length(merge.checks)
    ]

    # A file without an id is created. The rules below hold for it.
    "settings-are-known" = flatten([
      for name, r in local.repos : [for key in keys(r.settings) : "${name} sets ${key}" if !contains(local.known_settings, key)]
    ])

    # The owner team is what the owner pull request puts in CODEOWNERS (with a template repository).
    "new-repository-has-an-owner-team" = [for name, r in local.unbound : name if r.team == ""]

    # Every new repository gets GitHub's secret scanning and push protection. One that runs Actions also gets the organisation's pull
    # request scan: its ruleset keys on this property, whose default is false. A repository without Actions cannot run that scan.
    "new-repository-with-actions-has-the-secret-scan" = [
      for name, r in local.unbound : name if r.actions == true && try(r.properties.secret_scanning, false) != true
    ]

    # The platform team administers every new repository; other teams' access is the file's.
    "new-repository-grants-platform-admin" = [for name, r in local.unbound : name if try(r.access[local.admin_team], "") != "admin"]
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
