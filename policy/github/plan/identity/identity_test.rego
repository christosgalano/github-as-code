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

sync_link(ids) := {"team_slug": "acme-web-qa", "group": [{"group_id": id, "group_name": upper(id), "group_description": "d"} | some id in ids]}

synced := sync_link(["g1"])

msg_replaced := "plan: the identity provider groups of team acme-web-qa would be replaced, which empties the team until GitHub fills it again; change them in GitHub first, then record them (team-changes.md#change-a-teams-groups)"

# Provider 6.13.0 replaces a team synchronization link when the number of groups changes ([A] -> [A, B], [A, C] -> [A]).
test_replacing_a_team_sync_link_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["delete", "create"], synced, sync_link(["g1", "g2"])),
	]}
	denials == {msg_replaced}
}

test_replacing_a_team_sync_link_with_fewer_groups_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["delete", "create"], sync_link(["g1", "g3"]), synced),
	]}
	denials == {msg_replaced}
}

# It updates in place when the number stays ([A] -> [B], [A, B] -> [A, C]): one call, still a change to the groups.
test_updating_a_team_sync_link_to_other_groups_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["update"], sync_link(["g1", "g2"]), sync_link(["g1", "g3"])),
	]}
	denials == {"plan: the identity provider groups of team acme-web-qa would be changed from g1, g2 to g1, g3; change them in GitHub first, then record them (team-changes.md#change-a-teams-groups)"}
}

test_updating_a_team_sync_link_to_one_other_group_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["update"], synced, sync_link(["g2"])),
	]}
	count(denials) == 1
}

test_updating_only_a_group_description_passes if {
	described := {"team_slug": "acme-web-qa", "group": [{"group_id": "g1", "group_name": "G1", "group_description": "other"}]}
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["update"], synced, described),
	]}
}

test_removing_a_team_sync_link_from_a_team_that_stays_is_refused if {
	denials := plan.deny with input as {"resource_changes": [change("github_team_sync_group_mapping", "acme-web-qa", ["delete"], synced, null)]}
	count(denials) == 1
}

test_removing_a_link_cleared_in_github_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["delete"], {"team_slug": "acme-web-qa", "group": []}, null),
	]}
}

test_removing_the_link_of_a_team_that_goes_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team", "acme-web-qa", ["delete"], {}, null),
		change("github_team_sync_group_mapping", "acme-web-qa", ["delete"], synced, null),
	]}
}

test_creating_links_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["create"], null, synced),
		change("github_emu_group_mapping", "acme-web-developers", ["create"], null, {"group_id": 101}),
	]}
}

# A link to groups added after GitHub held it empty: the number changes, so a replace, of a link that holds no group.
test_filling_an_empty_link_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team_sync_group_mapping", "acme-web-qa", ["delete", "create"], {"team_slug": "acme-web-qa", "group": []}, synced),
	]}
}

test_replacing_an_emu_group_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_emu_group_mapping", "acme-web-developers", ["delete", "create"], {"group_id": 101}, {"group_id": 102}),
	]}
	count(denials) == 1
}

test_removing_an_emu_group_from_a_team_that_stays_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_emu_group_mapping", "acme-web-developers", ["delete"], {"group_id": 101}, null),
	]}
	count(denials) == 1
}

test_updating_an_emu_link_that_keeps_its_group_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_emu_group_mapping", "acme-web-developers", ["update"], {"group_id": 101, "team_slug": "a"}, {"group_id": 101, "team_slug": "b"}),
	]}
}

# An import (the record of a link changed in GitHub, under Enterprise Managed Users) changes nothing.
test_importing_a_link_passes if {
	imported := {
		"address": "github_emu_group_mapping.this[\"acme-web-developers\"]",
		"mode": "managed",
		"type": "github_emu_group_mapping",
		"index": "acme-web-developers",
		"change": {"actions": ["no-op"], "before": {"group_id": 102}, "after": {"group_id": 102}, "importing": {"id": "102:acme-web-developers"}},
	}
	count(plan.deny) == 0 with input as {"resource_changes": [imported]}
}

test_creating_the_members_of_a_new_team_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_team", "acme-new-developers", ["create"], null, {}),
		change("github_team_members", "acme-new-developers", ["create"], null, {}),
	]}
}
