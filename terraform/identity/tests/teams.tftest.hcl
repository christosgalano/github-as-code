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

run "membership_is_declared_by_the_member" {
  command = plan

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-developers"].members : m.username]) ==
      toset(["example-lead", "example-dev-1"])
    )
    error_message = "the developers team is the members whose files name it"
  }

  assert {
    condition     = [for m in github_team_members.this["acme-web-developers"].members : m.role if m.username == "example-lead"] == ["member"]
    error_message = "the team role comes from the member file; a team's lead is a member in GitHub"
  }

  assert {
    condition     = length(github_team_members.this["acme-web-qa"].members) == 2
    error_message = "a team with two member files has two members"
  }
}

run "team_members_are_lowercase_as_github_returns_them" {
  command = plan

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-qa"].members : m.username]) ==
      toset(["example-qa-1", "example-mixed-case"])
    )
    error_message = "a login with capitals is sent in lowercase to the team"
  }
}

run "an_active_member_gets_the_team" {
  command = plan

  assert {
    condition     = contains([for m in github_team_members.this["acme-web-developers"].members : m.username], "example-dev-1")
    error_message = "a member who has accepted is in the team their file names"
  }
}

run "a_pending_invitee_gets_no_team" {
  command = plan

  variables {
    active_members = ["example-lead", "example-qa-1", "example-mixed-case"]
  }

  assert {
    condition     = contains(keys(github_membership.this), "example-dev-1")
    error_message = "the invitation is planned"
  }

  assert {
    condition     = [for m in github_team_members.this["acme-web-developers"].members : m.username] == ["example-lead"]
    error_message = "the team holds only the active member until the invitee accepts"
  }
}

run "a_team_of_pending_invitees_keeps_the_team_and_has_no_members_resource" {
  command = plan

  variables {
    active_members = ["example-lead"]
  }

  assert {
    condition     = contains(keys(github_team.this), "acme-web-qa") && !contains(keys(github_team_members.this), "acme-web-qa")
    error_message = "the team exists; the provider needs a member to manage its members, so none is planned until one is active"
  }

  assert {
    condition     = contains(keys(github_team_members.this), "acme-web-developers")
    error_message = "a team with an active member still has its members"
  }
}

run "notification_setting_defaults_on_and_can_be_turned_off" {
  command = plan

  assert {
    condition     = github_team.this["acme-web-qa"].notification_setting == "notifications_disabled"
    error_message = "a team file can turn notifications off"
  }

  assert {
    condition     = github_team.this["acme-web-leads"].notification_setting == "notifications_enabled"
    error_message = "notifications are on unless the file says otherwise"
  }
}

run "an_ignored_team_can_still_have_its_members_managed" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/ignored-team"
  }

  # The ignored team holds the security manager role, which is why it is ignored.
  override_data {
    target = data.github_organization_roles.this[0]
    values = {
      roles = [{ role_id = 138, name = "security_manager", base_role = "read", description = "", permissions = [], source = "Predefined" }]
    }
  }

  assert {
    condition     = contains(keys(github_team.this), "acme-security") && contains(keys(github_team_members.this), "acme-security")
    error_message = "ignoring a team only keeps its repository grants alone"
  }
}
