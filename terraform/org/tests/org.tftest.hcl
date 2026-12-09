# Tested against a mocked provider: nothing talks to GitHub. The valid cases read fixtures/baseline: a copy of the organisation
# baseline the template ships in config/org, plus one repository that runs Actions. It is a copy, not a link, so an organisation's
# own changes to config/org never break these tests; config/org itself is checked by the schemas and the policy.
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
  data_dir     = "tests/fixtures/baseline"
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
      "branch-protection", "secret-scan", "branch-protection-strict", "release-tags", "signed-commits"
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

run "release_tags_are_never_moved_or_deleted_and_signing_starts_in_evaluate" {
  command = plan

  assert {
    condition = (
      github_organization_ruleset.this["release-tags"].target == "tag" &&
      github_organization_ruleset.this["release-tags"].enforcement == "active" &&
      github_organization_ruleset.this["release-tags"].rules[0].update == true &&
      github_organization_ruleset.this["release-tags"].rules[0].deletion == true &&
      github_organization_ruleset.this["release-tags"].rules[0].creation == false
    )
    error_message = "a v* tag can be created, never moved or deleted"
  }

  assert {
    condition = (
      github_organization_ruleset.this["signed-commits"].enforcement == "evaluate" &&
      github_organization_ruleset.this["signed-commits"].rules[0].required_signatures == true
    )
    error_message = "signed commits are asked for on the default branch, in evaluate until switched to active"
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

run "a_push_ruleset_restricts_paths_and_names_no_branches" {
  command = plan

  variables {
    data_dir = "tests/fixtures/push-ruleset"
  }

  assert {
    condition = (
      github_organization_ruleset.this["protect-github-directory"].target == "push" &&
      length(github_organization_ruleset.this["protect-github-directory"].conditions[0].ref_name) == 0 &&
      toset(github_organization_ruleset.this["protect-github-directory"].rules[0].file_path_restriction[0].restricted_file_paths) == toset([".github/**"])
    )
    error_message = "a push ruleset has no ref condition, and keeps .github/ to the team that bypasses it"
  }
}

run "the_committed_config_manages_settings_and_actions_but_no_roles" {
  command = plan

  assert {
    condition = (
      length(github_organization_settings.this) == 1 &&
      one(github_organization_settings.this).default_repository_permission == "none" &&
      length(github_organization_repository_role.this) == 0 &&
      length(github_actions_organization_permissions.this) == 1 &&
      length(github_actions_organization_workflow_permissions.this) == 1
    )
    error_message = "the baseline manages the organisation's settings and Actions policy, and ships no custom repository role"
  }

  assert {
    condition = (
      one(github_actions_organization_permissions.this).sha_pinning_required == true &&
      one(github_actions_organization_workflow_permissions.this).default_workflow_permissions == "read" &&
      one(github_actions_organization_workflow_permissions.this).can_approve_pull_request_reviews == false
    )
    error_message = "Actions pins by SHA, the default token is read-only and workflows cannot approve pull requests"
  }
}

run "the_settings_come_from_their_file" {
  command = plan

  variables {
    data_dir = "tests/fixtures/settings"
  }

  assert {
    condition = (
      one(github_organization_settings.this).billing_email == "billing@example.com" &&
      one(github_organization_settings.this).default_repository_permission == "none" &&
      one(github_organization_settings.this).web_commit_signoff_required == true &&
      one(github_organization_settings.this).members_can_create_public_repositories == false
    )
    error_message = "every organisation setting is taken from config/org/settings.yaml"
  }
}

# A ruleset that selects repositories by a custom property names a property this root manages. What a mocked plan can show is the
# match: the name in the condition is a planned property's own name. The order of creation (the property before the ruleset) is
# not visible in a plan, mocked or not.
run "a_selecting_ruleset_names_a_property_this_root_plans" {
  command = plan

  assert {
    condition = alltrue([
      for name, r in github_organization_ruleset.this : alltrue([
        for p in r.conditions[0].repository_property : alltrue([
          for i in p.include : contains([for k, prop in github_organization_custom_properties.this : prop.property_name], i.name)
        ])
      ])
    ])
    error_message = "every property a ruleset selects by is a property planned here, by the same name"
  }

  assert {
    condition = (
      github_organization_ruleset.this["secret-scan"].conditions[0].repository_property[0].include[0].name ==
      github_organization_custom_properties.this["secret_scanning"].property_name
    )
    error_message = "the secret scan ruleset selects by the secret_scanning property resource's name"
  }
}

run "a_push_ruleset_names_no_branches" {
  command = plan

  variables {
    data_dir = "tests/fixtures/invalid-push-target"
  }

  expect_failures = [terraform_data.rule["ruleset-push-target"]]
}

run "no_role_or_actions_policy_without_their_files" {
  command = plan

  variables {
    data_dir = "tests/fixtures/settings"
  }

  assert {
    condition     = length(github_organization_repository_role.this) == 0 && length(github_actions_organization_permissions.this) == 0
    error_message = "no file in org/repository-roles and no org/actions.yaml: nothing managed"
  }
}

run "a_role_comes_from_its_file" {
  command = plan

  variables {
    data_dir = "tests/fixtures/roles-and-actions"
  }

  assert {
    condition = (
      github_organization_repository_role.this["maintain-deployments"].base_role == "maintain" &&
      github_organization_repository_role.this["maintain-deployments"].permissions == toset(["write_repository_actions_environments"])
    )
    error_message = "the role is named after its file, with its base and the permissions it adds"
  }
}

run "actions_run_only_where_a_repository_says_so" {
  command = plan

  variables {
    data_dir = "tests/fixtures/roles-and-actions"
  }

  assert {
    condition     = toset(keys(data.github_repository.actions)) == toset(["acme-api"])
    error_message = "only the repository whose file says actions: true is enabled"
  }

  assert {
    condition = (
      one(github_actions_organization_permissions.this).enabled_repositories == "selected" &&
      length(one(github_actions_organization_permissions.this).enabled_repositories_config[0].repository_ids) == 1
    )
    error_message = "Actions are enabled on the selected repositories, by id"
  }

  assert {
    condition = (
      one(github_actions_organization_permissions.this).allowed_actions == "selected" &&
      one(github_actions_organization_permissions.this).sha_pinning_required == true &&
      one(github_actions_organization_permissions.this).allowed_actions_config[0].github_owned_allowed == true &&
      one(github_actions_organization_permissions.this).allowed_actions_config[0].verified_allowed == true &&
      one(github_actions_organization_permissions.this).allowed_actions_config[0].patterns_allowed == toset([
        "example-owner/example-action@*", "example-owner/example-actions/node@*"
      ])
    )
    error_message = "only GitHub's, verified creators' and the listed actions are allowed, by SHA"
  }

  assert {
    condition = (
      one(github_actions_organization_workflow_permissions.this).default_workflow_permissions == "read" &&
      one(github_actions_organization_workflow_permissions.this).can_approve_pull_request_reviews == false
    )
    error_message = "the default token reads, and a workflow cannot approve a pull request"
  }
}

run "selected_repositories_need_at_least_one" {
  command = plan

  variables {
    data_dir = "tests/fixtures/invalid-actions-nowhere"
  }

  expect_failures = [terraform_data.rule["actions-run-somewhere"]]
}

# GitHub does not return the billing email to a GitHub App, so the settings ignore it once they are in state. The two runs share a
# state of their own: the first applies the settings (mocked), the second plans a file whose billing email differs.
run "the_settings_are_in_state" {
  command   = apply
  state_key = "billing-email"

  variables {
    data_dir = "tests/fixtures/settings"
  }
}

run "a_billing_email_change_plans_nothing" {
  command   = plan
  state_key = "billing-email"

  variables {
    data_dir = "tests/fixtures/settings-billing-changed"
  }

  assert {
    condition     = one(github_organization_settings.this).billing_email == "billing@example.com"
    error_message = "the billing email stays as the state has it: a refreshed plan would otherwise always show it changing"
  }
}

# The provider never sends sha_pinning_required = false, so a file that turns it off leaves it out: GitHub's value stays (here on,
# as the override says GitHub has it), and no plan shows a change the apply cannot make. A false sent would be configured, and
# would win over the override.
run "sha_pinning_off_is_left_to_github" {
  command = plan

  variables {
    data_dir = "tests/fixtures/sha-pinning-off"
  }

  override_resource {
    target          = github_actions_organization_permissions.this
    override_during = plan
    values          = { sha_pinning_required = true }
  }

  assert {
    condition     = one(github_actions_organization_permissions.this).sha_pinning_required == true
    error_message = "a file with sha_pinning_required: false sends nothing, so GitHub's value stays"
  }
}
