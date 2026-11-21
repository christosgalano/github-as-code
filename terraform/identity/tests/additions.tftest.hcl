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

# Adding things is adding files. Starting from the base set and adding a member and a team must only add: everything that was there
# stays, with the same settings.
variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
  data_dir       = "../tests/fixtures/base"
}

run "apply_the_base" {
  command = apply
}

run "add_files_only" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/plus-additions"
  }

  assert {
    condition     = length(setsubtract(toset(run.apply_the_base.member_logins), toset(keys(github_membership.this)))) == 0
    error_message = "no member went away"
  }

  assert {
    condition     = contains(keys(github_membership.this), "example-dev-2") && contains(keys(github_team.this), "acme-data-developers")
    error_message = "the new member and the new team are planned"
  }

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-developers"].members : m.username]) ==
      toset(["example-lead", "example-dev-1", "example-dev-2"])
    )
    error_message = "an existing team gains the new member without losing anyone"
  }
}
