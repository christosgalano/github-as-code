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

# What the root changes on an existing repository: the name and `archived`, and nothing else. Applied against the mocked provider
# (nothing real is created), so that the plans that follow have a state to compare with.
variables {
  organization = "example-org"
  data_dir     = "tests/fixtures/lifecycle-a"
}

run "create_the_repository" {
  command = apply

  assert {
    condition     = github_repository.this["acme-docs"].description == "Docs A" && github_repository.this["acme-docs"].visibility == "private"
    error_message = "the repository is created from its file"
  }
}

run "only_name_and_archived_reconciled" {
  command = plan

  variables {
    data_dir = "tests/fixtures/lifecycle-b"
  }

  assert {
    condition     = github_repository.this["acme-docs"].description == "Docs A"
    error_message = "a description changed in the file is not applied: the owning team sets it"
  }

  assert {
    condition     = github_repository.this["acme-docs"].visibility == "private"
    error_message = "visibility stays an Owner's step in GitHub"
  }

  assert {
    condition = (
      github_repository.this["acme-docs"].has_wiki == false &&
      github_repository.this["acme-docs"].allow_merge_commit == false &&
      length(github_repository.this["acme-docs"].topics) == 0
    )
    error_message = "settings and topics changed in the file are not applied to an existing repository"
  }

  assert {
    condition     = one(github_repository.this["acme-docs"].security_and_analysis).secret_scanning[0].status == "enabled"
    error_message = "security_and_analysis is left as it is"
  }
}

run "archived_is_reconciled" {
  command = plan

  variables {
    data_dir = "tests/fixtures/lifecycle-archived"
  }

  assert {
    condition     = github_repository.this["acme-docs"].archived == true
    error_message = "archived: true in the file archives the repository"
  }

  assert {
    condition     = github_repository.this["acme-docs"].description == "Docs A" && github_repository.this["acme-docs"].visibility == "private"
    error_message = "archiving changes nothing else"
  }
}
