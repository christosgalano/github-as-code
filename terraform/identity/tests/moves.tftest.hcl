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

# Moving a member to another team, or out of one, is editing their own file. Starting from the base set, example-dev-1 moves from the
# developers to QA and Example-Mixed-Case leaves QA: the plan holds only those two membership changes. Every member, every team and
# every other team's members stay as they were, with the same settings.
variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
  data_dir       = "../tests/fixtures/base"
}

run "apply_the_base" {
  command = apply
}

run "a_move_and_a_removal_change_only_those_memberships" {
  command = plan

  variables {
    data_dir = "tests/fixtures/team-moves"
  }

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-developers"].members : m.username]) == toset(["example-lead"]) &&
      toset([for m in github_team_members.this["acme-web-qa"].members : m.username]) == toset(["example-qa-1", "example-dev-1"])
    )
    error_message = "example-dev-1 leaves the developers and joins QA; Example-Mixed-Case leaves QA"
  }

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-leads"].members : "${m.username}/${m.role}"]) == toset(["example-lead/member"]) &&
      toset([for m in github_team_members.this["acme-web-developers"].members : m.role]) == toset(["member"]) &&
      toset([for m in github_team_members.this["acme-web-qa"].members : m.role]) == toset(["member"])
    )
    error_message = "a team nobody joined or left keeps its members, and everyone keeps their role"
  }

  assert {
    condition     = toset(keys(github_team_members.this)) == toset(["acme-web-developers", "acme-web-leads", "acme-web-qa"])
    error_message = "no team's members resource is added or removed"
  }

  assert {
    condition = (
      toset(keys(github_membership.this)) == toset(run.apply_the_base.member_logins) &&
      alltrue([for k, m in github_membership.this : m.role == "member"]) &&
      github_membership.this["example-mixed-case"].username == "Example-Mixed-Case"
    )
    error_message = "every organisation membership stays as it was: leaving a team is not leaving the organisation"
  }

  assert {
    condition = (
      toset(keys(github_team.this)) == toset(["acme-web-developers", "acme-web-leads", "acme-web-qa"]) &&
      github_team.this["acme-web-qa"].notification_setting == "notifications_disabled" &&
      github_team.this["acme-web-developers"].name == "Acme Web Developers"
    )
    error_message = "no team is added, removed or changed"
  }

  assert {
    condition     = length(github_organization_role_team.this) == 0 && length(github_organization_role_user.this) == 0
    error_message = "no organisation role is planned"
  }
}
