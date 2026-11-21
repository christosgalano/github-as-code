# The root is tested against a mocked GitHub provider: nothing talks to GitHub and nothing is applied.
# Every login in the fixtures is an active member unless a run says otherwise, and resolves to the id its file carries.
mock_provider "github" {}

override_data {
  target = data.github_user.bound["members/example-lead"]
  values = { id = "1003" }
}

override_data {
  target = data.github_user.bound["members/example-dev-1"]
  values = { id = "1002" }
}

override_data {
  target = data.github_user.bound["members/example-dev-2"]
  values = { id = "1008" }
}

override_data {
  target = data.github_user.bound["members/example-qa-1"]
  values = { id = "1004" }
}

override_data {
  target = data.github_user.bound["members/Example-Mixed-Case"]
  values = { id = "1001" }
}

override_data {
  target = data.github_user.bound["members/example-sec"]
  values = { id = "1006" }
}

override_data {
  target = data.github_user.bound["externals/example-vendor-1"]
  values = { id = "1005" }
}

override_data {
  target = data.github_user.bound["externals/Example-Vendor-2"]
  values = { id = "1009" }
}

# The backstop rules: each case is a small set of files that breaks one, and the plan must fail on it.
variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
}

run "member_joins_an_unknown_team" {
  command = plan
  variables {
    data_dir = "../tests/fixtures/invalid-member-unknown-team"
  }
  expect_failures = [terraform_data.rule["member-joins-known-teams"]]
}

run "file_name_differs_from_the_key_inside" {
  command = plan
  variables {
    data_dir = "../tests/fixtures/invalid-file-name-mismatch"
  }
  override_data {
    target = data.github_user.bound["members/example-lead"]
    values = { id = "1007" }
  }
  expect_failures = [terraform_data.rule["file-name-is-the-key"]]
}

# The same login in another case is still another file name: the key is the file name in lowercase, and the login GitHub is sent is
# the file's spelling, so the two must agree to the letter.
run "a_login_in_another_case_than_its_file_name_is_refused" {
  command = plan
  variables {
    data_dir = "tests/fixtures/invalid-login-case-differs-from-file-name"
  }
  expect_failures = [terraform_data.rule["file-name-is-the-key"]]
}

run "team_has_no_members" {
  command = plan
  variables {
    data_dir = "../tests/fixtures/invalid-team-without-members"
  }
  expect_failures = [terraform_data.rule["team-has-members"]]
}

run "an_ignored_team_needs_a_reason" {
  command = plan
  variables {
    data_dir = "../tests/fixtures/invalid-ignored-team-no-reason"
  }
  expect_failures = [terraform_data.rule["ignored-team-is-valid"]]
}

run "an_ignored_team_cannot_be_granted_by_a_repository" {
  command = plan
  variables {
    data_dir = "../tests/fixtures/invalid-ignored-team-is-granted"
  }
  expect_failures = [terraform_data.rule["ignored-team-is-valid"]]
}

# An empty member list means the members could not be read; believing it would plan the removal of every team membership.
run "an_empty_member_list_is_refused" {
  command = plan
  variables {
    data_dir       = "../tests/fixtures/base"
    active_members = []
  }
  expect_failures = [var.active_members]
}
