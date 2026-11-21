package github.access_test

import data.github.access

test_an_owner_must_be_on_the_list_of_owners if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"organisation-owner-is-listed: example-owner"}
}

test_a_listed_owner_passes_without_regard_to_case if {
	input_ := array.concat(base, [file("members/example-owner.yaml", {"login": "example-owner", "role": "admin"})])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.owners.logins as ["Example-Owner"]
}

test_a_member_must_say_who_they_are if {
	input_ := array.concat(base, [
		bare("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "email": "example-dev-1@example.com"}),
		bare("members/example-dev-2.yaml", {"login": "example-dev-2", "role": "member", "email": " ", "type": "employee", "company": "Example Co"}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {
		"member-is-identified: example-dev-1 is missing type, company",
		"member-is-identified: example-dev-2 is missing email",
	}
}

test_known_debt_lets_an_unidentified_member_pass if {
	input_ := array.concat(base, [bare("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member"})])
	ignore := [{"rule": "member-is-identified", "subject": "example-dev-1 is missing email, type, company"}]
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignore
}

test_a_contractor_needs_an_end_date if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"member-contractor-has-an-end-date: example-dev-1 is a contractor without ends"}

	null_ends := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor", "ends": null})])
	denials_null := access.deny with input as null_ends with time.now_ns as now with data.limits as limits
	denials_null == {"member-contractor-has-an-end-date: example-dev-1 is a contractor without ends"}
}

test_a_member_without_an_id_warns_and_one_with_an_id_does_not if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "id": 1001, "role": "member"})])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"identity-has-an-id: members/example-lead.yaml has no id" in warnings
	not "identity-has-an-id: members/example-dev-1.yaml has no id" in warnings
}

test_an_external_without_an_id_warns_and_never_blocks if {
	input_ := with_vendor({}, {"example-vendor-2": "pull"})
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"identity-has-an-id: externals/example-vendor-2.yaml has no id" in warnings
	not "identity-has-an-id: externals/example-vendor-1.yaml has no id" in warnings
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_null_id_counts_as_none if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "id": null, "role": "member"})])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"identity-has-an-id: members/example-dev-1.yaml has no id" in warnings
}

test_two_members_with_one_id_are_denied if {
	input_ := array.concat(base, [
		file("members/example-dev-1.yaml", {"login": "example-dev-1", "id": 1001, "role": "member"}),
		file("members/example-dev-2.yaml", {"login": "example-dev-2", "id": 1001, "role": "member"}),
	])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"identity-id-is-unique: id 1001 is in members/example-dev-1.yaml, members/example-dev-2.yaml"}
}

test_a_member_and_an_external_share_one_id_space if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "id": 3001, "role": "member"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"identity-id-is-unique: id 3001 is in externals/example-vendor-1.yaml, members/example-dev-1.yaml"}
}

test_two_repositories_with_one_id_are_denied if {
	input_ := array.concat(base, [file("repos/acme-api.yaml", {"name": "acme-api", "id": 77, "team": "acme-web-developers", "access": {"acme-web-developers": "push"}})])
	other := array.concat(input_, [file("repos/acme-web.yaml", {"name": "acme-web", "id": 77, "team": "acme-web-developers", "access": {"acme-web-developers": "push"}})])
	denials := access.deny with input as other with time.now_ns as now with data.limits as limits
	denials == {"identity-id-is-unique: id 77 is in repos/acme-api.yaml, repos/acme-web.yaml"}
}

test_a_user_id_and_a_repository_id_may_be_equal if {
	input_ := array.concat(base, [
		file("members/example-dev-1.yaml", {"login": "example-dev-1", "id": 500, "role": "member"}),
		file("repos/acme-api.yaml", {"name": "acme-api", "id": 500, "team": "acme-web-developers", "access": {"acme-web-developers": "push"}}),
	])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_files_without_an_id_do_not_share_one if {
	input_ := array.concat(base, [
		file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member"}),
		file("members/example-dev-2.yaml", {"login": "example-dev-2", "id": null, "role": "member"}),
		file("members/example-dev-3.yaml", {"login": "example-dev-3", "id": null, "role": "member"}),
	])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}
