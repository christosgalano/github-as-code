resource "github_organization_custom_properties" "this" {
  for_each = local.properties

  property_name      = each.key
  value_type         = each.value.value_type
  required           = each.value.required
  default_value      = each.value.default_value
  description        = each.value.description
  allowed_values     = each.value.allowed_values
  values_editable_by = each.value.editable_by

  # Deleting the file must not reset the organisation: stopping management is a removed block with destroy = false.
  lifecycle {
    prevent_destroy = true
    # The provider drops true_false defaults when reading them back (integrations/terraform-provider-github#3580).
    # Set defaults at creation. See known-limitations.md for changing one or updating a required property.
    ignore_changes = [default_value]
  }
}

data "github_repository" "workflow" {
  for_each = local.workflow_repos

  name = each.key
}

data "github_app" "bypass" {
  for_each = local.bypass_apps

  slug = each.key
}

# Only the id is used: summary_only skips reading the team's members and repositories.
data "github_team" "bypass" {
  for_each = local.bypass_teams

  slug         = each.key
  summary_only = true
}

resource "github_organization_ruleset" "this" {
  for_each = local.rulesets

  name        = each.value.name
  enforcement = each.value.enforcement
  target      = each.value.target

  conditions {
    dynamic "ref_name" {
      for_each = each.value.target == "push" ? [] : [1]

      content {
        include = each.value.branches
        exclude = each.value.exclude_ref
      }
    }

    dynamic "repository_name" {
      for_each = each.value.all_repos || each.value.names != null ? [1] : []

      content {
        include   = each.value.all_repos ? ["~ALL"] : each.value.names
        exclude   = each.value.exclude
        protected = each.value.protected
      }
    }

    dynamic "repository_property" {
      for_each = each.value.property != null ? [each.value.property] : []

      content {
        include = [{
          name            = repository_property.value.name
          property_values = repository_property.value.values
          source          = "custom"
        }]
        exclude = []
      }
    }
  }

  rules {
    creation         = try(each.value.rules.creation, false)
    update           = try(each.value.rules.update, false)
    deletion         = try(each.value.rules.deletion, false)
    non_fast_forward = try(each.value.rules.non_fast_forward, false)

    required_signatures     = try(each.value.rules.required_signatures, false)
    required_linear_history = try(each.value.rules.required_linear_history, false)

    dynamic "pull_request" {
      for_each = try(each.value.rules.pull_request, null) != null ? [each.value.rules.pull_request] : []

      content {
        required_approving_review_count   = try(pull_request.value.approvals, 1)
        dismiss_stale_reviews_on_push     = try(pull_request.value.dismiss_stale_reviews, true)
        require_code_owner_review         = try(pull_request.value.code_owner_review, false)
        require_last_push_approval        = try(pull_request.value.last_push_approval, false)
        required_review_thread_resolution = try(pull_request.value.thread_resolution, false)
        allowed_merge_methods             = try(pull_request.value.merge_methods, ["merge", "squash", "rebase"])
      }
    }

    dynamic "required_workflows" {
      for_each = length(each.value.workflows) > 0 ? [1] : []

      content {
        do_not_enforce_on_create = try(each.value.rules.required_workflows_do_not_enforce_on_create, true)

        dynamic "required_workflow" {
          for_each = each.value.workflows

          content {
            repository_id = data.github_repository.workflow[required_workflow.value.repository].repo_id
            path          = required_workflow.value.path
            ref           = try(required_workflow.value.ref, "refs/heads/main")
          }
        }
      }
    }

    dynamic "required_status_checks" {
      for_each = each.value.checks != null ? [each.value.checks] : []

      content {
        strict_required_status_checks_policy = try(required_status_checks.value.strict, false)
        do_not_enforce_on_create             = try(required_status_checks.value.do_not_enforce_on_create, false)

        dynamic "required_check" {
          for_each = required_status_checks.value.checks

          content {
            context        = required_check.value.context
            integration_id = try(required_check.value.integration_id, null)
          }
        }
      }
    }

    dynamic "file_path_restriction" {
      for_each = length(each.value.paths) > 0 ? [1] : []

      content {
        restricted_file_paths = each.value.paths
      }
    }
  }

  dynamic "bypass_actors" {
    for_each = each.value.bypass

    content {
      actor_type = try(bypass_actors.value.app, null) != null ? "Integration" : (
        try(bypass_actors.value.team, null) != null ? "Team" : bypass_actors.value.actor_type
      )
      actor_id = try(bypass_actors.value.app, null) != null ? tonumber(data.github_app.bypass[bypass_actors.value.app].id) : (
        try(bypass_actors.value.team, null) != null ? tonumber(data.github_team.bypass[bypass_actors.value.team].id) : try(bypass_actors.value.actor_id, null)
      )
      bypass_mode = try(bypass_actors.value.bypass_mode, "pull_request")
    }
  }

  # A ruleset that selects repositories by a custom property names it by its name only, so nothing else orders the two: without this
  # a ruleset and the property it selects on, added in one change, could be created in either order, and GitHub refuses a ruleset
  # whose property does not exist yet.
  depends_on = [github_organization_custom_properties.this]
}

# Every field comes from the file: one left out would fall back to the provider's default, not to what GitHub has.
# Destroying this resource resets the organisation to GitHub's defaults, so Terraform refuses to.
resource "github_organization_settings" "this" {
  count = local.settings != null ? 1 : 0

  billing_email                                                = local.settings.billing_email
  name                                                         = try(local.settings.name, null)
  company                                                      = try(local.settings.company, null)
  email                                                        = try(local.settings.email, null)
  blog                                                         = try(local.settings.blog, null)
  location                                                     = try(local.settings.location, null)
  twitter_username                                             = try(local.settings.twitter_username, null)
  description                                                  = try(local.settings.description, null)
  default_repository_permission                                = try(local.settings.default_repository_permission, null)
  members_can_create_repositories                              = try(local.settings.members_can_create_repositories, null)
  members_can_create_public_repositories                       = try(local.settings.members_can_create_public_repositories, null)
  members_can_create_private_repositories                      = try(local.settings.members_can_create_private_repositories, null)
  members_can_create_internal_repositories                     = try(local.settings.members_can_create_internal_repositories, null)
  members_can_create_pages                                     = try(local.settings.members_can_create_pages, null)
  members_can_create_public_pages                              = try(local.settings.members_can_create_public_pages, null)
  members_can_create_private_pages                             = try(local.settings.members_can_create_private_pages, null)
  members_can_fork_private_repositories                        = try(local.settings.members_can_fork_private_repositories, null)
  web_commit_signoff_required                                  = try(local.settings.web_commit_signoff_required, null)
  has_organization_projects                                    = try(local.settings.has_organization_projects, null)
  has_repository_projects                                      = try(local.settings.has_repository_projects, null)
  advanced_security_enabled_for_new_repositories               = try(local.settings.advanced_security_enabled_for_new_repositories, null)
  dependabot_alerts_enabled_for_new_repositories               = try(local.settings.dependabot_alerts_enabled_for_new_repositories, null)
  dependabot_security_updates_enabled_for_new_repositories     = try(local.settings.dependabot_security_updates_enabled_for_new_repositories, null)
  dependency_graph_enabled_for_new_repositories                = try(local.settings.dependency_graph_enabled_for_new_repositories, null)
  secret_scanning_enabled_for_new_repositories                 = try(local.settings.secret_scanning_enabled_for_new_repositories, null)
  secret_scanning_push_protection_enabled_for_new_repositories = try(local.settings.secret_scanning_push_protection_enabled_for_new_repositories, null)

  lifecycle {
    prevent_destroy = true
    # GitHub does not return the billing email to a GitHub App, so every refreshed plan would show it changing. It is left as the
    # state has it; an update sends it only when that is not empty (known-limitations.md#billing-email).
    ignore_changes = [billing_email]
  }
}

# A custom repository role, granted to a team in a repository's file like any other permission. The pipeline applies repos
# before org, so a new role is merged and applied on its own before a repository grants it.
resource "github_organization_repository_role" "this" {
  for_each = local.roles

  name        = each.key
  description = each.value.description
  base_role   = each.value.base_role
  permissions = each.value.permissions
}

data "github_repository" "actions" {
  for_each = local.actions_repos

  name = each.key
}

# Which repositories run Actions, and what they may use: the organisation's own actions and workflows always, and from outside
# only what the file allows.
resource "github_actions_organization_permissions" "this" {
  count = local.actions != null ? 1 : 0

  enabled_repositories = local.actions.enabled_repositories
  allowed_actions      = local.actions.allowed_actions
  # Sent only when on: the provider never sends false (it skips a false value on create and update alike), so false here would be
  # a change on every plan while GitHub has it on. Left out, GitHub's value stays (known-limitations.md#sha-pinning).
  sha_pinning_required = try(local.actions.sha_pinning_required, false) ? true : null

  dynamic "allowed_actions_config" {
    for_each = local.actions.allowed_actions == "selected" ? [1] : []

    content {
      github_owned_allowed = try(local.actions.selected_actions.github_owned_allowed, true)
      verified_allowed     = try(local.actions.selected_actions.verified_allowed, false)
      patterns_allowed     = toset(try(local.actions.selected_actions.patterns_allowed, []))
    }
  }

  dynamic "enabled_repositories_config" {
    for_each = local.actions.enabled_repositories == "selected" ? [1] : []

    content {
      repository_ids = toset([for name in local.actions_repos : data.github_repository.actions[name].repo_id])
    }
  }

  # Deleting the file must not reset the organisation: stopping management is a removed block with destroy = false.
  lifecycle {
    prevent_destroy = true
  }
}

# What GITHUB_TOKEN may do when a workflow asks for nothing, and whether a workflow may approve a pull request.
resource "github_actions_organization_workflow_permissions" "this" {
  count = try(local.actions.workflow, null) != null ? 1 : 0

  organization_slug                = var.organization
  default_workflow_permissions     = try(local.actions.workflow.default_workflow_permissions, "read")
  can_approve_pull_request_reviews = try(local.actions.workflow.can_approve_pull_request_reviews, false)

  # Deleting the file must not reset the organisation: stopping management is a removed block with destroy = false.
  lifecycle {
    prevent_destroy = true
  }
}

# A backstop: the policy catches these earlier.
resource "terraform_data" "rule" {
  for_each = local.rule_violations

  lifecycle {
    precondition {
      condition     = length(each.value) == 0
      error_message = "${each.key}: ${join("; ", each.value)}"
    }
  }
}
