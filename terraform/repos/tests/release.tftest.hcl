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

# The whole-resource `removed` block of released.tf stands in the configuration all the time. With nothing at its address it must change
# nothing: applying and planning again leaves the environments as they were.
variables {
  organization = "example-org"
  data_dir     = "../tests/fixtures/environments"
}

run "apply_with_the_standing_removed_block" {
  command = apply
}

run "the_standing_removed_block_changes_nothing" {
  command = plan

  assert {
    condition     = toset(keys(github_repository_environment.this)) == toset(["acme-frontend/dev", "acme-frontend/staging", "acme-frontend/prod"])
    error_message = "the environments are still managed: nothing was released"
  }
}
