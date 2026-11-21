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

# A file with an id is bound to the repository it means: the name must still resolve to that id. A file without one may be created
# (lifecycle.tftest.hcl). A name that no longer exists at all fails the read of the repository, which a mocked provider cannot show.
variables {
  organization = "example-org"
  data_dir     = "../tests/fixtures/base"
}

run "a_name_that_resolves_to_the_file_id_passes" {
  command = plan

  assert {
    condition     = toset(keys(data.github_repository.bound)) == toset(["acme-frontend", "acme-api"])
    error_message = "every repository file with an id is checked"
  }
}

run "name_resolves_to_other_id_fails" {
  command = plan

  override_data {
    target = data.github_repository.bound["acme-api"]
    values = { repo_id = 999999 }
  }

  expect_failures = [data.github_repository.bound["acme-api"]]
}

run "an_unbound_file_is_not_looked_up" {
  command = plan

  variables {
    data_dir = "tests/fixtures/standard"
  }

  assert {
    condition     = toset(keys(data.github_repository.bound)) == toset(["acme-adopted"])
    error_message = "a file without an id may be created, so there is nothing to resolve"
  }
}

run "the_file_name_is_the_name" {
  command = plan

  variables {
    data_dir = "tests/fixtures/file-name-mismatch"
  }

  expect_failures = [terraform_data.rule["file-name-is-the-key"]]
}
