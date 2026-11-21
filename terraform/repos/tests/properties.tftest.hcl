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
  data_dir     = "../tests/fixtures/base"
}

run "value_assignment" {
  command = plan

  assert {
    condition     = toset(keys(github_repository_custom_property.this)) == toset(["acme-frontend/secret_scanning", "acme-api/branch_protection"])
    error_message = "only the properties a file sets are managed"
  }

  assert {
    condition = (
      github_repository_custom_property.this["acme-api/branch_protection"].property_type == "single_select" &&
      github_repository_custom_property.this["acme-api/branch_protection"].property_value == toset(["standard"]) &&
      github_repository_custom_property.this["acme-api/branch_protection"].repository == "acme-api"
    )
    error_message = "a repository joins a branch protection ruleset by this property"
  }

  assert {
    condition     = github_repository_custom_property.this["acme-frontend/secret_scanning"].property_type == "true_false"
    error_message = "the type comes from the fallback table when there are no organisation property files"
  }
}

run "properties_come_from_the_organisation_files" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/properties-from-org"
  }

  assert {
    condition     = github_repository_custom_property.this["acme-api/tier"].property_type == "single_select"
    error_message = "a property that only the organisation's files define can be set, with the type the file gives"
  }
}

run "an_undefined_property_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-repo-unknown-property"
  }

  expect_failures = [terraform_data.rule["repository-properties-are-defined"]]
}

run "a_value_the_property_does_not_allow_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-repo-bad-property-value"
  }

  expect_failures = [terraform_data.rule["repository-property-values-are-allowed"]]
}
