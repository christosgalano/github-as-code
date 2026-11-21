package github.plan.identity_test

import data.github.plan.identity as plan

# Inputs are cut-down `terraform show -json` plans of the identity root: only the fields the rules read.

change(type, key, actions, before, after) := {
	"address": sprintf("%s.this[%q]", [type, key]),
	"mode": "managed",
	"type": type,
	"index": key,
	"change": {"actions": actions, "before": before, "after": after},
}

owner := {"username": "example-owner", "role": "admin"}

member := {"username": "example-dev", "role": "member"}

test_ordinary_changes_pass if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team", "acme-web-developers", ["update"], {"name": "a"}, {"name": "b"}),
		change("github_team", "acme-new-developers", ["create"], null, {"name": "c"}),
		change("github_membership", "example-dev", ["delete"], member, null),
		change("github_membership", "example-owner", ["update"], owner, member),
	]}
}

test_an_empty_plan_passes if {
	count(plan.deny) == 0 with input as {}
}

test_replacing_a_team_is_refused if {
	denials := plan.deny with input as {"resource_changes": [change("github_team", "acme-web-developers", ["delete", "create"], {}, {})]}
	count(denials) == 1
}

test_deleting_a_team_alone_is_not_a_replace if {
	count(plan.deny) == 0 with input as {"resource_changes": [change("github_team", "acme-old-developers", ["delete"], {}, null)]}
}

test_an_owner_leaving_the_organisation_is_refused if {
	denials := plan.deny with input as {"resource_changes": [change("github_membership", "example-owner", ["delete"], owner, null)]}
	count(denials) == 1
}

test_an_owner_made_a_member_first_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [change("github_membership", "example-owner", ["update"], owner, member)]}
}

test_creating_the_membership_of_an_active_member_is_refused if {
	denials := plan.deny with input as {
		"variables": {"active_members": {"value": ["example-dev"]}},
		"resource_changes": [change("github_membership", "Example-Dev", ["create"], null, member)],
	}
	count(denials) == 1
}

test_inviting_someone_new_passes if {
	count(plan.deny) == 0 with input as {
		"variables": {"active_members": {"value": ["example-dev"]}},
		"resource_changes": [change("github_membership", "example-new", ["create"], null, {"username": "example-new", "role": "member"})],
	}
}

imported(rc) := object.union(rc, {"change": object.union(rc.change, {"importing": {"id": "123"}})})

test_creating_the_members_of_an_imported_team_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		imported(change("github_team", "acme-web-developers", ["no-op"], {}, {})),
		change("github_team_members", "acme-web-developers", ["create"], null, {}),
	]}
	count(denials) == 1
}

# A team made while its only invitee was pending has no member list; once they accept, the next run creates it.
test_a_first_member_after_acceptance_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [change("github_team", "acme-new-developers", ["create"], null, {})]}
	count(plan.deny) == 0 with input as {
		"variables": {"active_members": {"value": ["example-dev"]}},
		"resource_changes": [
			change("github_team", "acme-new-developers", ["no-op"], {}, {}),
			change("github_team_members", "acme-new-developers", ["create"], null, {}),
		],
	}
}

test_creating_the_members_of_a_new_team_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team", "acme-new-developers", ["create"], null, {}),
		change("github_team_members", "acme-new-developers", ["create"], null, {}),
	]}
}
