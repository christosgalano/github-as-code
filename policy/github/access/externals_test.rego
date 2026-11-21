package github.access_test

import data.github.access

test_external_never_holds_admin if {
	input_ := with_vendor({}, {"example-vendor-2": "admin"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-admin: example-vendor-2 on acme-api"}
}

test_external_maintain_needs_an_exception if {
	without := with_vendor({}, {"example-vendor-2": "maintain"})
	denials := access.deny with input as without with time.now_ns as now with data.limits as limits
	denials == {"external-maintain-needs-an-exception: example-vendor-2 on acme-api"}

	blank := with_vendor({"exception": "  "}, {"example-vendor-2": "maintain"})
	count(access.deny) == 1 with input as blank with time.now_ns as now with data.limits as limits

	with_reason := with_vendor({"exception": "Releases the vendor's package"}, {"example-vendor-2": "maintain"})
	count(access.deny) == 0 with input as with_reason with time.now_ns as now with data.limits as limits
}

test_external_push_needs_no_exception if {
	pushed := with_vendor({}, {"example-vendor-2": "push"})
	count(access.deny) == 0 with input as pushed with time.now_ns as now with data.limits as limits
}

test_a_members_maintain_is_not_an_external_exception if {
	denials := access.deny with input as with_member_grant("maintain") with time.now_ns as now with data.limits as limits
	denials == {"member-has-no-direct-grants: example-dev-1 on acme-api has maintain"}
}

test_an_external_without_a_grant_warns if {
	warnings := access.warn with input as array.concat(base, [file("externals/example-vendor-2.yaml", vendor)]) with time.now_ns as now with data.limits as limits
	"external-has-a-grant: example-vendor-2 is granted on no repository; remove the file or grant the access" in warnings
}

test_an_external_with_a_grant_does_not_warn if {
	warnings := access.warn with input as base with time.now_ns as now with data.limits as limits
	count([w | some w in warnings; startswith(w, "external-has-a-grant")]) == 0
}

test_an_external_without_a_grant_never_blocks if {
	count(access.deny) == 0 with input as array.concat(base, [file("externals/example-vendor-2.yaml", vendor)]) with time.now_ns as now with data.limits as limits
}

test_a_grant_under_another_case_is_not_a_grant if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", vendor), file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "users": {"Example-Vendor-2": "pull"}})])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"external-has-a-grant: example-vendor-2 is granted on no repository; remove the file or grant the access" in warnings
}

test_external_needs_reason_owner_and_review if {
	input_ := array.concat(base, [file("externals/example-vendor-2.yaml", {"login": "example-vendor-2"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {
		"external-has-reason-owner-and-review: example-vendor-2 has no reason",
		"external-has-reason-owner-and-review: example-vendor-2 has no owner",
		"external-has-reason-owner-and-review: example-vendor-2 has no review_due",
	}
}

test_an_external_reason_of_only_spaces_is_missing if {
	input_ := with_vendor({"reason": "  "}, {"example-vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-has-reason-owner-and-review: example-vendor-2 has no reason"}
}

test_a_field_added_to_an_ignored_external_blocks if {
	input_ := with_vendor({"owner": null}, {"example-vendor-2": "pull"})
	ignores := [{"rule": "external-has-reason-owner-and-review", "subject": "example-vendor-2 has no reason"}]
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignores
	denials == {"external-has-reason-owner-and-review: example-vendor-2 has no owner"}
}

test_an_external_is_not_a_member_in_another_case if {
	input_ := array.concat(base, [file("externals/Example-Lead.yaml", {"login": "Example-Lead", "reason": "x", "owner": "example-lead", "review_due": "2027-03-31"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-a-member: Example-Lead"}
}

test_an_external_owner_is_a_member_in_any_case if {
	input_ := with_vendor({"owner": "Example-Lead"}, {"example-vendor-2": "pull"})
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_external_owner_must_be_a_member if {
	input_ := with_vendor({"owner": "example-nobody"}, {"example-vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-owner-is-a-member: example-vendor-2 owner example-nobody"}
}

test_external_must_not_be_a_member if {
	input_ := array.concat(base, [file("externals/example-lead.yaml", {"login": "example-lead", "reason": "x", "owner": "example-lead", "review_due": "2027-03-31"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-is-not-a-member: example-lead"}
}

# The base set plus a contractor who owns example-vendor-2's access.
owned_by(owner_login, ends) := array.concat(base, [
	file("members/example-owner-1.yaml", {"login": "example-owner-1", "role": "member", "type": "contractor", "ends": ends}),
	file("externals/example-vendor-2.yaml", object.union(vendor, {"owner": owner_login})),
	file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "users": {"example-vendor-2": "pull"}}),
])

test_an_external_whose_owner_has_ended_warns_and_never_blocks if {
	input_ := owned_by("example-owner-1", "2026-11-05")
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"external-owner-has-ended: example-vendor-2 has owner example-owner-1, who ended 2026-11-05; name another owner or remove the grants" in warnings
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_an_owner_who_has_ended_is_found_in_any_case if {
	warnings := access.warn with input as owned_by("Example-Owner-1", "2026-11-06") with time.now_ns as now with data.limits as limits
	"external-owner-has-ended: example-vendor-2 has owner Example-Owner-1, who ended 2026-11-06; name another owner or remove the grants" in warnings
}

test_an_owner_who_ends_later_or_never_does_not_warn if {
	later := access.warn with input as owned_by("example-owner-1", "2026-12-01") with time.now_ns as now with data.limits as limits
	count([w | some w in later; startswith(w, "external-owner-has-ended")]) == 0
	never := access.warn with input as base with time.now_ns as now with data.limits as limits
	count([w | some w in never; startswith(w, "external-owner-has-ended")]) == 0
}

test_identity_provider_owner_need_not_have_a_member_file if {
	no_members := [f |
		some f in array.concat(base, [file("org/organization.yaml", {"organization": {"membership": "identity-provider"}})])
		not startswith(f.path, "members/")
	]
	denials := access.deny with input as no_members with time.now_ns as now with data.limits as limits
	not "external-owner-is-a-member: example-vendor-1 owner example-lead" in denials
}
