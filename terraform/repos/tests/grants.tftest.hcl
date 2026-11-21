# The root is tested against a mocked GitHub provider: nothing talks to GitHub and nothing is applied.
# Every repository with an id resolves to it, and every team a reviewer names resolves to a team id.
mock_provider "github" {
  mock_data "github_team" {
    defaults = {
      id = "42"
    }
  }
}

override_data {
  target = data.github_repository.bound["acme-frontend"]
  values = { repo_id = 2001 }
}

override_data {
  target = data.github_repository.bound["acme-api"]
  values = { repo_id = 2002 }
}

override_data {
  target = data.github_repository.bound["acme-old-tool"]
  values = { repo_id = 2003 }
}

override_data {
  target = data.github_repository.bound["acme-data-api"]
  values = { repo_id = 2004 }
}

override_data {
  target = data.github_repository.bound["github-as-code"]
  values = { repo_id = 2005 }
}

override_data {
  target = data.github_repository.bound["acme-adopted"]
  values = { repo_id = 3001 }
}

override_data {
  target = data.github_repository.bound["acme-old"]
  values = { repo_id = 3002 }
}

override_data {
  target = data.github_repository.bound["acme-bound"]
  values = { repo_id = 3003 }
}

# A repository's file is the whole list of who reaches it: the teams under `access:` and the people under `users:`.
variables {
  organization = "example-org"
  data_dir     = "../tests/fixtures/base"
}

run "one_collaborators_resource_per_repository_file" {
  command = plan

  assert {
    condition     = toset(keys(github_repository_collaborators.this)) == toset(["acme-frontend", "acme-api"])
    error_message = "one collaborators resource per repository file"
  }
}

run "team_permission_change" {
  command = plan

  assert {
    condition = (
      { for t in github_repository_collaborators.this["acme-frontend"].team : t.team_id => t.permission } ==
      { acme-web-developers = "push", acme-web-leads = "maintain", acme-web-qa = "pull" }
    )
    error_message = "the repository grants the teams named in its file, by slug, with the permission it names"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].team) == 1
    error_message = "acme-api grants one team"
  }
}

run "external_user_grant_in_repo_file" {
  command = plan

  assert {
    condition = (
      [for u in github_repository_collaborators.this["acme-frontend"].user : "${u.username}:${u.permission}"] ==
      ["example-vendor-1:push"]
    )
    error_message = "the external collaborator appears on the repository whose users name them"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].user) == 0
    error_message = "a repository with no users has no direct users"
  }
}

run "an_external_nobody_grants_has_no_access" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-external-is-a-member"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-frontend"].user) == 0
    error_message = "the access is the repository's users, not the external's file"
  }
}

run "a_member_direct_grant_is_kept_beside_the_externals" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-member-direct-grant"
  }

  assert {
    condition = (
      [for u in github_repository_collaborators.this["acme-api"].user : "${u.username}:${u.permission}"] == ["example-dev-1:maintain"] &&
      toset([for u in github_repository_collaborators.this["acme-frontend"].user : "${u.username}:${u.permission}"]) ==
      toset(["Example-Mixed-Case:push", "example-vendor-1:push"])
    )
    error_message = "a user reaches the repository with the login's own case, so an import does not remove it"
  }
}

# review_due only reminds: a date that has passed, or one far ahead, changes no grant.
run "review_due_does_not_filter_grants" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/external-review-overdue"
  }

  assert {
    condition     = [for u in github_repository_collaborators.this["acme-frontend"].user : "${u.username}:${u.permission}"] == ["example-vendor-1:push"]
    error_message = "an overdue review does not remove the access"
  }
}

run "an_ignored_team_comes_from_a_file_with_a_reason" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/ignored-team"
  }

  assert {
    condition     = toset([for t in github_repository_collaborators.this["acme-api"].ignore_team : t.team_id]) == toset(["acme-security"])
    error_message = "the team named in ignored-teams/ is left alone on every repository"
  }
}

run "an_unknown_team_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-repo-unknown-team"
  }

  expect_failures = [terraform_data.rule["repository-grants-known-teams"]]
}

run "an_unknown_user_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-repo-unknown-user"
  }

  expect_failures = [terraform_data.rule["repository-grants-known-users"]]
}

run "an_unknown_permission_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-repo-unknown-permission"
  }

  expect_failures = [terraform_data.rule["permission-is-known"]]
}

run "an_unknown_permission_for_a_user_is_refused" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/invalid-user-unknown-permission"
  }

  expect_failures = [terraform_data.rule["permission-is-known"]]
}

run "adding_files_only_adds" {
  command = plan

  variables {
    data_dir = "../tests/fixtures/plus-additions"
  }

  assert {
    condition     = contains(keys(github_repository_collaborators.this), "acme-data-api") && [for u in github_repository_collaborators.this["acme-data-api"].user : u.username] == ["Example-Vendor-2"]
    error_message = "the new repository and its external are planned, with the login in the case GitHub keeps"
  }

  assert {
    condition     = length(github_repository_collaborators.this["acme-api"].team) == 1
    error_message = "an existing repository keeps its access"
  }
}
