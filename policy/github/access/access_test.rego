package github.access_test

import data.github.access

# 2026-11-06T00:00:00Z
now := 1793923200000000000

# As in policy/data/limits.yaml.
limits := {"externals": {"max_expiry_months": 12}}

file(path, contents) := {"path": path, "contents": contents}

base := [
	file("members/example-lead.yaml", {"login": "example-lead", "role": "member", "teams": {"acme-web-developers": "maintainer"}}),
	file("teams/acme-web-developers.yaml", {"slug": "acme-web-developers", "name": "Acme Web Developers"}),
	file("repos/acme-frontend.yaml", {"name": "acme-frontend", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}}),
	file("externals/example-vendor-1.yaml", {
		"login": "example-vendor-1",
		"reason": "Contract work",
		"owner": "example-lead",
		"expires": "2027-03-31",
		"repos": {"acme-frontend": "push"},
	}),
]

test_a_consistent_set_has_no_denials if {
	count(access.deny) == 0 with input as base with time.now_ns as now with data.limits as limits
}

test_file_name_must_be_the_key if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "someone-else", "role": "member"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({m | some m in denials; startswith(m, "file-name-is-the-key")}) == 1
}

test_repository_must_grant_known_teams if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "acme-ghost": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"repository-grants-known-teams: acme-api grants acme-ghost"}
}

test_member_must_join_known_teams if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "teams": {"acme-ghost": "member"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"member-joins-known-teams: example-dev-1 joins acme-ghost"}
}

test_team_needs_a_member if {
	input_ := array.concat(base, [file("teams/acme-web-qa.yaml", {"slug": "acme-web-qa", "name": "Acme Web QA"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"team-has-members: acme-web-qa"}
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

test_external_must_name_known_repositories if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-03-31", "repos": {"acme-ghost": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-names-known-repositories: example-vendor-2 names acme-ghost"}
}

test_external_needs_reason_owner_and_expiry if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {
		"external-has-reason-owner-and-expiry: example-vendor-2 has no reason",
		"external-has-reason-owner-and-expiry: example-vendor-2 has no owner",
		"external-has-reason-owner-and-expiry: example-vendor-2 has no expires",
	}
}

test_external_owner_must_be_a_member if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-nobody", "expires": "2027-03-31", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-owner-is-a-member: example-vendor-2 owner example-nobody"}
}

test_expiry_is_judged_against_now if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2026-11-05", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-has-not-expired: example-vendor-2 expired 2026-11-05"}
}

test_expiry_today_counts_as_expired if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2026-11-06", "repos": {"acme-frontend": "pull"}})])
	count(access.deny) == 1 with input as input_ with time.now_ns as now with data.limits as limits
}

test_expiry_accepts_a_full_timestamp if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-03-31T00:00:00Z", "repos": {"acme-frontend": "pull"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_external_must_not_be_a_member if {
	input_ := array.concat(base, [file("externals/example-lead.yaml", {"login": "example-lead", "reason": "x", "owner": "example-lead", "expires": "2027-03-31", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-a-member: example-lead"}
}

ghost_repo := file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "acme-ghost": "pull"}})

ignore_ghost := [{"rule": "repository-grants-known-teams", "subject": "acme-api"}]

test_an_ignored_violation_does_not_block if {
	input_ := array.concat(base, [ghost_repo])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
}

test_an_ignored_violation_is_still_shown if {
	input_ := array.concat(base, [ghost_repo])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
	"ignored (known debt): repository-grants-known-teams: acme-api grants acme-ghost" in warnings
}

test_an_ignore_for_another_subject_does_not_apply if {
	input_ := array.concat(base, [ghost_repo])
	other := [{"rule": "repository-grants-known-teams", "subject": "acme-ap"}]
	count(access.deny) == 1 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as other
}

test_an_ignore_for_another_rule_does_not_apply if {
	input_ := array.concat(base, [ghost_repo])
	other := [{"rule": "member-joins-known-teams", "subject": "acme-api"}]
	count(access.deny) == 1 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as other
}

test_an_ignore_with_nothing_to_ignore_asks_to_be_removed if {
	warnings := access.warn with input as base with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
	"stale ignore, remove it: repository-grants-known-teams acme-api" in warnings
}

test_an_empty_file_is_denied if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", null)])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"file-is-an-object: members/example-dev-1.yaml" in denials
}

test_a_list_is_not_an_object if {
	input_ := array.concat(base, [file("teams/acme-web-qa.yaml", ["a", "b"])])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"file-is-an-object: teams/acme-web-qa.yaml" in denials
}

test_a_null_map_is_denied if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "teams": null})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"file-is-an-object: members/example-dev-1.yaml has teams that is not a map" in denials
}

test_a_repository_access_that_is_not_a_map_is_denied if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "visibility": "private", "access": ["acme-web-developers"]})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"file-is-an-object: repos/acme-api.yaml has access that is not a map" in denials
}

test_repository_properties_that_are_not_a_map_are_denied if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "visibility": "private", "access": {"acme-web-developers": "push"}, "properties": "secret_scanning"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"file-is-an-object: repos/acme-api.yaml has properties that is not a map" in denials
}

test_an_ignored_team_needs_a_reason if {
	input_ := array.concat(base, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-is-valid: acme-security needs a reason" in denials
}

test_an_ignored_team_with_a_reason_passes if {
	input_ := array.concat(base, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role."})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_ignored_team_cannot_be_granted if {
	input_ := array.concat(base, [file("ignored-teams/acme-web-developers.yaml", {"slug": "acme-web-developers", "reason": "A reason."})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-is-valid: acme-web-developers is ignored, but acme-frontend grants it" in denials
}

test_an_ignored_team_may_still_have_its_members_managed if {
	input_ := array.concat(base, [
		file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role."}),
		file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security"}),
		file("members/example-sec.yaml", {"login": "example-sec", "role": "member", "teams": {"acme-security": "member"}}),
	])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_names_that_differ_only_in_case_are_denied if {
	input_ := array.concat(base, [file("members/Example-Lead.yaml", {"login": "Example-Lead", "role": "member"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"names-are-unique-without-case: members/Example-Lead.yaml" in denials
	"names-are-unique-without-case: members/example-lead.yaml" in denials
}

test_member_role_must_be_known if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "owner"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"member-role-is-known: example-dev-1 has role owner" in denials
}

test_member_role_is_required if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"member-role-is-known: example-dev-1 has role null" in denials
}

test_team_role_must_be_known if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "teams": {"acme-web-developers": "owner"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"member-role-is-known: example-dev-1 has role owner in acme-web-developers" in denials
}

test_repository_permission_must_be_known if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "write"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"permission-is-known: acme-api grants acme-web-developers write" in denials
}

test_external_permission_must_be_known if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-03-31", "repos": {"acme-frontend": "write"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"permission-is-known: example-vendor-2 on acme-frontend has write" in denials
}

test_external_never_holds_admin if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-03-31", "repos": {"acme-frontend": "admin"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-admin: example-vendor-2 on acme-frontend"}
}

test_an_expiry_must_be_a_date if {
	some bad in ["never", "31/12/2020", "tomorrow"]
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": bad, "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	sprintf("expiry-is-a-date: example-vendor-2 has %s", [bad]) in denials
}

test_an_owner_must_be_on_the_list_of_owners if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"organisation-owner-is-listed: example-owner"}
}

test_a_listed_owner_passes_without_regard_to_case if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin"})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.owners.logins as ["Example-Owner"]
}

test_expiry_on_a_day_that_does_not_exist_is_refused if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-02-30", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"expiry-is-a-date: example-vendor-2 has 2027-02-30, a day that does not exist"}
}

test_expiry_twelve_months_ahead_is_allowed if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-11-06", "repos": {"acme-frontend": "pull"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_expiry_past_the_limit_is_refused if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-11-07", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-expiry-is-within-limit: example-vendor-2 expires 2027-11-07, more than 12 months ahead (policy/data/limits.yaml); set an earlier date and renew it then"}
}

test_expiry_limit_comes_from_data if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "expires": "2027-05-07", "repos": {"acme-frontend": "pull"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as {"externals": {"max_expiry_months": 6}}
	denials == {"external-expiry-is-within-limit: example-vendor-2 expires 2027-05-07, more than 6 months ahead (policy/data/limits.yaml); set an earlier date and renew it then"}
}

limits_are_set_message := "limits-are-set: limits.externals.max_expiry_months is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"

test_missing_limits_fail_closed if {
	denials := access.deny with input as base with time.now_ns as now
	denials == {limits_are_set_message}
}

test_each_bad_limit_fails_closed if {
	every months in [0, -1, 1.5, "12", null] {
		access.deny == {limits_are_set_message} with input as base with time.now_ns as now with data.limits as {"externals": {"max_expiry_months": months}}
	}
}

idp := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "identity-provider"}})])

test_identity_provider_teams_need_no_member_files if {
	denials := access.deny with input as array.concat(idp, [file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops", "idp_group": "acme-ops"})])
		with time.now_ns as now with data.limits as limits
	count(denials) == 0
}

test_identity_provider_owner_need_not_have_a_member_file if {
	no_members := [f | some f in idp; not startswith(f.path, "members/")]
	denials := access.deny with input as no_members with time.now_ns as now with data.limits as limits
	not "external-owner-is-a-member: example-vendor-1 owner example-lead" in denials
}

test_idp_group_needs_identity_provider if {
	denials := access.deny with input as array.concat(base, [
		file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops", "idp_group": "acme-ops"}),
		file("members/example-ops.yaml", {"login": "example-ops", "role": "member", "teams": {"acme-ops": "member"}}),
	])
		with time.now_ns as now with data.limits as limits
	denials == {"idp-group-needs-identity-provider: acme-ops"}
}
