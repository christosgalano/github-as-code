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

variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
  data_dir       = "../tests/fixtures/base"
}

run "base_entities_are_loaded" {
  command = plan

  assert {
    condition     = toset(keys(github_membership.this)) == toset(["example-lead", "example-dev-1", "example-qa-1", "example-mixed-case"])
    error_message = "one membership per member file"
  }

  assert {
    condition     = toset(keys(github_team.this)) == toset(["acme-web-developers", "acme-web-leads", "acme-web-qa"])
    error_message = "one team per team file"
  }
}

run "an_invitee_gets_the_membership_and_nothing_else" {
  command = plan

  variables {
    active_members = ["example-lead"]
  }

  assert {
    condition     = contains(keys(github_membership.this), "example-dev-1") && github_membership.this["example-dev-1"].username == "example-dev-1"
    error_message = "a member file whose person has not accepted still plans the membership: that is the invitation"
  }

  assert {
    condition     = !contains(flatten([for t in github_team_members.this : [for m in t.members : m.username]]), "example-dev-1")
    error_message = "and no team until they accept"
  }
}

run "the_membership_is_keyed_in_lowercase" {
  command = plan

  assert {
    condition     = github_membership.this["example-mixed-case"].username == "Example-Mixed-Case"
    error_message = "renaming a file only to change its case changes nothing, and GitHub gets the login as the file spells it"
  }
}

run "the_organisation_role_comes_from_the_file" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-team-maintainer-not-owner"
  }

  assert {
    condition     = [for m in github_team_members.this["acme-web-developers"].members : m.role if m.username == "example-lead"] == ["maintainer"]
    error_message = "a maintainer role in a member file reaches GitHub; the policy, not Terraform, keeps it to Owners"
  }
}
