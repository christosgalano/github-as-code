# Only the repositories in var.new_repos are created, and each one reads its file from repos/. The file may carry
# `description`, `visibility`, and a `settings:` map (topics go in `settings.topics`) that overrides var.defaults.
locals {
  root = "${path.module}/${var.data_dir}"

  repo_files = { for name in var.new_repos : name => try(yamldecode(file("${local.root}/repos/${name}.yaml")), null) }

  # Settings a file may override. Anything else under `settings:` is a mistake, not a feature. The default branch is the one
  # the initial commit creates, so a file cannot choose another one: the branch would not exist.
  known_settings = setsubtract(toset(keys(var.defaults)), ["default_branch"])

  repos = {
    for name, f in local.repo_files : name => {
      description = try(f.description, "")
      visibility  = try(f.visibility, "private")
      owner_team  = try(f.team, "")
      settings    = merge(var.defaults, try(f.settings, {}), { default_branch = var.defaults.default_branch })
    } if f != null
  }

  rule_violations = {
    "new-repository-has-a-file" = [for name, f in local.repo_files : name if f == null]

    # The owner team is what terraform/access grants right after the repository is created.
    "owner-team-is-set" = [for name, r in local.repos : name if r.owner_team == ""]

    # New repositories start with the secret scan: the organisation ruleset that runs it keys on this property, whose default
    # is false. Existing repositories are onboarded one by one in the access unit, not here.
    "new-repository-has-the-secret-scan" = [for name, f in local.repo_files : name if f != null && try(f.properties.secret_scanning, false) != true]

    "settings-are-known" = flatten([
      for name, f in local.repo_files : [
        for key in keys(try(f.settings, {})) : "${name} sets ${key}" if f != null && !contains(local.known_settings, key)
      ]
    ])
  }
}
