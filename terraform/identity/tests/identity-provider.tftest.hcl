# Membership from the identity provider (Enterprise Managed Users), against a mocked GitHub provider. The member files of the
# invalid case carry ids, so the logins resolve to them.
mock_provider "github" {
  mock_data "github_external_groups" {
    defaults = {
      external_groups = [
        { group_id = 101, group_name = "Acme Web Developers", updated_at = "2026-01-01T00:00:00Z" },
        { group_id = 102, group_name = "Acme Web Leads", updated_at = "2026-01-01T00:00:00Z" },
      ]
    }
  }
}

override_data {
  target = data.github_user.bound["members/example-lead"]
  values = { id = "1003" }
}

override_data {
  target = data.github_user.bound["members/example-dev-1"]
  values = { id = "1002" }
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
  target = data.github_user.bound["externals/example-vendor-1"]
  values = { id = "1005" }
}

variables {
  organization   = "example-org"
  active_members = ["example-lead"]
  data_dir       = "tests/fixtures/identity-provider"
}

run "teams_take_their_members_from_identity_provider_groups" {
  command = plan

  assert {
    condition     = length(github_membership.this) == 0 && length(github_team_members.this) == 0
    error_message = "the identity provider owns accounts and team membership"
  }

  assert {
    condition = (
      github_emu_group_mapping.this["acme-web-developers"].group_id == 101 &&
      github_emu_group_mapping.this["acme-web-leads"].group_id == 102
    )
    error_message = "a team is linked to the group its file names, found by name"
  }

  assert {
    condition     = length(github_team.this) == 2
    error_message = "the teams themselves are still managed here"
  }
}

run "an_unknown_group_is_a_broken_rule" {
  command = plan

  override_data {
    target = data.github_external_groups.this[0]
    values = {
      external_groups = [{ group_id = 101, group_name = "Acme Web Developers", updated_at = "2026-01-01T00:00:00Z" }]
    }
  }

  expect_failures = [terraform_data.rule["idp-group-is-known"]]
}

run "an_idp_group_needs_identity_provider_membership" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-idp-group-with-member-files"
  }

  expect_failures = [terraform_data.rule["idp-group-needs-identity-provider"]]
}
