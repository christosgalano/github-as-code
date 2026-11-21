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

# An archived repository is read-only. The root reconciles `archived` and nothing else; the policy refuses a change that sets
# `archived: true` together with others, and Dependabot or environments on an archived repository (archived-repository-has-no-dependabot).
variables {
  organization = "example-org"
  data_dir     = "tests/fixtures/archived"
}

run "archived_repo_has_no_env_or_dependabot_resources" {
  command = plan

  assert {
    condition     = github_repository.this["acme-old"].archived == true
    error_message = "the file archives the repository"
  }

  assert {
    condition     = length(github_repository_environment.this) == 0 && length(github_repository_vulnerability_alerts.this) == 0 && length(github_repository_dependabot_security_updates.this) == 0
    error_message = "a file that lists none of them plans none of them"
  }

  assert {
    condition     = contains(keys(data.github_repository.bound), "acme-old")
    error_message = "an archived repository stays bound to its id"
  }
}
