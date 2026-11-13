# The backstop rules: each case is a small set of files that breaks one, and the plan must fail on it.
mock_provider "github" {}

variables {
  organization = "example-org"
}

run "repository_grants_an_unknown_team" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-repo-unknown-team"
  }
  expect_failures = [terraform_data.rule["repository-grants-known-teams"]]
}

run "member_joins_an_unknown_team" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-member-unknown-team"
  }
  expect_failures = [terraform_data.rule["member-joins-known-teams"]]
}

run "file_name_differs_from_the_key_inside" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-file-name-mismatch"
  }
  expect_failures = [terraform_data.rule["file-name-is-the-key"]]
}

run "team_has_no_members" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-team-without-members"
  }
  expect_failures = [terraform_data.rule["team-has-members"]]
}

run "repository_sets_a_property_the_organisation_does_not_define" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-repo-unknown-property"
  }
  expect_failures = [terraform_data.rule["repository-properties-are-defined"]]
}

run "an_ignored_team_needs_a_reason" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-ignored-team-no-reason"
  }
  expect_failures = [terraform_data.rule["ignored-team-is-valid"]]
}

run "an_ignored_team_cannot_be_granted_by_a_repository" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-ignored-team-is-granted"
  }
  expect_failures = [terraform_data.rule["ignored-team-is-valid"]]
}

run "repository_sets_a_value_the_property_does_not_allow" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-repo-bad-property-value"
  }
  expect_failures = [terraform_data.rule["repository-property-values-are-allowed"]]
}
