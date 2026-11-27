package github.access_test

import data.github.access

role_naming := {
	"team_role_ceilings": {"managers": 0, "readonly": 1, "approvers": 1, "triagers": 2, "developers": 3, "leads": 4, "admins": 5, "qa": 1, "release": 1, "reviewers": 1, "engineers": 3, "maintainers": 4},
	"restrict_environment_writers": true,
}

# A team of the given slug with one member who leads it, so the only problems in a test are the ones it is about.
team_named(slug) := [
	file(sprintf("teams/%s.yaml", [slug]), {"slug": slug, "name": slug, "leads": [sprintf("m-%s", [slug])]}),
	file(sprintf("members/m-%s.yaml", [slug]), {"login": sprintf("m-%s", [slug]), "role": "member", "teams": {slug: "member"}}),
]

# The base set plus a team granted the given permission on acme-api, which acme-web-developers owns.
granted(slug, permission, extra) := array.flatten([base, team_named(slug), [file("repos/acme-api.yaml", object.union(
	{"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", slug: permission}},
	extra,
))]])

# A custom role based on push that edits environments, and one based on push that adds nothing.
push_env_role := file("org/repository-roles/push-environments.yaml", {"name": "push-environments", "base": "push", "permissions": ["write_repository_actions_environments"]})

push_like_role := file("org/repository-roles/push-like.yaml", {"name": "push-like", "base": "push", "permissions": []})

above(slug, permission, ceiling) := sprintf("team-grant-within-role: acme-api grants %s %s, above %s", [slug, permission, ceiling])

test_every_role_may_hold_its_ceiling if {
	every case in [
		["acme-web-readonly", "pull"],
		["acme-web-approvers", "pull"],
		["acme-web-triagers", "triage"],
		["acme-api-developers", "push"],
		["acme-web-leads", "maintain"],
	] {
		denials := access.deny with input as granted(case[0], case[1], {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
		count(denials) == 0
	}
}

test_a_lead_may_hold_maintain_environments if {
	input_ := array.concat(granted("acme-web-leads", "maintain-deployments", {}), [role])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.naming as role_naming
}

test_a_role_may_hold_less_than_its_ceiling if {
	every case in [["acme-web-leads", "pull"], ["acme-api-developers", "triage"], ["acme-web-triagers", "pull"]] {
		denials := access.deny with input as granted(case[0], case[1], {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
		count(denials) == 0
	}
}

test_a_grant_above_the_role_is_refused if {
	every case in [
		["acme-web-readonly", "triage", "readonly (pull)"],
		["acme-web-approvers", "push", "approvers (pull)"],
		["acme-web-triagers", "push", "triagers (triage)"],
		["acme-api-developers", "maintain", "developers (push)"],
	] {
		denials := access.deny with input as granted(case[0], case[1], {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
		denials == {above(case[0], case[1], case[2])}
	}
}

test_a_managers_team_holds_no_grant if {
	input_ := array.concat(base, [
		file("teams/acme-ci-managers.yaml", {"slug": "acme-ci-managers", "name": "acme-ci-managers", "leads": ["m-acme-ci-managers"], "org_roles": ["ci_cd_admin"]}),
		file("members/m-acme-ci-managers.yaml", {"login": "m-acme-ci-managers", "role": "member", "teams": {"acme-ci-managers": "member"}}),
		file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "acme-ci-managers": "pull"}}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {above("acme-ci-managers", "pull", "managers (no grant)")}
}

test_a_custom_role_is_held_to_its_base if {
	input_ := array.concat(granted("acme-web-readonly", "push-like", {}), [push_like_role])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {above("acme-web-readonly", "push-like", "readonly (pull)")}
}

test_another_configured_suffix_has_its_own_ceiling if {
	every case in [
		["acme-web-qa", "push", "qa (pull)"],
		["acme-web-release", "maintain", "release (pull)"],
		["acme-web-reviewers", "triage", "reviewers (pull)"],
		["acme-web-engineers", "maintain", "engineers (push)"],
	] {
		denials := access.deny with input as granted(case[0], case[1], {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
		denials == {above(case[0], case[1], case[2])}
	}
	maintainers := access.deny with input as granted("acme-web-maintainers", "maintain", {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
	count(maintainers) == 0
}

test_a_team_without_a_known_role_has_no_ceiling if {
	every slug in ["acme-team", "acme"] {
		denials := access.deny with input as granted(slug, "maintain", {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
		count(denials) == 0
	}
}

test_a_repository_exception_does_not_lift_the_ceiling if {
	both := {"exception": "Created internal before visibility was code", "exception_ends": "2027-03-31"}
	denials := access.deny with input as granted("acme-api-developers", "maintain", both) with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {above("acme-api-developers", "maintain", "developers (push)")}
}

test_admin_above_the_role_is_one_problem_not_two if {
	denials := access.deny with input as granted("acme-web-readonly", "admin", {}) with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {"team-admin-needs-an-exception: acme-api grants acme-web-readonly admin"}
}

test_the_admin_team_has_no_ceiling if {
	input_ := array.flatten([base, team_named("platform-admins"), [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "platform-admins": "admin"}})]])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.naming as role_naming
}

test_only_a_lead_edits_environments if {
	developers := array.concat(granted("acme-api-developers", "push-environments", {}), [push_env_role])
	denials := access.deny with input as developers with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {"team-environment-writer-is-a-lead: acme-api grants acme-api-developers push-environments, which edits environments"}

	leads := array.concat(granted("acme-web-leads", "push-environments", {}), [push_env_role])
	count(access.deny) == 0 with input as leads with time.now_ns as now with data.limits as limits with data.naming as role_naming
}

test_maintain_environments_above_the_role_is_one_problem if {
	input_ := array.concat(granted("acme-api-developers", "maintain-deployments", {}), [role])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.naming as role_naming
	denials == {above("acme-api-developers", "maintain-deployments", "developers (push)")}
}
