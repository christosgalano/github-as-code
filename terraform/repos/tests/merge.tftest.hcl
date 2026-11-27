# The `merge:` block: one repository ruleset per file that has one, with the checks it names, Owners bypassing on a pull request only,
# and an existing ruleset taken over by import. Mocked provider: nothing talks to GitHub and nothing is applied.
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

variables {
  organization = "example-org"
}

run "a_file_with_merge_gets_its_own_ruleset" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/merge"
  }

  # A mocked provider cannot import: the override stands in for the provider's importer, which reads <repository>:<ruleset id>.
  override_resource {
    target = github_repository_ruleset.merge["acme-api"]
  }

  assert {
    condition     = output.imported_rulesets == { "acme-api" = "acme-api:91001" }
    error_message = "only a block with ruleset_id is imported, with the id <repository>:<ruleset id>"
  }

  assert {
    condition     = toset(keys(github_repository_ruleset.merge)) == toset(["acme-frontend", "acme-api"])
    error_message = "one ruleset for each repository whose file has merge:"
  }

  assert {
    condition = (
      github_repository_ruleset.merge["acme-frontend"].name == "acme-frontend: required checks" &&
      github_repository_ruleset.merge["acme-frontend"].repository == "acme-frontend" &&
      github_repository_ruleset.merge["acme-frontend"].target == "branch" &&
      github_repository_ruleset.merge["acme-frontend"].enforcement == "active"
    )
    error_message = "an active branch ruleset on the repository, named after it"
  }

  assert {
    condition     = github_repository_ruleset.merge["acme-frontend"].conditions[0].ref_name[0].include == tolist(["~DEFAULT_BRANCH"])
    error_message = "without branches:, the checks apply to the default branch"
  }

  assert {
    condition = (
      [for c in github_repository_ruleset.merge["acme-frontend"].rules[0].required_status_checks[0].required_check : c.context] == ["Build", "Unit tests"] &&
      alltrue([for c in github_repository_ruleset.merge["acme-frontend"].rules[0].required_status_checks[0].required_check : c.integration_id == 15368])
    )
    error_message = "every check is required from the App the file names (GitHub Actions is 15368)"
  }

  assert {
    condition = (
      github_repository_ruleset.merge["acme-frontend"].rules[0].required_status_checks[0].strict_required_status_checks_policy == false &&
      github_repository_ruleset.merge["acme-api"].rules[0].required_status_checks[0].strict_required_status_checks_policy == true
    )
    error_message = "up_to_date is false unless the file sets it"
  }

  assert {
    condition     = github_repository_ruleset.merge["acme-api"].conditions[0].ref_name[0].include == tolist(["~DEFAULT_BRANCH", "refs/heads/release/**"])
    error_message = "branches: replaces the default"
  }

  assert {
    condition = alltrue([
      for _, r in github_repository_ruleset.merge : length(r.bypass_actors) == 1 &&
      r.bypass_actors[0].actor_type == "OrganizationAdmin" && r.bypass_actors[0].bypass_mode == "pull_request"
    ])
    error_message = "Owners bypass on a pull request only; no team does"
  }

  assert {
    condition     = length(github_repository_ruleset.merge["acme-frontend"].rules[0]) > 0 && length(github_repository_ruleset.merge["acme-frontend"].rules[0].pull_request) == 0
    error_message = "the ruleset only adds required checks; the pull request rule is the organisation's"
  }
}

run "a_file_without_merge_has_no_ruleset" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/base"
  }

  assert {
    condition     = length(github_repository_ruleset.merge) == 0
    error_message = "no file has merge:, so no repository ruleset is planned"
  }
}

run "a_context_named_twice_stops_the_plan" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-merge-check-twice"
  }

  expect_failures = [terraform_data.rule["merge-checks-are-unique"]]
}
