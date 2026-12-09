# Team synchronization (team_sync: true with member files), against a mocked GitHub provider: the member files make the
# organisation's members, and a team that names team_sync_groups takes its members from them.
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
  active_members = ["example-lead", "example-dev-1", "example-qa-1", "example-mixed-case"]
  data_dir       = "../tests/fixtures/team-sync"
}

run "a_synced_team_takes_its_members_from_its_groups" {
  command = plan

  assert {
    condition     = length(github_membership.this) == 4
    error_message = "the member files still make the organisation's members"
  }

  assert {
    condition     = !contains(keys(github_team_members.this), "acme-web-qa")
    error_message = "GitHub manages a synchronized team's members, so Terraform plans none for it"
  }

  assert {
    condition     = toset(keys(github_team_members.this)) == toset(["acme-web-developers", "acme-web-leads"])
    error_message = "a team without groups takes its members from the member files"
  }

  assert {
    condition     = keys(github_team_sync_group_mapping.this) == ["acme-web-qa"]
    error_message = "only the team that names groups is linked"
  }

  assert {
    condition = (
      github_team_sync_group_mapping.this["acme-web-qa"].group == toset([
        {
          group_id          = "4b1f6c2e-8d3a-4f6e-9c51-2a7d0e3b9f10"
          group_name        = "Acme Web QA"
          group_description = "Quality assurance for the web products"
        },
        {
          group_id          = "7e2a9d41-3c5b-4a8f-b6d2-1f0c8e7a5b33"
          group_name        = "Acme Web QA (contractors)"
          group_description = ""
        },
      ])
    )
    error_message = "each group is sent as the file writes it, the description included"
  }

  assert {
    condition     = length(github_emu_group_mapping.this) == 0 && length(data.github_external_groups.this) == 0
    error_message = "team synchronization is not Enterprise Managed Users"
  }
}

run "team_sync_groups_need_team_sync" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-team-sync-groups-without-team-sync"
  }

  expect_failures = [terraform_data.rule["team-sync-needs-team-sync"]]
}

run "without_team_sync_no_team_is_linked" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/base"
  }

  assert {
    condition     = length(github_team_sync_group_mapping.this) == 0
    error_message = "a team links groups only with team_sync: true"
  }
}
