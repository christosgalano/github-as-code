package github.ruleset_test

import data.github.ruleset

# What a ruleset's shape allows (names, enforcement, how it reaches repositories, approval counts) is the JSON Schema's job:
# schemas/tests/invalid/org-ruleset/. These rules judge what goes with what, and who may bypass.

valid := {
	"name": "branch-protection-strict",
	"enforcement": "active",
	"repositories": {"property": {"name": "branch_protection", "values": ["strict"]}},
	"rules": {"deletion": true, "pull_request": {"approvals": 1}},
}

test_a_valid_ruleset_has_no_denials if {
	count(ruleset.deny) == 0 with input as valid
}

with_bypass(entries) := object.union(valid, {"bypass": entries})

test_a_bypass_team_is_valid if {
	count(ruleset.deny) == 0 with input as with_bypass([{"team": "platform-admins"}])
}

test_a_bypass_actor_names_exactly_one_account if {
	every entry in [{"app": "a", "team": "b"}, {"bypass_mode": "always"}, {"team": "platform-admins", "actor_type": "Team"}] {
		"ruleset \"branch-protection-strict\": a bypass actor sets exactly one of app, team, or actor_type" in ruleset.deny with input as with_bypass([entry])
	}
}

test_an_app_never_bypasses if {
	every entry in [
		{"app": "github-as-code-write", "bypass_mode": "always"},
		{"app": "github-as-code-write", "bypass_mode": "pull_request"},
		{"app": "github-as-code-write"},
	] {
		ruleset.deny == {"ruleset-bypass-is-not-an-app: ruleset \"branch-protection-strict\": app github-as-code-write may not bypass it"} with input as with_bypass([entry])
	}
}

test_the_integration_actor_type_is_an_app if {
	ruleset.deny == {"ruleset-bypass-is-not-an-app: ruleset \"branch-protection-strict\": actor type Integration may not bypass it"} with input as with_bypass([{"actor_type": "Integration", "actor_id": 42, "bypass_mode": "always"}])
}

test_other_actor_types_may_bypass if {
	count(ruleset.deny) == 0 with input as with_bypass([
		{"actor_type": "OrganizationAdmin", "bypass_mode": "always"},
		{"actor_type": "RepositoryRole", "actor_id": 5, "bypass_mode": "pull_request"},
	])
}

test_an_entry_naming_a_team_and_an_app_is_denied_twice if {
	denials := ruleset.deny with input as with_bypass([{"team": "platform-admins", "app": "some-app", "bypass_mode": "always"}])
	count(denials) == 2
	"ruleset-bypass-is-not-an-app: ruleset \"branch-protection-strict\": team platform-admins may not bypass it" in denials
}

test_owners_bypassing_always_is_not_warned if {
	count(ruleset.warn) == 0 with input as with_bypass([{"actor_type": "OrganizationAdmin", "bypass_mode": "always"}])
}

test_a_team_bypassing_in_pull_request_mode_is_not_warned if {
	count(ruleset.warn) == 0 with input as with_bypass([{"team": "platform-admins", "bypass_mode": "pull_request"}])
}

test_a_team_bypassing_always_is_warned if {
	ruleset.warn == {"ruleset \"branch-protection-strict\": team platform-admins bypasses a required pull request always; use pull_request mode"} with input as with_bypass([{"team": "platform-admins", "bypass_mode": "always"}])
	count(ruleset.deny) == 0 with input as with_bypass([{"team": "platform-admins", "bypass_mode": "always"}])
}

test_an_app_bypassing_always_is_denied_and_not_also_warned if {
	count(ruleset.warn) == 0 with input as with_bypass([{"app": "some-app", "bypass_mode": "always"}])
}

test_an_entry_with_a_raw_actor_type_bypassing_always_is_warned_by_that_type if {
	ruleset.warn == {"ruleset \"branch-protection-strict\": actor type RepositoryRole bypasses a required pull request always; use pull_request mode"} with input as with_bypass([{"actor_type": "RepositoryRole", "actor_id": 5, "bypass_mode": "always"}])
}

test_a_team_bypassing_a_ruleset_without_a_pull_request_rule_always_is_not_warned if {
	tags := object.union(object.remove(with_bypass([{"team": "platform-admins", "bypass_mode": "always"}]), ["rules"]), {"rules": {"creation": true, "deletion": true}})
	count(ruleset.warn) == 0 with input as tags
}

push_ruleset := {
	"name": "Restrict .github",
	"enforcement": "evaluate",
	"target": "push",
	"repositories": {"all": true},
	"rules": {"file_path_restriction": [".github/**"]},
}

test_a_push_ruleset_restricts_file_paths if {
	count(ruleset.deny) == 0 with input as push_ruleset
}

test_a_push_ruleset_takes_no_branches if {
	denials := ruleset.deny with input as object.union(push_ruleset, {"branches": ["~ALL"], "branches_exclude": ["refs/heads/main"]})
	denials == {
		"ruleset \"Restrict .github\": a push ruleset takes no branches",
		"ruleset \"Restrict .github\": a push ruleset takes no branches_exclude",
	}
}

test_a_file_path_restriction_needs_the_push_target if {
	denials := ruleset.deny with input as object.union(push_ruleset, {"target": "branch"})
	denials == {"ruleset \"Restrict .github\": file_path_restriction needs target push"}
}
