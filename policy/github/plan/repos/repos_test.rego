package github.plan.repos_test

import data.github.plan.repos as plan

# Inputs are cut-down `terraform show -json` plans of the repos root: only the fields the rules read.

repo(key, actions, before, after) := {
	"address": sprintf("github_repository.this[%q]", [key]),
	"mode": "managed",
	"type": "github_repository",
	"index": key,
	"change": {"actions": actions, "before": before, "after": after},
}

sub(type, key, actions) := {
	"address": sprintf("%s.this[%q]", [type, key]),
	"mode": "managed",
	"type": type,
	"index": key,
	"change": {"actions": actions, "before": {}, "after": {}},
}

live := {"name": "app-one", "archived": false}

archived := {"name": "app-one", "archived": true}

test_a_plan_with_ordinary_changes_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["no-op"], live, live),
		sub("github_repository_collaborators", "app-one", ["update"]),
		sub("github_repository_environment", "app-one/production", ["create"]),
		repo("app-two", ["create"], null, {"name": "app-two", "archived": false}),
	]}
}

test_an_empty_plan_passes if {
	count(plan.deny) == 0 with input as {}
}

test_replacing_an_environment_is_refused if {
	denials := plan.deny with input as {"resource_changes": [sub("github_repository_environment", "app-one/production", ["delete", "create"])]}
	count(denials) == 1
}

test_replacing_collaborators_create_first_is_refused if {
	denials := plan.deny with input as {"resource_changes": [sub("github_repository_collaborators", "app-one", ["create", "delete"])]}
	count(denials) == 1
}

test_replacing_a_property_value_and_a_branch_policy_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		sub("github_repository_custom_property", "app-one/secret_scanning", ["delete", "create"]),
		sub("github_repository_environment_deployment_policy", "app-one/production/main", ["delete", "create"]),
	]}
	count(denials) == 2
}

test_deleting_an_environment_alone_is_not_a_replace if {
	count(plan.deny) == 0 with input as {"resource_changes": [sub("github_repository_environment", "app-one/production", ["delete"])]}
}

test_recreating_a_vanished_repository_is_refused if {
	denials := plan.deny with input as {
		"resource_drift": [repo("app-one", ["delete"], live, null)],
		"resource_changes": [repo("app-one", ["create"], null, live)],
	}
	count(denials) == 1
}

test_creating_a_new_repository_with_unrelated_drift_passes if {
	count(plan.deny) == 0 with input as {
		"resource_drift": [repo("app-two", ["update"], live, live)],
		"resource_changes": [repo("app-one", ["create"], null, live)],
	}
}

test_archiving_alone_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["update"], live, archived),
		sub("github_repository_collaborators", "app-one", ["no-op"]),
	]}
}

test_archiving_with_another_change_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		repo("app-one", ["update"], live, archived),
		collaborators(imported, {"team": [{"team_id": "platform-admins", "permission": "admin"}], "user": []}),
	]}
	count(denials) == 1
}

test_archiving_with_a_rename_is_refused if {
	denials := plan.deny with input as {"resource_changes": [repo("app-one", ["update"], live, {"name": "app-renamed", "archived": true})]}
	count(denials) == 1
}

test_creating_an_archived_repository_with_its_grants_is_not_archiving if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["create"], null, archived),
		sub("github_repository_collaborators", "app-one", ["create"]),
		sub("github_repository_custom_property", "app-one/secret_scanning", ["create"]),
	]}
}

test_archiving_one_repository_does_not_block_another if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["update"], live, archived),
		sub("github_repository_collaborators", "app-two", ["update"]),
	]}
}

test_a_write_to_an_archived_repository_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		repo("app-one", ["no-op"], archived, archived),
		sub("github_repository_environment", "App-One/production", ["create"]),
	]}
	count(denials) == 1
}

test_unarchiving_through_the_plan_is_refused if {
	denials := plan.deny with input as {"resource_changes": [repo("app-one", ["update"], archived, live)]}
	count(denials) == 1
}

collaborators(before, after) := {
	"address": "github_repository_collaborators.this[\"app-one\"]",
	"mode": "managed",
	"type": "github_repository_collaborators",
	"index": "app-one",
	"change": {"actions": ["update"], "before": before, "after": after},
}

imported := {"team": [{"team_id": "platform-admins", "permission": "admin"}, {"team_id": "reviewers", "permission": "pull"}], "user": []}

test_moving_an_ignored_team_on_an_archived_repository_is_not_a_write if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["no-op"], archived, archived),
		collaborators(imported, {
			"team": [{"team_id": "platform-admins", "permission": "admin"}],
			"ignore_team": [{"team_id": "reviewers"}],
			"user": [],
			"owner_configured": false,
		}),
	]}
}

test_a_grant_change_with_an_ignored_team_on_an_archived_repository_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		repo("app-one", ["no-op"], archived, archived),
		collaborators(imported, {
			"team": [{"team_id": "platform-admins", "permission": "admin"}],
			"ignore_team": [{"team_id": "reviewers"}],
			"user": [{"username": "someone", "permission": "push"}],
		}),
	]}
	count(denials) == 1
}

test_dropping_a_team_that_is_not_ignored_on_an_archived_repository_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		repo("app-one", ["no-op"], archived, archived),
		collaborators(imported, {"team": [{"team_id": "platform-admins", "permission": "admin"}], "user": []}),
	]}
	count(denials) == 1
}

test_an_untouched_archived_repository_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["no-op"], archived, archived),
		sub("github_repository_collaborators", "app-one", ["no-op"]),
	]}
}

bound_lookup(key) := {"address": sprintf("data.github_repository.bound[%q]", [key]), "mode": "data", "type": "github_repository", "name": "bound", "index": key}

test_creating_a_bound_repository_is_refused if {
	denials := plan.deny with input as {
		"prior_state": {"values": {"root_module": {"resources": [bound_lookup("app-one")]}}},
		"resource_changes": [repo("app-one", ["create"], null, live)],
	}
	count(denials) == 1
}

test_a_bound_lookup_in_the_resource_changes_counts_too if {
	denials := plan.deny with input as {"resource_changes": [bound_lookup("app-one"), repo("app-one", ["create"], null, live)]}
	count(denials) == 1
}

test_creating_an_unbound_repository_passes if {
	count(plan.deny) == 0 with input as {
		"prior_state": {"values": {"root_module": {"resources": [bound_lookup("app-two")]}}},
		"resource_changes": [repo("app-one", ["create"], null, live)],
	}
}

test_a_release_that_deletes_a_branch_policy_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		sub("github_repository_environment", "app-one/production", ["forget"]),
		sub("github_repository_environment_deployment_policy", "app-one/production/main", ["delete"]),
	]}
	count(denials) == 1
}

test_a_release_that_forgets_its_branch_policies_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		sub("github_repository_environment", "app-one/production", ["forget"]),
		sub("github_repository_environment_deployment_policy", "app-one/production/main", ["forget"]),
	]}
}

test_deleting_a_branch_policy_of_a_kept_environment_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		sub("github_repository_environment", "app-one/production", ["no-op"]),
		sub("github_repository_environment_deployment_policy", "app-one/production/main", ["delete"]),
		sub("github_repository_environment", "app-one/staging", ["forget"]),
	]}
}

importing(rc) := object.union(rc, {"change": object.union(rc.change, {"importing": {"id": "app-one"}})})

test_creating_the_grants_of_an_imported_repository_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		importing(repo("app-one", ["no-op"], live, live)),
		sub("github_repository_collaborators", "app-one", ["create"]),
	]}
	count(denials) == 1
}

# An apply that created the repository and stopped before its grants: the next run creates the grants.
test_creating_the_grants_after_a_partial_apply_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-one", ["no-op"], live, live),
		sub("github_repository_collaborators", "app-one", ["create"]),
	]}
}

test_creating_the_grants_of_a_new_repository_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		repo("app-two", ["create"], null, {"name": "app-two", "archived": false}),
		sub("github_repository_collaborators", "app-two", ["create"]),
	]}
}

ruleset(actions, importing, before_rules, after_rules) := ruleset_on(actions, importing, before_rules, after_rules, ["~DEFAULT_BRANCH"], ["~DEFAULT_BRANCH"])

ruleset_on(actions, importing, before_rules, after_rules, before_refs, after_refs) := {
	"address": `github_repository_ruleset.merge["acme-api"]`,
	"mode": "managed",
	"type": "github_repository_ruleset",
	"index": "acme-api",
	"change": object.union(
		{
			"actions": actions,
			"before": {"rules": [before_rules], "conditions": [{"ref_name": [{"include": before_refs, "exclude": []}]}]},
			"after": {"rules": [after_rules], "conditions": [{"ref_name": [{"include": after_refs, "exclude": []}]}]},
		},
		{k: v | some k, v in {"importing": importing}; v != null},
	),
}

takeover := {"id": "acme-api:91001"}

bypass_unread := `plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset whose bypass list this plan cannot read; compare it live before approving`

checks_only := {"deletion": false, "non_fast_forward": false, "pull_request": [], "required_status_checks": [{"strict_required_status_checks_policy": false, "required_check": [{"context": "Terragrunt checks"}]}]}

protect_main := object.union(checks_only, {"deletion": true, "non_fast_forward": true, "pull_request": [{"required_approving_review_count": 1}]})

test_taking_over_a_ruleset_that_loses_rules_warns if {
	warnings := plan.warn with input as {"resource_changes": [ruleset(["update"], takeover, protect_main, checks_only)]}
	warnings == {
		`plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset and drops deletion, non_fast_forward, pull_request from it; the organisation's rulesets must already give them there`,
		bypass_unread,
	}
	count(plan.deny) == 0 with input as {"resource_changes": [ruleset(["update"], takeover, protect_main, checks_only)]}
}

test_taking_over_a_ruleset_with_only_checks_warns_only_about_bypass if {
	plan.warn == {bypass_unread} with input as {"resource_changes": [ruleset(["update"], takeover, checks_only, checks_only)]}
}

test_taking_over_a_ruleset_that_requires_less_warns if {
	before := {"required_status_checks": [{
		"strict_required_status_checks_policy": true,
		"required_check": [{"context": "Terragrunt checks"}, {"context": "Lint"}],
	}]}
	warnings := plan.warn with input as {"resource_changes": [ruleset_on(["update"], takeover, before, checks_only, ["refs/heads/main", "refs/heads/release/**"], ["~DEFAULT_BRANCH"])]}
	warnings == {
		`plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset and no longer requires "Lint"`,
		`plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset and no longer requires branches to be up to date`,
		`plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset and no longer names branch "refs/heads/main"; check it is the same branch, or the rule is lost there`,
		`plan: github_repository_ruleset.merge["acme-api"] takes over a ruleset and no longer names branch "refs/heads/release/**"; check it is the same branch, or the rule is lost there`,
		bypass_unread,
	}
}

test_an_ordinary_ruleset_update_does_not_warn if {
	count(plan.warn) == 0 with input as {"resource_changes": [ruleset(["update"], null, protect_main, checks_only)]}
}

test_a_ruleset_on_an_archived_repository_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		repo("acme-api", ["no-op"], {"name": "acme-api", "archived": true}, {"name": "acme-api", "archived": true}),
		ruleset(["create"], null, {}, checks_only),
	]}
	denials == {`plan: github_repository_ruleset.merge["acme-api"] would change, and repository "acme-api" is archived`}
}
