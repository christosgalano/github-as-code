# Tested against a mocked provider: nothing talks to GitHub. The valid cases read the committed config in config/org, so a
# change to it has to keep these passing.
mock_provider "github" {
  mock_data "github_repository" {
    defaults = {
      repo_id = 1369730976
    }
  }

  mock_data "github_app" {
    defaults = {
      id = "123456"
    }
  }

  mock_data "github_team" {
    defaults = {
      id = "654321"
    }
  }
}

variables {
  organization = "example-org"
}

run "the_properties_are_loaded" {
  command = plan

  assert {
    condition     = toset(keys(github_organization_custom_properties.this)) == toset(["secret_scanning", "owner_team", "branch_protection"])
    error_message = "one organisation property per file in config/org/properties"
  }

  assert {
    condition = (
      github_organization_custom_properties.this["secret_scanning"].value_type == "true_false" &&
      github_organization_custom_properties.this["secret_scanning"].required == true &&
      github_organization_custom_properties.this["secret_scanning"].default_value == "false" &&
      github_organization_custom_properties.this["secret_scanning"].values_editable_by == "org_actors"
    )
    error_message = "secret_scanning is required, defaults to false, and only the organisation can change it"
  }

  assert {
    condition = (
      toset(github_organization_custom_properties.this["branch_protection"].allowed_values) == toset(["standard", "strict"]) &&
      github_organization_custom_properties.this["branch_protection"].default_value == "standard"
    )
    error_message = "branch_protection is the opt-in tier on top of the baseline, standard by default"
  }
}

run "the_organisation_baseline_is_loaded" {
  command = plan

  assert {
    condition = toset(keys(github_organization_ruleset.this)) == toset([
      "branch-protection", "secret-scan", "branch-protection-strict"
    ])
    error_message = "one ruleset per file in config/org/rulesets"
  }

  assert {
    condition     = toset(github_organization_ruleset.this["branch-protection"].conditions[0].repository_name[0].include) == toset(["~ALL"])
    error_message = "the baseline covers every repository"
  }

  assert {
    condition = (
      github_organization_ruleset.this["branch-protection"].rules[0].deletion == true &&
      github_organization_ruleset.this["branch-protection"].rules[0].non_fast_forward == true &&
      github_organization_ruleset.this["branch-protection"].rules[0].pull_request[0].required_approving_review_count == 1 &&
      github_organization_ruleset.this["branch-protection"].rules[0].pull_request[0].require_code_owner_review == true &&
      github_organization_ruleset.this["branch-protection"].rules[0].pull_request[0].dismiss_stale_reviews_on_push == true
    )
    error_message = "the baseline: no deletion, no force push, one approval, code owners, stale reviews dismissed"
  }

  assert {
    condition     = toset(github_organization_ruleset.this["branch-protection"].conditions[0].ref_name[0].include) == toset(["~DEFAULT_BRANCH"])
    error_message = "the baseline protects the default branch"
  }
}

run "no_app_bypasses_a_ruleset" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for ruleset in github_organization_ruleset.this : [for actor in ruleset.bypass_actors : actor.actor_type != "Integration"]
    ]))
    error_message = "no App bypasses a ruleset: the pipeline never writes to a protected branch"
  }

  assert {
    condition = toset([
      for actor in github_organization_ruleset.this["branch-protection"].bypass_actors : "${actor.actor_type}/${actor.bypass_mode}"
    ]) == toset(["OrganizationAdmin/always"])
    error_message = "only Owners bypass the baseline"
  }
}

run "a_team_can_be_a_bypass_actor_by_slug" {
  command = plan

  variables {
    data_dir = "tests/fixtures/bypass-team"
  }

  assert {
    condition = (
      one(github_organization_ruleset.this["protect"].bypass_actors).actor_type == "Team" &&
      one(github_organization_ruleset.this["protect"].bypass_actors).actor_id == 654321 &&
      one(github_organization_ruleset.this["protect"].bypass_actors).bypass_mode == "pull_request"
    )
    error_message = "a team is looked up by slug, and the mode defaults to pull_request"
  }
}

run "the_secret_scan_ruleset_applies_where_the_property_is_true" {
  command = plan

  assert {
    condition = (
      github_organization_ruleset.this["secret-scan"].conditions[0].repository_property[0].include[0].name == "secret_scanning" &&
      github_organization_ruleset.this["secret-scan"].rules[0].pull_request[0].required_approving_review_count == 0
    )
    error_message = "it applies where secret_scanning is true, and asks for a pull request with no approvals"
  }
}

run "a_required_workflow_is_found_by_repository_name" {
  command = plan

  variables {
    data_dir = "tests/fixtures/required-workflow"
  }

  assert {
    condition = (
      one(github_organization_ruleset.this["scan"].rules[0].required_workflows[0].required_workflow).path == ".github/workflows/secret-scan.yml" &&
      one(github_organization_ruleset.this["scan"].rules[0].required_workflows[0].required_workflow).repository_id == 1369730976 &&
      one(github_organization_ruleset.this["scan"].rules[0].required_workflows[0].required_workflow).ref == "refs/heads/main"
    )
    error_message = "the workflow's repository is looked up by name, and the ref defaults to main"
  }
}

run "the_strict_tier_is_opt_in_by_property" {
  command = plan

  assert {
    condition = (
      github_organization_ruleset.this["branch-protection-strict"].conditions[0].repository_property[0].include[0].name == "branch_protection" &&
      toset(github_organization_ruleset.this["branch-protection-strict"].conditions[0].repository_property[0].include[0].property_values) == toset(["strict"]) &&
      github_organization_ruleset.this["branch-protection-strict"].rules[0].pull_request[0].required_approving_review_count == 2 &&
      github_organization_ruleset.this["branch-protection-strict"].rules[0].pull_request[0].require_last_push_approval == true &&
      github_organization_ruleset.this["branch-protection-strict"].rules[0].pull_request[0].required_review_thread_resolution == true
    )
    error_message = "strict: two approvals, the last pusher cannot approve, threads resolved, for repositories set to strict"
  }
}

run "a_ruleset_needs_an_existing_property" {
  command = plan

  variables {
    data_dir = "tests/fixtures/invalid-unknown-property"
  }

  expect_failures = [terraform_data.rule["ruleset-property-exists"]]
}

run "the_committed_config_leaves_the_organisation_settings_alone" {
  command = plan

  assert {
    condition = (
      length(github_organization_settings.this) == 0 &&
      length(github_actions_organization_permissions.this) == 0 &&
      length(github_actions_organization_workflow_permissions.this) == 0
    )
    error_message = "settings and actions are managed only when organization.yaml has their section"
  }
}

run "settings_and_actions_come_from_organization_yaml" {
  command = plan

  variables {
    data_dir = "tests/fixtures/settings"
  }

  assert {
    condition = (
      github_organization_settings.this[0].billing_email == "billing@example.com" &&
      github_organization_settings.this[0].default_repository_permission == "none" &&
      github_organization_settings.this[0].members_can_create_public_repositories == false
    )
    error_message = "the settings are the file's"
  }

  assert {
    condition = (
      github_actions_organization_permissions.this[0].enabled_repositories == "selected" &&
      one(github_actions_organization_permissions.this[0].enabled_repositories_config).repository_ids == toset([1369730976]) &&
      one(github_actions_organization_permissions.this[0].allowed_actions_config).patterns_allowed == toset(["example-org/*"]) &&
      github_actions_organization_permissions.this[0].sha_pinning_required == true
    )
    error_message = "Actions run where the file says, with the repositories looked up by name"
  }

  assert {
    condition = (
      github_actions_organization_workflow_permissions.this[0].default_workflow_permissions == "read" &&
      github_actions_organization_workflow_permissions.this[0].can_approve_pull_request_reviews == false &&
      github_actions_organization_workflow_permissions.this[0].organization_slug == "example-org"
    )
    error_message = "the default token is read-only and Actions cannot approve pull requests"
  }
}
