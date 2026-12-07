# The root is tested against a mocked GitHub provider: nothing talks to GitHub and nothing is applied.
# Every repository with an id resolves to it, and every team a reviewer names resolves to a team id.
mock_provider "github" {
  mock_data "github_team" {
    defaults = {
      id = "42"
    }
  }
}

override_data {
  target = data.github_repository.bound["acme-frontend"]
  values = { repo_id = 2001 }
}

override_data {
  target = data.github_repository.bound["acme-api"]
  values = { repo_id = 2002 }
}

override_data {
  target = data.github_repository.bound["acme-old-tool"]
  values = { repo_id = 2003 }
}

override_data {
  target = data.github_repository.bound["acme-data-api"]
  values = { repo_id = 2004 }
}

override_data {
  target = data.github_repository.bound["github-as-code"]
  values = { repo_id = 2005 }
}

override_data {
  target = data.github_repository.bound["acme-adopted"]
  values = { repo_id = 3001 }
}

override_data {
  target = data.github_repository.bound["acme-old"]
  values = { repo_id = 3002 }
}

override_data {
  target = data.github_repository.bound["acme-bound"]
  values = { repo_id = 3003 }
}

# Environments and custom repository roles: a repository either lists its environments, or a team manages its own.
variables {
  organization = "example-org"
  data_dir     = "../tests/fixtures/environments"
}

run "a_repository_lists_its_environments" {
  command = plan

  assert {
    condition     = toset(keys(github_repository_environment.this)) == toset(["acme-frontend/dev", "acme-frontend/staging", "acme-frontend/prod"])
    error_message = "one environment per entry in the repository's file, and none for a repository that lists none"
  }

  assert {
    condition = (
      length(github_repository_environment.this["acme-frontend/dev"].reviewers) == 0 &&
      length(github_repository_environment.this["acme-frontend/dev"].deployment_branch_policy) == 0 &&
      github_repository_environment.this["acme-frontend/dev"].can_admins_bypass == true
    )
    error_message = "an environment without reviewers or branches is open to any branch"
  }
}

run "prod_waits_for_a_reviewer_who_did_not_push" {
  command = plan

  assert {
    condition = (
      github_repository_environment.this["acme-frontend/prod"].reviewers[0].teams == toset([42]) &&
      github_repository_environment.this["acme-frontend/prod"].prevent_self_review == true &&
      github_repository_environment.this["acme-frontend/prod"].can_admins_bypass == false
    )
    error_message = "a reviewer team (looked up by slug) approves, not the person who pushed, and an admin does not skip it"
  }

  assert {
    condition     = keys(data.github_team.reviewer) == ["acme-web-leads"]
    error_message = "identity owns the teams: this root only looks up the ones that review"
  }

  assert {
    condition = (
      github_repository_environment.this["acme-frontend/prod"].deployment_branch_policy[0].custom_branch_policies == true &&
      toset([for k, p in github_repository_environment_deployment_policy.this : p.branch_pattern if startswith(k, "acme-frontend/prod/")]) == toset(["main", "release/*"])
    )
    error_message = "only the listed branches deploy to prod"
  }
}

run "a_non_production_environment_can_allow_self_review" {
  command = plan

  assert {
    condition = (
      github_repository_environment.this["acme-frontend/staging"].reviewers[0].teams == toset([42]) &&
      github_repository_environment.this["acme-frontend/staging"].prevent_self_review == false &&
      github_repository_environment.this["acme-frontend/staging"].can_admins_bypass == false
    )
    error_message = "allow_self_review lets the person who started the run approve it; an admin still does not skip the reviewers"
  }
}

run "a_team_can_hold_a_custom_role" {
  command = plan

  assert {
    condition     = [for t in github_repository_collaborators.this["acme-api"].team : t.permission] == ["maintain-deployments"]
    error_message = "a role from org/repository-roles is granted like any permission"
  }
}

run "adopted_env_names_exact" {
  command = plan

  assert {
    condition     = github_repository_environment.this["acme-frontend/prod"].environment == "prod" && github_repository_environment.this["acme-frontend/prod"].repository == "acme-frontend"
    error_message = "the environment name and repository reach GitHub exactly as the file spells them"
  }
}

run "no_live_environments_imports_nothing" {
  command = plan

  assert {
    condition     = length(output.imported_environments) == 0
    error_message = "with no live environments every declared one is created"
  }
}

# A declared environment that already exists in GitHub is imported, as <repository>:<environment>. One that does not exist, and a live
# one the file does not declare, are not.
run "existing_env_import_block" {
  command = plan

  variables {
    live_environments = ["ACME-FRONTEND/prod", "acme-frontend/dev", "acme-frontend/qa-team-made", "acme-other/prod"]
  }

  # A mocked provider cannot import: the override stands in for the provider's importer, which reads <repository>:<environment>.
  override_resource {
    target = github_repository_environment.this["acme-frontend/prod"]
  }

  override_resource {
    target = github_repository_environment.this["acme-frontend/dev"]
  }

  assert {
    condition     = output.imported_environments == { "acme-frontend/prod" = "acme-frontend:prod", "acme-frontend/dev" = "acme-frontend:dev" }
    error_message = "only declared environments that exist are imported, matched without regard to case, with the id <repository>:<environment>"
  }
}

run "a_reviewer_who_is_not_a_team_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-environment-reviewer-not-granted"
  }

  expect_failures = [terraform_data.rule["environment-reviewers-are-known-teams"]]
}

run "no_live_policies_imports_nothing" {
  command = plan

  assert {
    condition     = length(output.imported_deployment_policies) == 0
    error_message = "with no live policies every declared branch pattern is created"
  }
}

# A declared pattern that exists live is imported by the id the live read gave. A pattern the file does not declare, and a
# declared one that is not live, are not. Keys match without regard to case.
run "existing_policy_import_block" {
  command = plan

  variables {
    live_environments = ["acme-frontend/prod"]
    live_deployment_policies = {
      "ACME-FRONTEND/prod/main"  = "acme-frontend:prod:9001"
      "acme-frontend/prod/other" = "acme-frontend:prod:9003"
      "acme-other/prod/main"     = "acme-other:prod:9004"
    }
  }

  override_resource {
    target = github_repository_environment.this["acme-frontend/prod"]
  }

  override_resource {
    target = github_repository_environment_deployment_policy.this["acme-frontend/prod/main"]
  }

  assert {
    condition     = output.imported_deployment_policies == { "acme-frontend/prod/main" = "acme-frontend:prod:9001" }
    error_message = "only declared patterns that exist live are imported, matched without regard to case, with the id from the live read"
  }
}

# An environment name with a colon reaches the importer as <repository>:<environment> with the colon written "??"; a policy id
# from the live read already carries it.
run "a_colon_in_an_environment_name_is_escaped" {
  command = plan

  variables {
    data_dir                 = "tests/fixtures/colon-env"
    live_environments        = ["acme-docs/team:a"]
    live_deployment_policies = { "acme-docs/team:a/main" = "acme-docs:team??a:9020" }
  }

  override_resource {
    target = github_repository_environment.this["acme-docs/team:a"]
  }

  override_resource {
    target = github_repository_environment_deployment_policy.this["acme-docs/team:a/main"]
  }

  assert {
    condition     = output.imported_environments == { "acme-docs/team:a" = "acme-docs:team??a" }
    error_message = "the colon in the environment name is written ?? in the import id"
  }

  assert {
    condition     = output.imported_deployment_policies == { "acme-docs/team:a/main" = "acme-docs:team??a:9020" }
    error_message = "the policy id is the one the live read gave"
  }
}
