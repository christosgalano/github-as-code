# Adding things is adding files. Starting from the base set and adding a member, a team, a repository and
# an external collaborator must only add: everything that was there stays, with the same settings.
mock_provider "github" {}

variables {
  organization = "example-org"
  data_dir     = "tests/fixtures/base"
}

run "apply_the_base" {
  command = apply
}

run "add_files_only" {
  command = plan

  variables {
    data_dir = "tests/fixtures/plus-additions"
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
    condition     = contains(keys(github_repository_collaborators.this), "acme-data-api")
    error_message = "the new repository is planned"
  }

  assert {
    condition = (
      [for u in github_repository_collaborators.this["acme-data-api"].user : u.username] == ["Example-Vendor-2"]
    )
    error_message = "the new external collaborator is on the repository they name, in the case GitHub keeps"
  }

  assert {
    condition = (
      toset([for m in github_team_members.this["acme-web-developers"].members : m.username]) ==
      toset(["example-lead", "example-dev-1", "example-dev-2"])
    )
    error_message = "an existing team gains the new member without losing anyone"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].team) == 1
    error_message = "an existing repository keeps its access"
  }
}
