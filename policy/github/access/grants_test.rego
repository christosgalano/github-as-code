package github.access_test

import data.github.access

test_repository_must_grant_known_teams if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "acme-ghost": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-grants-known-teams: acme-api grants acme-ghost"}
}

test_owner_team_must_be_granted if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-has-an-owner-team-it-grants: acme-api"}
}

test_repository_without_an_owner_team_is_denied if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "access": {"acme-web-developers": "push"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-has-an-owner-team-it-grants: acme-api"}
}

test_repository_permission_must_be_known if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "write"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"permission-is-known: acme-api grants acme-web-developers write" in denials
}

test_a_repository_user_needs_a_member_or_external_file if {
	input_ := with_vendor({}, {"example-ghost": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-user-is-known: acme-api grants example-ghost, which has no member or external file"}
}

test_a_repository_user_in_another_case_names_the_file if {
	input_ := with_vendor({}, {"Example-Vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-user-is-known: acme-api grants Example-Vendor-2, which has no member or external file (use example-vendor-2)"}

	member := with_vendor({}, {"Example-Lead": "push"})
	denials_member := access.deny with input as member with time.now_ns as now with data.limits as limits
	denials_member == {"repository-user-is-known: acme-api grants Example-Lead, which has no member or external file (use example-lead)"}
}

test_a_repository_user_may_be_a_member_or_an_external if {
	input_ := with_vendor({}, {"example-vendor-2": "pull", "example-lead": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"member-has-no-direct-grants: example-lead on acme-api has pull"}
}

test_a_user_permission_must_be_known if {
	input_ := with_vendor({}, {"example-vendor-2": "write"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"permission-is-known: example-vendor-2 on acme-api has write"}
}

test_a_member_direct_grant_is_denied if {
	denials := access.deny with input as with_member_grant("maintain") with time.now_ns as now with data.limits as limits
	denials == {"member-has-no-direct-grants: example-dev-1 on acme-api has maintain"}
}

test_a_member_direct_grant_can_be_known_debt if {
	ignores := [{"rule": "member-has-no-direct-grants", "subject": "example-dev-1 on acme-api has maintain"}]
	count(access.deny) == 0 with input as with_member_grant("maintain") with time.now_ns as now with data.limits as limits with data.ignores.access as ignores
}

test_a_known_direct_grant_raised_to_admin_blocks if {
	ignores := [{"rule": "member-has-no-direct-grants", "subject": "example-dev-1 on acme-api has maintain"}]
	denials := access.deny with input as with_member_grant("admin") with time.now_ns as now with data.limits as limits with data.ignores.access as ignores
	denials == {"member-has-no-direct-grants: example-dev-1 on acme-api has admin"}
}

test_a_member_direct_grant_needs_a_known_permission if {
	denials := access.deny with input as with_member_grant("owner") with time.now_ns as now with data.limits as limits
	denials == {
		"member-has-no-direct-grants: example-dev-1 on acme-api has owner",
		"permission-is-known: example-dev-1 on acme-api has owner",
	}
}

test_a_repository_can_grant_a_custom_role if {
	input_ := array.concat(base, [role, file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "maintain-deployments"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_custom_role_must_be_defined if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "maintain-deployments"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"permission-is-known: acme-api grants acme-web-developers maintain-deployments"}
}

test_an_external_with_a_maintain_based_role_needs_an_exception if {
	input_ := array.concat(with_vendor({}, {"example-vendor-2": "maintain-deployments"}), [role])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-maintain-needs-an-exception: example-vendor-2 on acme-api"}
}

test_a_person_cannot_hold_a_custom_role_that_is_not_defined if {
	input_ := with_vendor({}, {"example-vendor-2": "maintain-deployments"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"permission-is-known: example-vendor-2 on acme-api has maintain-deployments"}
}

test_an_owner_team_that_only_reads_is_refused if {
	input_ := array.concat(base, [file("repos/acme-docs.yaml", {"name": "acme-docs", "team": "acme-web-developers", "access": {"acme-web-developers": "pull", "platform-admins": "admin"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"repository-owner-team-can-write: acme-docs grants its owner team acme-web-developers only pull" in denials
}

test_another_team_may_only_read if {
	input_ := array.concat(base, [file("repos/acme-docs.yaml", {"name": "acme-docs", "team": "platform-admins", "access": {"acme-web-developers": "pull", "platform-admins": "admin"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({d | some d in denials; startswith(d, "repository-owner-team-can-write")}) == 0
}

push_plus_environments := file("org/repository-roles/push-environments.yaml", {"name": "push-environments", "base": "push", "permissions": ["write_repository_actions_environments"]})

test_an_external_with_a_push_role_that_adds_permissions_needs_an_exception if {
	input_ := array.concat(with_vendor({}, {"example-vendor-2": "push-environments"}), [push_plus_environments])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-maintain-needs-an-exception: example-vendor-2 on acme-api"}
}

test_an_external_with_a_push_role_that_adds_permissions_and_a_reason_passes if {
	input_ := array.concat(with_vendor({"exception": "Runs the release environment"}, {"example-vendor-2": "push-environments"}), [push_plus_environments])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_archived_repository_keeps_a_read_only_owner if {
	input_ := array.concat(base, [file("repos/acme-docs.yaml", {"name": "acme-docs", "team": "acme-web-developers", "archived": true, "access": {"acme-web-developers": "pull", "platform-admins": "admin"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({d | some d in denials; startswith(d, "repository-owner-team-can-write")}) == 0
}
