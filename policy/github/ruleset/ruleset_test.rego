package github.ruleset_test

import data.github.ruleset

valid := {
	"name": "branch-protection-strict",
	"enforcement": "active",
	"repositories": {"property": {"name": "branch_protection", "values": ["strict"]}},
	"rules": {"deletion": true, "pull_request": {"approvals": 1}},
}

test_a_valid_ruleset_has_no_denials if {
	count(ruleset.deny) == 0 with input as valid
}

without_repositories := object.remove(valid, ["repositories"])

test_all_repositories_is_valid if {
	count(ruleset.deny) == 0 with input as object.union(without_repositories, {"repositories": {"all": true}})
}

test_missing_fields_are_denied if {
	count(ruleset.deny) == 4 with input as {}
}

test_a_name_with_spaces_and_slashes_is_valid if {
	count(ruleset.deny) == 0 with input as object.union(valid, {"name": "Branch protection"})
}

test_name_must_be_a_short_string if {
	some bad in ["", 5, sprintf("%0101d", [1])]
	denials := ruleset.deny with input as object.union(valid, {"name": bad})
	count(denials) >= 1
}

test_enforcement_must_be_known if {
	denials := ruleset.deny with input as object.union(valid, {"enforcement": "on"})
	count(denials) == 1
}

test_both_ways_to_reach_repositories_are_denied if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {"all": true, "property": {"name": "x", "values": ["y"]}}})
	count(denials) == 1
}

test_neither_way_to_reach_repositories_is_denied if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {}})
	count(denials) == 1
}

test_a_property_condition_needs_values if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {"property": {"name": "branch_protection", "values": []}}})
	count(denials) == 1
}

test_approvals_must_be_a_small_whole_number if {
	some bad in [-1, 11, 1.5, "two"]
	denials := ruleset.deny with input as object.union(valid, {"rules": {"pull_request": {"approvals": bad}}})
	count(denials) == 1
}

test_names_is_a_valid_way_to_reach_repositories if {
	count(ruleset.deny) == 0 with input as object.union(without_repositories, {"repositories": {"names": ["platform-*"]}})
}

test_all_with_exclusions_is_valid if {
	count(ruleset.deny) == 0 with input as object.union(without_repositories, {"repositories": {"all": true, "exclude": ["legacy-api"]}})
}

test_names_cannot_be_empty if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {"names": []}})
	count(denials) == 1
}

test_exclude_must_be_a_list if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {"all": true, "exclude": "legacy-api"}})
	count(denials) == 1
}

test_exclude_does_not_go_with_a_property if {
	denials := ruleset.deny with input as object.union(valid, {"repositories": {"property": {"name": "x", "values": ["y"]}, "exclude": ["a"]}})
	count(denials) == 1
}

test_two_ways_including_names_are_denied if {
	denials := ruleset.deny with input as object.union(without_repositories, {"repositories": {"all": true, "names": ["a"]}})
	count(denials) == 1
}

test_a_bypass_app_is_valid if {
	count(ruleset.deny) == 0 with input as object.union(valid, {"bypass": [{"app": "github-as-code-write", "bypass_mode": "always"}]})
}

test_a_bypass_team_is_valid if {
	count(ruleset.deny) == 0 with input as object.union(valid, {"bypass": [{"team": "platform-admins"}]})
}

test_a_bypass_actor_names_exactly_one_account if {
	some entry in [{"app": "a", "team": "b"}, {"bypass_mode": "always"}]
	denials := ruleset.deny with input as object.union(valid, {"bypass": [entry]})
	count(denials) == 1
}

test_a_bypass_mode_must_be_known if {
	denials := ruleset.deny with input as object.union(valid, {"bypass": [{"team": "platform-admins", "bypass_mode": "sometimes"}]})
	count(denials) == 1
}

test_an_actor_type_must_be_known if {
	denials := ruleset.deny with input as object.union(valid, {"bypass": [{"actor_type": "Everyone"}]})
	count(denials) == 1
}

with_bypass(entries) := object.union(valid, {"bypass": entries})

test_owners_bypassing_always_is_not_warned if {
	count(ruleset.warn) == 0 with input as with_bypass([{"actor_type": "OrganizationAdmin", "bypass_mode": "always"}])
}

test_a_team_bypassing_in_pull_request_mode_is_not_warned if {
	count(ruleset.warn) == 0 with input as with_bypass([{"team": "platform-admins", "bypass_mode": "pull_request"}])
}

test_a_team_bypassing_always_is_warned if {
	ruleset.warn == {"ruleset \"branch-protection-strict\": team platform-admins bypasses a required pull request always; use pull_request mode"} with input as with_bypass([{"team": "platform-admins", "bypass_mode": "always"}])
}

test_an_app_bypassing_always_is_warned_but_not_denied if {
	count(ruleset.warn) == 1 with input as with_bypass([{"app": "some-app", "bypass_mode": "always"}])
	count(ruleset.deny) == 0 with input as with_bypass([{"app": "some-app", "bypass_mode": "always"}])
}

test_an_entry_naming_two_accounts_is_denied_without_a_conflict if {
	count(ruleset.deny) == 1 with input as with_bypass([{"team": "platform-admins", "app": "some-app", "bypass_mode": "always"}])
	count(ruleset.warn) == 1 with input as with_bypass([{"team": "platform-admins", "app": "some-app", "bypass_mode": "always"}])
}

test_a_team_bypassing_a_ruleset_without_a_pull_request_rule_always_is_not_warned if {
	tags := object.union(object.remove(with_bypass([{"team": "platform-admins", "bypass_mode": "always"}]), ["rules"]), {"rules": {"creation": true, "deletion": true}})
	count(ruleset.warn) == 0 with input as tags
}
