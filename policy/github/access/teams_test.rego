package github.access_test

import data.github.access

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

test_an_ignored_team_needs_a_reason if {
	input_ := array.concat(base, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-is-valid: acme-security needs a reason" in denials
}

test_an_ignored_team_with_a_reason_passes if {
	input_ := array.flatten([base, security_team, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role."})]])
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
		file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security", "org_roles": ["security_manager"]}),
		file("members/example-sec.yaml", {"login": "example-sec", "role": "member", "teams": {"acme-security": "member"}}),
	])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_ignored_team_without_an_owner_and_a_review_date_warns_and_never_blocks if {
	input_ := array.flatten([base, security_team, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role."})]])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-has-owner-and-review: acme-security has no owner, review_due" in warnings
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_ignored_team_with_one_of_them_names_the_other if {
	input_ := array.flatten([base, security_team, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role.", "owner": "example-lead", "review_due": " "})]])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-has-owner-and-review: acme-security has no review_due" in warnings
}

test_an_ignored_team_with_an_owner_and_a_review_date_does_not_warn if {
	input_ := array.flatten([base, security_team, [file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role.", "owner": "example-lead", "review_due": "2027-03-31"})]])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	count([w | some w in warnings; startswith(w, "ignored-team-has-owner-and-review")]) == 0
}

test_a_team_with_a_repo_wide_role_must_be_ignored if {
	input_ := array.concat(base, [
		file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security", "org_roles": ["security_manager"]}),
		file("members/example-sec-1.yaml", {"login": "example-sec-1", "role": "member", "teams": {"acme-security": "member"}}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"org-role-team-is-ignored: acme-security holds security_manager"}
}

test_an_ignored_team_may_hold_a_repo_wide_role if {
	input_ := array.concat(base, [
		file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security", "org_roles": ["security_manager"]}),
		file("members/example-sec-1.yaml", {"login": "example-sec-1", "role": "member", "teams": {"acme-security": "member"}}),
		file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Holds the security manager role."}),
	])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_team_maintainer_who_is_not_an_owner_fails if {
	input_ := array.concat(base, [file("members/example-dev-9.yaml", {"login": "example-dev-9", "role": "member", "teams": {"acme-web-developers": "maintainer"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"team-maintainer-is-an-owner: example-dev-9 in acme-web-developers"}
}

test_an_owner_may_be_a_team_maintainer if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin", "teams": {"acme-web-developers": "maintainer"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.owners.logins as ["example-owner"]
}

test_an_owner_who_joins_a_team_as_member_fails if {
	owner := file("members/example-owner.yaml", {"login": "example-owner", "role": "admin", "teams": {"acme-web-developers": "member", "acme-web-qa": "maintainer"}})
	qa := file("teams/acme-web-qa.yaml", {"slug": "acme-web-qa", "name": "Acme Web QA", "leads": ["example-owner"]})
	denials := access.deny with input as array.concat(base, [owner, qa]) with time.now_ns as now with data.limits as limits with data.owners.logins as ["example-owner"]
	denials == {"team-owner-is-maintainer: example-owner in acme-web-developers is an Owner, which GitHub stores as maintainer; write maintainer"}
}

test_an_owner_s_team_role_is_not_judged_when_the_identity_provider_owns_membership if {
	owner := file("members/example-owner.yaml", {"login": "example-owner", "role": "admin", "teams": {"acme-web-developers": "member"}})
	denials := access.deny with input as array.concat(idp, [owner]) with time.now_ns as now with data.limits as limits with data.owners.logins as ["example-owner"]
	not "team-owner-is-maintainer: example-owner in acme-web-developers is an Owner, which GitHub stores as maintainer; write maintainer" in denials
}

test_a_lead_who_is_not_in_the_team_fails if {
	input_ := array.concat(base, [file("teams/acme-web-qa.yaml", {"slug": "acme-web-qa", "name": "Acme Web QA", "leads": ["example-lead"]}), file("members/example-qa-1.yaml", {"login": "example-qa-1", "role": "member", "teams": {"acme-web-qa": "member"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"team-lead-is-a-member: example-lead in acme-web-qa" in denials
}

test_a_team_without_a_lead_only_warns if {
	input_ := array.concat(base, [file("teams/acme-web-qa.yaml", {"slug": "acme-web-qa", "name": "Acme Web QA"}), file("members/example-qa-1.yaml", {"login": "example-qa-1", "role": "member", "teams": {"acme-web-qa": "member"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
	"team-has-a-lead: acme-web-qa names no lead" in access.warn with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_member_listed_for_the_team_may_be_its_maintainer if {
	input_ := array.concat(base, [file("members/example-dev-9.yaml", {"login": "example-dev-9", "role": "member", "teams": {"acme-web-developers": "maintainer"}})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.maintainers.teams as {"acme-web-developers": ["example-dev-9"]}
}

test_a_member_listed_for_another_team_may_not_be_maintainer if {
	input_ := array.concat(base, [file("members/example-dev-9.yaml", {"login": "example-dev-9", "role": "member", "teams": {"acme-web-developers": "maintainer"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.maintainers.teams as {"acme-web-qa": ["example-dev-9"]}
	denials == {"team-maintainer-is-an-owner: example-dev-9 in acme-web-developers"}
}

test_a_team_maintainer_needs_the_admin_role_not_only_a_place_on_the_list_of_owners if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "member", "teams": {"acme-web-developers": "maintainer"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.owners.logins as ["example-owner"]
	denials == {"team-maintainer-is-an-owner: example-owner in acme-web-developers"}
}

test_a_team_maintainer_with_the_admin_role_off_the_list_fails_on_the_list if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin", "teams": {"acme-web-developers": "maintainer"}})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"organisation-owner-is-listed: example-owner"}
}

# The team an ignored-teams file names, holding the role it is ignored for.
security_team := [
	file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security", "org_roles": ["security_manager"]}),
	file("members/example-sec.yaml", {"login": "example-sec", "role": "member", "teams": {"acme-security": "member"}}),
]

test_an_ignored_team_without_a_repo_wide_role_is_refused if {
	team := file("teams/acme-security.yaml", {"slug": "acme-security", "name": "Acme Security"})
	member := file("members/example-sec.yaml", {"login": "example-sec", "role": "member", "teams": {"acme-security": "member"}})
	input_ := array.concat(base, [team, member, file("ignored-teams/acme-security.yaml", {"slug": "acme-security", "reason": "Security manager role."})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"ignored-team-is-valid: acme-security is ignored, but holds no organisation role that reaches every repository; remove its ignored-teams file" in denials
}

idp := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "identity-provider"}})])

test_identity_provider_teams_need_no_member_files if {
	denials := access.deny with input as array.concat(idp, [file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops", "idp_group": "acme-ops"})])
		with time.now_ns as now with data.limits as limits
	count(denials) == 0
}

test_identity_provider_lead_need_not_have_a_member_file if {
	team := file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops", "idp_group": "acme-ops", "leads": ["example-ops"]})
	count(access.deny) == 0 with input as array.concat(idp, [team]) with time.now_ns as now with data.limits as limits
}

test_idp_group_needs_identity_provider if {
	denials := access.deny with input as array.concat(base, [
		file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops", "idp_group": "acme-ops"}),
		file("members/example-ops.yaml", {"login": "example-ops", "role": "member", "teams": {"acme-ops": "member"}}),
	])
		with time.now_ns as now with data.limits as limits
	denials == {"idp-group-needs-identity-provider: acme-ops"}
}

test_a_team_still_needs_members_when_membership_is_from_files if {
	files_mode := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "files"}})])
	input_ := array.concat(files_mode, [file("teams/acme-ops.yaml", {"slug": "acme-ops", "name": "Acme Ops"})])
	access.deny == {"team-has-members: acme-ops"} with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_team_cannot_hold_all_repo_admin if {
	input_ := array.concat(base, [
		file("teams/acme-admins.yaml", {"slug": "acme-admins", "name": "Acme Admins", "org_roles": ["all_repo_admin"]}),
		file("members/example-adm.yaml", {"login": "example-adm", "role": "member", "teams": {"acme-admins": "member"}}),
		file("ignored-teams/acme-admins.yaml", {"slug": "acme-admins", "reason": "Admin on every repository."}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"all-repo-admin-is-personal: team acme-admins holds all_repo_admin; give it to each person in their own file" in denials
}

test_a_team_may_hold_all_repo_read if {
	input_ := array.concat(base, [
		file("teams/acme-readers.yaml", {"slug": "acme-readers", "name": "Acme Readers", "org_roles": ["all_repo_read"]}),
		file("members/example-rd.yaml", {"login": "example-rd", "role": "member", "teams": {"acme-readers": "member"}}),
		file("ignored-teams/acme-readers.yaml", {"slug": "acme-readers", "reason": "Reads every repository."}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({d | some d in denials; contains(d, "acme-readers")}) == 0
}

# Team synchronization: a team takes its members from identity provider groups, and the member files are still the membership.
team_sync_on := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "files", "team_sync": true}})])

synced_ops := file("teams/acme-ops.yaml", {
	"slug": "acme-ops", "name": "Acme Ops", "leads": ["example-lead"],
	"team_sync_groups": [{"id": "4b1f6c2e-0000-4000-8000-000000000001", "name": "Acme Ops", "description": "Operations"}],
})

test_a_synced_team_needs_no_member_files if {
	count(access.deny) == 0 with input as array.concat(team_sync_on, [synced_ops]) with time.now_ns as now with data.limits as limits
}

test_team_sync_groups_need_team_sync if {
	denials := access.deny with input as array.concat(base, [synced_ops]) with time.now_ns as now with data.limits as limits
	denials == {"team-sync-needs-team-sync: acme-ops"}
}

test_team_sync_false_refuses_groups if {
	off := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "files", "team_sync": false}})])
	denials := access.deny with input as array.concat(off, [synced_ops]) with time.now_ns as now with data.limits as limits
	denials == {"team-sync-needs-team-sync: acme-ops"}
}

test_team_sync_groups_are_refused_under_the_identity_provider if {
	emu_sync := array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "identity-provider", "team_sync": true}})])
	denials := access.deny with input as array.concat(emu_sync, [synced_ops]) with time.now_ns as now with data.limits as limits
	"team-sync-needs-team-sync: acme-ops" in denials
}

test_a_member_file_cannot_name_a_synced_team if {
	member := file("members/example-ops.yaml", {"login": "example-ops", "role": "member", "teams": {"acme-ops": "member"}})
	denials := access.deny with input as array.concat(team_sync_on, [synced_ops, member]) with time.now_ns as now with data.limits as limits
	denials == {"synced-team-takes-no-member-files: example-ops joins acme-ops, whose members come from its identity provider groups"}
}

test_a_synced_team_s_lead_is_a_member_of_the_organisation if {
	team := file("teams/acme-ops.yaml", object.union(synced_ops.contents, {"leads": ["example-nobody"]}))
	denials := access.deny with input as array.concat(team_sync_on, [team]) with time.now_ns as now with data.limits as limits
	denials == {"team-lead-is-a-member: example-nobody in acme-ops has no member file"}
}

test_a_team_without_groups_still_needs_members_with_team_sync if {
	input_ := array.concat(team_sync_on, [file("teams/acme-qa.yaml", {"slug": "acme-qa", "name": "Acme QA"})])
	access.deny == {"team-has-members: acme-qa"} with input as input_ with time.now_ns as now with data.limits as limits
}
