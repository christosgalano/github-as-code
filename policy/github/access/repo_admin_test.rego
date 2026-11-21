package github.access_test

import data.github.access

test_a_team_admin_needs_an_exception if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", admin_repo)])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"team-admin-needs-an-exception: acme-api grants acme-web-developers admin"}
}

test_a_team_admin_needs_both_a_reason_and_an_end_date if {
	reason_only := array.concat(base, [file("repos/acme-api.yaml", object.union(admin_repo, {"exception": "Runs its own releases"}))])
	count(access.deny) == 1 with input as reason_only with time.now_ns as now with data.limits as limits

	date_only := array.concat(base, [file("repos/acme-api.yaml", object.union(admin_repo, {"exception_ends": "2027-03-31"}))])
	count(access.deny) == 1 with input as date_only with time.now_ns as now with data.limits as limits

	both := array.concat(base, [file("repos/acme-api.yaml", object.union(admin_repo, {"exception": "Runs its own releases", "exception_ends": "2027-03-31"}))])
	count(access.deny) == 0 with input as both with time.now_ns as now with data.limits as limits
}

test_platform_admins_hold_admin_without_an_exception if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "platform-admins": "admin"}}), file("teams/platform-admins.yaml", {"slug": "platform-admins", "name": "Platform admins"})])
	not "team-admin-needs-an-exception: acme-api grants platform-admins admin" in access.deny with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_team_with_an_admin_based_role_needs_an_exception if {
	owner_like := file("org/repository-roles/owner-like.yaml", {"name": "owner-like", "base": "admin", "permissions": []})
	repo := object.union(admin_repo, {"access": {"acme-web-developers": "owner-like", "platform-admins": "admin"}})
	denials := access.deny with input as array.concat(base, [owner_like, file("repos/acme-api.yaml", repo)]) with time.now_ns as now with data.limits as limits
	"team-admin-needs-an-exception: acme-api grants acme-web-developers admin" in denials
}
