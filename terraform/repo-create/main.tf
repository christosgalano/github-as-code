# Creates the repositories that do not exist yet, once. There is no state: the pipeline runs this with a throwaway
# local state, and afterwards the repository is only referenced by name (terraform/access manages its access and
# properties). A name that already exists fails here, which is why only var.new_repos is passed.
resource "github_repository" "this" {
  for_each = local.repos

  name        = each.key
  description = each.value.description
  visibility  = each.value.visibility
  topics      = try(each.value.settings.topics, [])

  # An initial commit, so the default branch exists and its settings can be applied. Nothing else is added: the owner team's
  # access and the properties come from terraform/access, and branch protection from the organisation rulesets.
  auto_init = true

  has_issues      = each.value.settings.has_issues
  has_wiki        = each.value.settings.has_wiki
  has_projects    = each.value.settings.has_projects
  has_discussions = each.value.settings.has_discussions

  delete_branch_on_merge      = each.value.settings.delete_branch_on_merge
  allow_merge_commit          = each.value.settings.allow_merge_commit
  allow_forking               = each.value.settings.allow_forking
  allow_squash_merge          = each.value.settings.allow_squash_merge
  allow_rebase_merge          = each.value.settings.allow_rebase_merge
  allow_auto_merge            = each.value.settings.allow_auto_merge
  allow_update_branch         = each.value.settings.allow_update_branch
  squash_merge_commit_title   = each.value.settings.squash_merge_commit_title
  squash_merge_commit_message = each.value.settings.squash_merge_commit_message

  vulnerability_alerts        = each.value.settings.vulnerability_alerts
  web_commit_signoff_required = each.value.settings.web_commit_signoff_required

  security_and_analysis {
    secret_scanning {
      status = each.value.settings.secret_scanning ? "enabled" : "disabled"
    }
    secret_scanning_push_protection {
      status = each.value.settings.push_protection ? "enabled" : "disabled"
    }
  }

  archive_on_destroy = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "github_branch_default" "this" {
  for_each = local.repos

  repository = github_repository.this[each.key].name
  branch     = each.value.settings.default_branch
}

resource "github_actions_repository_permissions" "this" {
  for_each = local.repos

  repository      = github_repository.this[each.key].name
  enabled         = each.value.settings.actions_enabled
  allowed_actions = each.value.settings.actions_enabled ? each.value.settings.actions_allowed : null

  dynamic "allowed_actions_config" {
    for_each = each.value.settings.actions_enabled && each.value.settings.actions_allowed == "selected" ? [1] : []

    content {
      github_owned_allowed = each.value.settings.actions_github_owned
      verified_allowed     = each.value.settings.actions_verified
      patterns_allowed     = each.value.settings.actions_patterns
    }
  }
}

# A backstop: the policy catches these earlier, and this stops the plan if something got past it.
resource "terraform_data" "rule" {
  for_each = local.rule_violations

  lifecycle {
    precondition {
      condition     = length(each.value) == 0
      error_message = "${each.key}: ${join("; ", each.value)}"
    }
  }
}
