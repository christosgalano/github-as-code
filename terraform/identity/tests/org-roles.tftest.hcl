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

# Organisation roles: a team's file or a person's file names the roles it holds, looked up by name.
variables {
  organization   = "example-org"
  active_members = ["example-lead", "example-dev-1", "example-dev-2", "example-qa-1", "example-mixed-case", "example-sec"]
  data_dir       = "../tests/fixtures/org-roles"
}

run "a_team_and_a_person_hold_roles_by_name" {
  command = plan

  override_data {
    target = data.github_organization_roles.this[0]
    values = {
      roles = [
        { role_id = 138, name = "security_manager", base_role = "read", description = "", permissions = [], source = "Predefined" },
        { role_id = 8136, name = "all_repo_admin", base_role = "admin", description = "", permissions = [], source = "Predefined" },
      ]
    }
  }

  assert {
    condition     = keys(github_organization_role_team.this) == ["security_manager/acme-security"] && github_organization_role_team.this["security_manager/acme-security"].role_id == 138
    error_message = "the team holds the role its file names, by the role's id"
  }

  assert {
    condition     = keys(github_organization_role_user.this) == ["all_repo_admin/example-qa-1"] && github_organization_role_user.this["all_repo_admin/example-qa-1"].role_id == 8136
    error_message = "an active person holds the role their file names"
  }
}

# A person who has not accepted yet cannot hold an organisation role: the assignment fails. It follows on the first run after acceptance.
run "a_pending_person_holds_no_role_yet" {
  command = plan

  variables {
    active_members = ["example-lead"]
  }

  override_data {
    target = data.github_organization_roles.this[0]
    values = {
      roles = [
        { role_id = 138, name = "security_manager", base_role = "read", description = "", permissions = [], source = "Predefined" },
        { role_id = 8136, name = "all_repo_admin", base_role = "admin", description = "", permissions = [], source = "Predefined" },
      ]
    }
  }

  assert {
    condition     = length(github_organization_role_user.this) == 0
    error_message = "no role for a person who is still an invitee"
  }

  assert {
    condition     = contains(keys(github_membership.this), "example-qa-1")
    error_message = "the invitation itself is planned"
  }

  assert {
    condition     = keys(github_organization_role_team.this) == ["security_manager/acme-security"]
    error_message = "a team's role does not wait for anyone"
  }
}

run "no_role_lookup_without_a_role" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/base"
  }

  assert {
    condition     = length(data.github_organization_roles.this) == 0 && length(github_organization_role_team.this) == 0
    error_message = "no file names a role: the App is not asked to list them"
  }
}

run "an_unknown_role_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-org-role-unknown"
  }

  override_data {
    target = data.github_organization_roles.this[0]
    values = {
      roles = [
        { role_id = 138, name = "security_manager", base_role = "read", description = "", permissions = [], source = "Predefined" },
      ]
    }
  }

  expect_failures = [terraform_data.rule["organisation-roles-are-known"]]
}
