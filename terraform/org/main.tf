resource "github_organization_custom_properties" "this" {
  for_each = local.properties

  property_name      = each.key
  value_type         = each.value.value_type
  required           = each.value.required
  default_value      = each.value.default_value
  description        = each.value.description
  allowed_values     = each.value.allowed_values
  values_editable_by = each.value.editable_by
}

data "github_repository" "workflow" {
  for_each = local.workflow_repos

  name = each.key
}

data "github_app" "bypass" {
  for_each = local.bypass_apps

  slug = each.key
}

data "github_team" "bypass" {
  for_each = local.bypass_teams

  slug = each.key
}

resource "github_organization_ruleset" "this" {
  for_each = local.rulesets

  # A ruleset may target repositories by a property this apply is defining.
  depends_on = [github_organization_custom_properties.this]

  name        = each.value.name
  enforcement = each.value.enforcement
  target      = each.value.target

  conditions {
    ref_name {
      include = each.value.branches
      exclude = []
    }

    dynamic "repository_name" {
      for_each = each.value.all_repos || each.value.names != null ? [1] : []

      content {
        include = each.value.all_repos ? ["~ALL"] : each.value.names
        exclude = each.value.exclude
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
