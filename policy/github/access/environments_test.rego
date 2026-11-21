package github.access_test

import data.github.access

test_environments_listed_with_reviewers_that_are_granted if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {
		"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"},
		"environments": {"dev": {}, "prod": {"reviewers": ["acme-web-developers"], "branches": ["main"]}},
	})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_environment_reviewer_must_be_granted if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {
		"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"},
		"environments": {"prod": {"reviewers": ["acme-release-approvers"]}},
	})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"environment-reviewers-are-granted: acme-api/prod has reviewer acme-release-approvers"}
}

test_environments_are_code_or_the_team_s_not_both if {
	input_ := array.concat(base, [role, file("repos/acme-api.yaml", {
		"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "maintain-deployments"},
		"environments": {"prod": {}},
	})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"environments-are-managed-in-one-place: acme-api lists environments and grants acme-web-developers maintain-deployments"}
}

test_platform_admin_on_a_repository_with_environments_is_allowed if {
	admins := array.concat(base, [
		file("teams/platform-admins.yaml", {"slug": "platform-admins", "name": "Platform admins"}),
		file("members/example-ops.yaml", {"login": "example-ops", "role": "member", "teams": {"platform-admins": "member"}}),
		env_repo({"platform-admins": "admin"}, {}),
	])
	count(access.deny) == 0 with input as admins with time.now_ns as now with data.limits as limits
}

test_environments_and_another_team_s_admin_are_refused if {
	input_ := array.concat(base, [env_repo({"acme-web-leads": "admin"}, {})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"environments-are-managed-in-one-place: acme-api lists environments and grants acme-web-leads admin" in denials
}

test_environments_and_a_user_admin_are_refused if {
	input_ := array.concat(base, [env_repo({}, {"example-vendor-1": "admin"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"environments-are-managed-in-one-place: acme-api lists environments and grants user example-vendor-1 admin" in denials
}

test_environments_and_a_user_with_the_environments_role_are_refused if {
	input_ := array.concat(base, [role, env_repo({}, {"example-vendor-1": "maintain-deployments"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"environments-are-managed-in-one-place: acme-api lists environments and grants user example-vendor-1 maintain-deployments" in denials
}

test_environments_and_a_user_with_less_than_admin_are_allowed if {
	input_ := array.concat(base, [env_repo({}, {"example-vendor-1": "maintain"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	not "environments-are-managed-in-one-place" in {split(m, ":")[0] | some m in denials}
}

test_a_user_admin_on_a_repository_without_environments_is_not_an_environments_problem if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "users": {"example-vendor-1": "admin"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-admin: example-vendor-1 on acme-api"}
}

# A custom role counts by what it allows, not by its name.
test_environments_and_a_renamed_environments_role_are_refused if {
	renamed := file("org/repository-roles/env-writers.yaml", {"name": "env-writers", "base": "push", "permissions": ["write_repository_actions_environments"]})
	input_ := array.concat(base, [renamed, env_repo({"acme-web-developers": "env-writers"}, {})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"environments-are-managed-in-one-place: acme-api lists environments and grants acme-web-developers env-writers" in denials
}

test_environments_and_an_admin_based_role_are_refused if {
	owner_like := file("org/repository-roles/owner-like.yaml", {"name": "owner-like", "base": "admin", "permissions": []})
	input_ := array.concat(base, [owner_like, env_repo({"acme-web-leads": "owner-like"}, {})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"environments-are-managed-in-one-place: acme-api lists environments and grants acme-web-leads owner-like" in denials
}
