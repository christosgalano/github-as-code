# The root is tested against a mocked GitHub provider: nothing talks to GitHub and nothing is applied.
mock_provider "github" {}

variables {
  organization = "example-org"
  data_dir     = "tests/fixtures/base"
}

run "base_entities_are_loaded" {
  command = plan

  assert {
    condition     = toset(keys(github_membership.this)) == toset(["example-lead", "example-dev-1", "example-qa-1", "Example-Mixed-Case"])
    error_message = "one membership per member file"
  }

  assert {
    condition     = toset(keys(github_team.this)) == toset(["acme-web-developers", "acme-web-leads", "acme-web-qa"])
    error_message = "one team per team file"
  }

  assert {
    condition     = toset(keys(github_repository_collaborators.this)) == toset(["acme-frontend", "acme-api"])
    error_message = "one collaborators resource per repository file"
  }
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
    condition = (
      [for m in github_team_members.this["acme-web-developers"].members : m.role if m.username == "example-lead"] == ["maintainer"]
    )
    error_message = "the team role comes from the member file"
  }

  assert {
    condition     = length(github_team_members.this["acme-web-qa"].members) == 2
    error_message = "a team with two member files has two members"
  }
}

run "repository_access_is_declared_by_the_repository" {
  command = plan

  assert {
    condition = (
      { for t in github_repository_collaborators.this["acme-frontend"].team : t.permission => true } ==
      { push = true, maintain = true, pull = true }
    )
    error_message = "the repository grants the teams named in its file"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].team) == 1
    error_message = "acme-api grants one team"
  }
}

run "external_access_is_declared_by_the_external" {
  command = plan

  assert {
    condition = (
      [for u in github_repository_collaborators.this["acme-frontend"].user : "${u.username}:${u.permission}"] ==
      ["example-vendor-1:push"]
    )
    error_message = "the external collaborator appears on the repository they name"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].user) == 0
    error_message = "a repository nobody external names has no direct users"
  }
}

run "properties_follow_the_repository_file" {
  command = plan

  assert {
    condition     = toset(keys(github_repository_custom_property.this)) == toset(["acme-frontend/secret_scanning", "acme-api/branch_protection"])
    error_message = "only the properties a file sets are managed"
  }

  assert {
    condition = (
      github_repository_custom_property.this["acme-api/branch_protection"].property_type == "single_select" &&
      github_repository_custom_property.this["acme-api/branch_protection"].property_value == toset(["standard"])
    )
    error_message = "a repository joins a branch protection ruleset by this property"
  }

  assert {
    condition     = github_repository_custom_property.this["acme-frontend/secret_scanning"].property_type == "true_false"
    error_message = "the type comes from the fallback table when there are no organisation property files"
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

  assert {
    condition     = github_membership.this["Example-Mixed-Case"].username == "Example-Mixed-Case"
    error_message = "the organisation membership keeps the login as the file names it"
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

run "an_ignored_team_comes_from_a_file_with_a_reason" {
  command = plan

  variables {
    data_dir = "tests/fixtures/ignored-team"
  }

  assert {
    condition     = toset([for t in github_repository_collaborators.this["acme-api"].ignore_team : t.team_id]) == toset(["acme-security"])
    error_message = "the team named in ignored-teams/ is left alone on every repository"
  }

  assert {
    condition     = contains(keys(github_team.this), "acme-security") && contains(keys(github_team_members.this), "acme-security")
    error_message = "an ignored team can still have its team and members managed: ignoring only keeps its repository grants alone"
  }
}

run "properties_come_from_the_organisation_files" {
  command = plan

  variables {
    data_dir = "tests/fixtures/properties-from-org"
  }

  assert {
    condition     = github_repository_custom_property.this["acme-api/tier"].property_type == "single_select"
    error_message = "a property that only the organisation's files define can be set, with the type the file gives"
  }
}
