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

# A file with an id is bound to the account it means: the login must still resolve to that id.
variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
  data_dir       = "../tests/fixtures/base"
}

run "a_login_that_resolves_to_the_file_id_passes" {
  command = plan

  assert {
    condition     = toset(keys(data.github_user.bound)) == toset(["members/example-lead", "members/example-dev-1", "members/example-qa-1", "members/Example-Mixed-Case", "externals/example-vendor-1"])
    error_message = "every member and external file with an id is checked, and the key names the file"
  }
}

run "login_resolves_to_other_id_fails" {
  command = plan

  override_data {
    target = data.github_user.bound["members/example-lead"]
    values = { id = "999999" }
  }

  expect_failures = [data.github_user.bound["members/example-lead"]]
}

run "an_external_login_that_resolves_to_another_id_fails" {
  command = plan

  override_data {
    target = data.github_user.bound["externals/example-vendor-1"]
    values = { id = "999999" }
  }

  expect_failures = [data.github_user.bound["externals/example-vendor-1"]]
}

run "a_file_without_an_id_skips_the_check" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/member-without-id"
  }

  assert {
    condition     = !contains(keys(data.github_user.bound), "members/example-dev-1") && contains(keys(data.github_user.bound), "members/example-lead")
    error_message = "a file with no id is not looked up; the others still are"
  }

  assert {
    condition     = contains(keys(github_membership.this), "example-dev-1")
    error_message = "the member without an id is still managed"
  }
}

# The id, not the spelling, binds a file to its account: a login GitHub spells in another case than the file still resolves, and the
# membership is keyed by the login in lowercase, which is GitHub's login in lowercase too. Keeping the file's spelling canonical is the
# sync's and the policy's job, not this root's.
run "a_login_github_spells_in_another_case_is_keyed_by_its_lowercase_login" {
  command = plan

  override_data {
    target = data.github_user.bound["members/Example-Mixed-Case"]
    values = { id = "1001", login = "example-MIXED-case" }
  }

  assert {
    condition     = contains(keys(github_membership.this), lower(data.github_user.bound["members/Example-Mixed-Case"].login))
    error_message = "the plan's key is the canonical login in lowercase"
  }
}
