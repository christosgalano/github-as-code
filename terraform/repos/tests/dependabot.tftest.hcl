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

# Dependabot alerts and security updates: managed only for a repository whose file has `dependabot:`, and updates only after alerts.
variables {
  organization = "example-org"
}

run "a_repository_that_opts_in_has_the_resources_it_asks_for" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/dependabot"
  }

  assert {
    condition     = toset(keys(github_repository_vulnerability_alerts.this)) == toset(["acme-frontend", "acme-api"])
    error_message = "alerts for each repository whose file asks for them"
  }

  assert {
    condition     = toset(keys(github_repository_dependabot_security_updates.this)) == toset(["acme-frontend"])
    error_message = "security updates only where the file asks for them"
  }

  assert {
    condition = (
      github_repository_vulnerability_alerts.this["acme-frontend"].enabled == true &&
      github_repository_dependabot_security_updates.this["acme-frontend"].enabled == true &&
      github_repository_dependabot_security_updates.this["acme-frontend"].repository == "acme-frontend"
    )
    error_message = "both are switched on, on the repository the file names"
  }
}

run "a_repository_without_the_field_is_left_alone" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/base"
  }

  assert {
    condition     = length(github_repository_vulnerability_alerts.this) == 0 && length(github_repository_dependabot_security_updates.this) == 0
    error_message = "no file has dependabot:, so nothing is managed and the adoption plan shows no change"
  }
}

run "security_updates_without_alerts_stop_the_plan" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-dependabot-updates-without-alerts"
  }

  expect_failures = [terraform_data.rule["dependabot-updates-need-alerts"]]
}

# Taking `dependabot:` away again. From the applied opt-in, a file that keeps only `alerts` keeps the alerts and loses the security
# updates, and a file without the field loses both: the plan holds no Dependabot resource for it, so the next apply switches it off.
run "apply_the_opt_in" {
  command = apply

  variables {
    data_dir = "../tests/fixtures/dependabot"
  }
}

run "alerts_only_plans_no_security_updates" {
  command = plan

  variables {
    data_dir = "tests/fixtures/dependabot-alerts-only"
  }

  assert {
    condition     = toset(keys(github_repository_vulnerability_alerts.this)) == toset(["acme-frontend"])
    error_message = "acme-frontend keeps its alerts; acme-api, whose file no longer has dependabot:, has none"
  }

  assert {
    condition     = length(github_repository_dependabot_security_updates.this) == 0
    error_message = "a file with alerts only plans no security updates resource"
  }

  assert {
    condition     = toset(keys(github_repository.this)) == toset(["acme-frontend", "acme-api"])
    error_message = "removing the field removes the feature, not the repository"
  }
}

run "removing_the_field_plans_no_dependabot_resource" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/base"
  }

  assert {
    condition     = length(github_repository_vulnerability_alerts.this) == 0 && length(github_repository_dependabot_security_updates.this) == 0
    error_message = "no file has dependabot: any more, so neither resource is planned for any repository"
  }
}
