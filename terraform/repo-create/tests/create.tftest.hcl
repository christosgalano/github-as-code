# Tested against a mocked provider: nothing talks to GitHub and nothing is created.
mock_provider "github" {}

variables {
  organization = "example-org"
  data_dir     = "../access/tests/fixtures/base"
}

run "nothing_new_creates_nothing" {
  command = plan

  assert {
    condition     = length(github_repository.this) == 0 && length(github_branch_default.this) == 0
    error_message = "with no new repositories nothing is created"
  }
}

run "a_new_repository_gets_the_defaults" {
  command = plan

  variables {
    new_repos = ["acme-frontend"]
  }

  assert {
    condition     = toset(keys(github_repository.this)) == toset(["acme-frontend"])
    error_message = "only the named repository is created, not every file"
  }

  assert {
    condition     = github_repository.this["acme-frontend"].visibility == "private"
    error_message = "visibility comes from the file"
  }

  assert {
    condition = (
      github_repository.this["acme-frontend"].has_wiki == false &&
      github_repository.this["acme-frontend"].has_projects == false &&
      github_repository.this["acme-frontend"].delete_branch_on_merge == true &&
      github_repository.this["acme-frontend"].allow_merge_commit == true &&
      github_repository.this["acme-frontend"].allow_squash_merge == true &&
      github_repository.this["acme-frontend"].allow_rebase_merge == true &&
      github_repository.this["acme-frontend"].allow_forking == false &&
      github_repository.this["acme-frontend"].squash_merge_commit_title == "COMMIT_OR_PR_TITLE" &&
      github_repository.this["acme-frontend"].squash_merge_commit_message == "COMMIT_MESSAGES" &&
      github_repository.this["acme-frontend"].web_commit_signoff_required == true &&
      github_repository.this["acme-frontend"].has_issues == true &&
      github_repository.this["acme-frontend"].has_discussions == false &&
      github_repository.this["acme-frontend"].allow_auto_merge == true &&
      github_repository.this["acme-frontend"].allow_update_branch == true &&
      github_repository.this["acme-frontend"].vulnerability_alerts == true
    )
    error_message = "all three merge methods, GitHub's squash title and message, no forking, no wiki, and sign-off apply"
  }

  assert {
    condition = (
      one(github_repository.this["acme-frontend"].security_and_analysis).secret_scanning[0].status == "enabled" &&
      one(github_repository.this["acme-frontend"].security_and_analysis).secret_scanning_push_protection[0].status == "enabled"
    )
    error_message = "secret scanning and push protection are on from the first minute"
  }

  assert {
    condition     = github_branch_default.this["acme-frontend"].branch == "main"
    error_message = "the default branch is main"
  }

  assert {
    condition = (
      github_actions_repository_permissions.this["acme-frontend"].enabled == true &&
      github_actions_repository_permissions.this["acme-frontend"].allowed_actions == "selected" &&
      one(github_actions_repository_permissions.this["acme-frontend"].allowed_actions_config).github_owned_allowed == true &&
      one(github_actions_repository_permissions.this["acme-frontend"].allowed_actions_config).verified_allowed == true
    )
    error_message = "Actions is on with selected actions, so the organisation's required workflow can run"
  }

  assert {
    condition     = github_repository.this["acme-frontend"].archive_on_destroy == true
    error_message = "a destroy would archive, never delete"
  }
}

run "a_file_can_override_the_defaults" {
  command = plan

  variables {
    data_dir  = "tests/fixtures/overrides"
    new_repos = ["acme-wiki", "acme-quiet"]
  }

  assert {
    condition = (
      github_repository.this["acme-wiki"].has_wiki == true &&
      github_repository.this["acme-wiki"].allow_forking == false &&
      github_repository.this["acme-wiki"].visibility == "internal" &&
      github_repository.this["acme-wiki"].description == "Documentation site for Acme" &&
      github_repository.this["acme-wiki"].topics == toset(["docs"])
    )
    error_message = "settings, visibility, description, and topics from the file win"
  }

  assert {
    condition     = github_actions_repository_permissions.this["acme-wiki"].allowed_actions == "all"
    error_message = "the Actions policy can be overridden"
  }

  assert {
    condition     = github_repository.this["acme-quiet"].has_wiki == false
    error_message = "a repository that overrides nothing else keeps the other defaults"
  }

  assert {
    condition     = github_actions_repository_permissions.this["acme-quiet"].enabled == false
    error_message = "Actions can be turned off"
  }
}

run "a_new_repository_needs_a_file" {
  command = plan

  variables {
    new_repos = ["acme-ghost"]
  }

  expect_failures = [terraform_data.rule["new-repository-has-a-file"]]
}

run "an_unknown_setting_is_refused" {
  command = plan

  variables {
    data_dir  = "tests/fixtures/bad-setting"
    new_repos = ["acme-api"]
  }

  expect_failures = [terraform_data.rule["settings-are-known"]]
}

# The default branch is the one the initial commit creates: another one would not exist in the new repository.
run "another_default_branch_is_refused" {
  command = plan

  variables {
    data_dir  = "tests/fixtures/default-branch"
    new_repos = ["acme-api"]
  }

  expect_failures = [terraform_data.rule["settings-are-known"]]
}

run "a_new_repository_starts_with_an_initial_commit_only" {
  command = plan

  variables {
    new_repos = ["acme-frontend"]
  }

  assert {
    condition     = github_repository.this["acme-frontend"].auto_init == true && length(github_repository.this["acme-frontend"].template) == 0
    error_message = "the repository starts with GitHub's initial commit, not from a template"
  }
}

run "a_new_repository_needs_an_owner_team" {
  command = plan

  variables {
    data_dir  = "tests/fixtures/no-team"
    new_repos = ["acme-orphan"]
  }

  expect_failures = [terraform_data.rule["owner-team-is-set"]]
}

run "a_new_repository_needs_the_secret_scan" {
  command = plan

  variables {
    data_dir  = "tests/fixtures/no-scan"
    new_repos = ["acme-open"]
  }

  expect_failures = [terraform_data.rule["new-repository-has-the-secret-scan"]]
}
