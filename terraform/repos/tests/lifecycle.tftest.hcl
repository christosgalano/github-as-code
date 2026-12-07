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

variables {
  organization = "example-org"
  data_dir     = "tests/fixtures/standard"
}

run "one_repository_per_file" {
  command = plan

  assert {
    condition     = toset(keys(github_repository.this)) == toset(["acme-docs", "acme-frontend", "platform-tools", "acme-adopted"])
    error_message = "every repository file is declared, keyed by its lowercased name"
  }

  assert {
    condition     = github_repository.this["acme-adopted"].name == "Acme-Adopted"
    error_message = "GitHub is sent the name as the file spells it"
  }
}

run "create_unbound_repo_from_template" {
  command = plan

  assert {
    condition = (
      one(github_repository.this["acme-frontend"].template).owner == "example-org" &&
      one(github_repository.this["acme-frontend"].template).repository == "repository-template"
    )
    error_message = "a file without an id is created from the organisation's template repository"
  }

  assert {
    condition     = github_repository.this["acme-frontend"].auto_init == null
    error_message = "the first commit comes from the template, so there is no auto_init"
  }

  assert {
    condition     = length(github_repository.this["acme-adopted"].template) == 0
    error_message = "a repository that already exists has no template to be created from"
  }
}

run "a_new_repository_gets_the_defaults" {
  command = plan

  assert {
    condition     = github_repository.this["acme-frontend"].visibility == "private"
    error_message = "visibility comes from the file"
  }

  assert {
    condition = (
      github_repository.this["acme-frontend"].has_wiki == false &&
      github_repository.this["acme-frontend"].has_projects == false &&
      github_repository.this["acme-frontend"].delete_branch_on_merge == true &&
      github_repository.this["acme-frontend"].allow_merge_commit == false &&
      github_repository.this["acme-frontend"].allow_squash_merge == true &&
      github_repository.this["acme-frontend"].allow_rebase_merge == false &&
      github_repository.this["acme-frontend"].squash_merge_commit_title == "PR_TITLE" &&
      github_repository.this["acme-frontend"].squash_merge_commit_message == "PR_BODY" &&
      github_repository.this["acme-frontend"].has_issues == true &&
      github_repository.this["acme-frontend"].has_discussions == false &&
      github_repository.this["acme-frontend"].allow_auto_merge == true &&
      github_repository.this["acme-frontend"].allow_update_branch == true
    )
    error_message = "squash only, with the pull request's title and description, and no wiki apply"
  }

  assert {
    condition = (
      one(github_repository.this["acme-frontend"].security_and_analysis).secret_scanning[0].status == "enabled" &&
      one(github_repository.this["acme-frontend"].security_and_analysis).secret_scanning_push_protection[0].status == "enabled"
    )
    error_message = "secret scanning and push protection are on from the first minute"
  }

  assert {
    condition     = github_repository.this["acme-frontend"].archived == false
    error_message = "a file without `archived` is not archived"
  }

  assert {
    condition     = github_repository.this["acme-frontend"].archive_on_destroy == null
    error_message = "archive_on_destroy stays unset until a sandbox run shows an update keeps the merge settings"
  }
}

# A setting the organisation enforces is not sent: GitHub refuses the write even of the same value, after it has created the
# repository. The override stands in for what GitHub gives a repository the root sends nothing for; a value the root sends wins
# over it, so the plan shows which was sent.
run "a_setting_the_organisation_enforces_is_not_sent" {
  command = plan

  variables {
    data_dir = "tests/fixtures/org-enforces"
  }

  override_resource {
    target          = github_repository.this["acme-frontend"]
    override_during = plan
    values          = { allow_forking = false, web_commit_signoff_required = true }
  }

  override_resource {
    target          = github_repository.this["acme-site"]
    override_during = plan
    values          = { allow_forking = false, web_commit_signoff_required = true }
  }

  assert {
    condition = (
      github_repository.this["acme-frontend"].web_commit_signoff_required == true &&
      github_repository.this["acme-frontend"].allow_forking == false
    )
    error_message = "a private repository is sent neither sign-off nor forking while the organisation enforces both, whatever its file says"
  }

  assert {
    condition = (
      github_repository.this["acme-site"].allow_forking == true &&
      github_repository.this["acme-site"].web_commit_signoff_required == true
    )
    error_message = "a public repository is sent its forking setting, which the organisation's private forking setting does not cover; sign-off is still not sent"
  }
}

# Without secret_protection in org/organization.yaml (here: no file), GitHub refuses secret scanning and push protection on a private
# repository, so a new one is created without them; a public one gets them, free.
run "without_secret_protection_only_a_public_repository_gets_secret_scanning" {
  command = plan

  variables {
    data_dir = "tests/fixtures/org-enforces"
  }

  assert {
    condition     = length(github_repository.this["acme-frontend"].security_and_analysis) == 0
    error_message = "a private repository is created without security_and_analysis when the organisation has no Secret Protection"
  }

  assert {
    condition = (
      one(github_repository.this["acme-site"].security_and_analysis).secret_scanning[0].status == "enabled" &&
      one(github_repository.this["acme-site"].security_and_analysis).secret_scanning_push_protection[0].status == "enabled"
    )
    error_message = "a public repository gets secret scanning and push protection whatever the organisation's licence"
  }
}

run "a_setting_the_organisation_leaves_to_the_repository_is_sent" {
  command = plan

  variables {
    data_dir = "tests/fixtures/org-allows"
  }

  override_resource {
    target          = github_repository.this["acme-frontend"]
    override_during = plan
    values          = { allow_forking = true, web_commit_signoff_required = false }
  }

  assert {
    condition = (
      github_repository.this["acme-frontend"].web_commit_signoff_required == true &&
      github_repository.this["acme-frontend"].allow_forking == false
    )
    error_message = "where the organisation enforces neither, a new repository is sent the defaults: sign-off on and no forking"
  }
}

run "without_the_organisation_settings_neither_is_sent" {
  command = plan

  override_resource {
    target          = github_repository.this["acme-frontend"]
    override_during = plan
    values          = { allow_forking = true, web_commit_signoff_required = false }
  }

  assert {
    condition = (
      github_repository.this["acme-frontend"].web_commit_signoff_required == false &&
      github_repository.this["acme-frontend"].allow_forking == true
    )
    error_message = "without config/org/settings.yaml the root cannot tell what the organisation enforces, so it sends neither"
  }
}

run "a_file_can_override_the_defaults" {
  command = plan

  variables {
    data_dir = "tests/fixtures/overrides"
  }

  assert {
    condition = (
      github_repository.this["acme-wiki"].has_wiki == true &&
      github_repository.this["acme-wiki"].visibility == "internal" &&
      github_repository.this["acme-wiki"].description == "Documentation site for Acme" &&
      github_repository.this["acme-wiki"].topics == toset(["docs"])
    )
    error_message = "settings, visibility, description, and topics from the file win"
  }

  assert {
    condition     = github_repository.this["acme-quiet"].has_issues == false && github_repository.this["acme-quiet"].allow_merge_commit == false
    error_message = "a repository that overrides one setting keeps the other defaults"
  }
}

run "create_platform_repo_from_template" {
  command = plan

  assert {
    condition     = contains(keys(github_repository.this), "platform-tools") && length(github_repository.this["platform-tools"].template) == 1
    error_message = "a repository owned by the platform team, granted to it alone, is created from the template"
  }
}

run "a_repository_without_actions_needs_no_scan_property" {
  command = plan

  assert {
    condition = (
      one(github_repository.this["acme-docs"].security_and_analysis).secret_scanning[0].status == "enabled" &&
      one(github_repository.this["acme-docs"].security_and_analysis).secret_scanning_push_protection[0].status == "enabled"
    )
    error_message = "GitHub's secret scanning and push protection are on without Actions too"
  }
}

# The creation rules hold for a file without an id. A repository that exists is held to the policy, not to these.
run "an_unknown_setting_is_refused" {
  command = plan

  variables {
    data_dir = "tests/fixtures/bad-setting"
  }

  expect_failures = [terraform_data.rule["settings-are-known"]]
}

run "another_default_branch_is_refused" {
  command = plan

  variables {
    data_dir = "tests/fixtures/default-branch"
  }

  expect_failures = [terraform_data.rule["settings-are-known"]]
}

run "without_a_template_repository_a_new_repository_starts_with_an_initial_commit" {
  command = plan

  variables {
    data_dir = "tests/fixtures/no-template"
  }

  assert {
    condition = (
      github_repository.this["acme-docs"].auto_init == true &&
      length(github_repository.this["acme-docs"].template) == 0
    )
    error_message = "with no config/template-repository.yaml a new repository is created with auto_init and from no template"
  }
}

run "a_new_repository_needs_an_owner_team" {
  command = plan

  variables {
    data_dir = "tests/fixtures/no-team"
  }

  expect_failures = [terraform_data.rule["new-repository-has-an-owner-team"]]
}

run "a_new_repository_with_actions_needs_the_secret_scan" {
  command = plan

  variables {
    data_dir = "tests/fixtures/no-scan"
  }

  expect_failures = [terraform_data.rule["new-repository-with-actions-has-the-secret-scan"]]
}

run "a_new_repository_needs_platform_admin" {
  command = plan

  variables {
    data_dir = "tests/fixtures/no-platform-admin"
  }

  expect_failures = [terraform_data.rule["new-repository-grants-platform-admin"]]
}

run "an_existing_repository_is_not_held_to_the_creation_rules" {
  command = plan

  variables {
    data_dir = "tests/fixtures/adopted-no-platform-admin"
  }

  assert {
    condition     = contains(keys(github_repository.this), "acme-bound") && length(github_repository.this["acme-bound"].template) == 0
    error_message = "a file with an id exists already: no template, no platform admin or secret scan property needed to plan it"
  }
}
