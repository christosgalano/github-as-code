package github.access_test

import data.github.access

test_a_ruleset_bypass_team_must_have_a_file if {
	ruleset := file("org/rulesets/release.yaml", {"name": "Release", "enforcement": "active", "bypass": [{"team": "acme-web-developers"}, {"team": "acme-ghost"}, {"actor_type": "OrganizationAdmin"}]})
	denials := access.deny with input as array.concat(base, [ruleset]) with time.now_ns as now with data.limits as limits
	denials == {"ruleset-bypass-team-is-known: release lets acme-ghost bypass"}
}

test_a_ruleset_without_bypass_passes if {
	ruleset := file("org/rulesets/release.yaml", {"name": "Release", "enforcement": "active"})
	count(access.deny) == 0 with input as array.concat(base, [ruleset]) with time.now_ns as now with data.limits as limits
}

test_a_missing_control_repository_is_denied if {
	input_ := [f | some f in base; f.path != "repos/github-as-code.yaml"]
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"control-repository-runs-actions: github-as-code has no file in repos/"}
}

test_no_repository_files_means_nothing_to_report_about_the_control_repository if {
	no_repos := [f | some f in base; not startswith(f.path, "repos/")]
	not "control-repository-runs-actions: github-as-code has no file in repos/" in access.deny with input as no_repos with time.now_ns as now with data.limits as limits
}

test_the_control_repository_must_run_actions if {
	others := [f | some f in base; f.path != "repos/github-as-code.yaml"]
	every actions in [false, null, "true"] {
		control := file("repos/github-as-code.yaml", {"name": "github-as-code", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "actions": actions})
		access.deny == {"control-repository-runs-actions: github-as-code does not have actions: true"} with input as array.concat(others, [control]) with time.now_ns as now with data.limits as limits
	}
}

no_actions := file("org/actions.yaml", {"enabled_repositories": "none", "allowed_actions": "selected"})

test_the_control_repository_cannot_run_actions_where_the_organisation_enables_none if {
	denials := access.deny with input as array.concat(base, [no_actions]) with time.now_ns as now with data.limits as limits
	denials == {"control-repository-runs-actions: org/actions.yaml has enabled_repositories: none, so github-as-code cannot run Actions"}
}

test_selected_or_all_repositories_leave_the_control_repository_alone if {
	every enabled in ["selected", "all"] {
		actions := file("org/actions.yaml", {"enabled_repositories": enabled, "allowed_actions": "selected"})
		count(access.deny) == 0 with input as array.concat(base, [actions]) with time.now_ns as now with data.limits as limits
	}
}

test_an_empty_actions_file_is_not_a_problem_for_this_rule if {
	count({m | some m in access.deny; startswith(m, "control-repository-runs-actions")}) == 0 with input as array.concat(base, [file("org/actions.yaml", null)]) with time.now_ns as now with data.limits as limits
}

required_checks := {"required_status_checks": {"checks": [{"context": "check", "integration_id": 15368}]}}

ruleset_for(repositories, rules, extra) := file("org/rulesets/checks.yaml", object.union({"name": "Checks", "enforcement": "active", "target": "branch", "repositories": repositories, "rules": rules}, extra))

required_checks_warning := "control-repository-has-required-checks: no active ruleset requires App-bound status checks on github-as-code with only Owners able to bypass; add one"

test_the_control_repository_warns_without_a_ruleset_with_required_checks if {
	warnings := access.warn with input as base with time.now_ns as now with data.limits as limits
	required_checks_warning in warnings
	count(access.deny) == 0 with input as base with time.now_ns as now with data.limits as limits
}

test_a_ruleset_that_reaches_the_control_repository_with_required_checks_silences_the_warning if {
	every repositories in [
		{"all": true},
		{"names": ["github-as-code"]},
		{"names": ["github-*"]},
		{"all": true, "exclude": ["acme-*"]},
		{"names": ["github-*"], "exclude": ["acme-*"]},
	] {
		input_ := array.concat(base, [ruleset_for(repositories, required_checks, {})])
		warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
		not required_checks_warning in warnings
	}
}

test_the_required_checks_must_be_the_workflow_s_context_names if {
	named := object.union(limits, {"control_checks": ["checks"]})
	other := array.concat(base, [ruleset_for({"all": true}, required_checks, {})])
	"control-repository-has-required-checks: the rulesets on github-as-code do not require checks; require them by these context names" in access.warn with input as other with time.now_ns as now with data.limits as named

	right := {"required_status_checks": {"checks": [{"context": "checks", "integration_id": 15368}, {"context": "gitleaks", "integration_id": 15368}]}}
	warnings := access.warn with input as array.concat(base, [ruleset_for({"all": true}, right, {})]) with time.now_ns as now with data.limits as named
	count({w | some w in warnings; startswith(w, "control-repository-has-required-checks")}) == 0
}

test_a_property_ruleset_reaches_a_repository_that_sets_the_property if {
	repositories := {"property": {"name": "secret_scanning", "values": ["true"]}}
	control := file("repos/github-as-code.yaml", {"name": "github-as-code", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "actions": true, "properties": {"secret_scanning": true}})
	input_ := array.concat([f | some f in base; f.path != "repos/github-as-code.yaml"], [control, ruleset_for(repositories, required_checks, {})])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	not required_checks_warning in warnings

	other := array.concat(base, [ruleset_for(repositories, required_checks, {})])
	required_checks_warning in access.warn with input as other with time.now_ns as now with data.limits as limits
}

test_a_ruleset_that_does_not_count_leaves_the_warning if {
	every case in [
		ruleset_for({"names": ["acme-frontend"]}, required_checks, {}),
		ruleset_for({"names": ["github-*"], "exclude": ["github-as-code"]}, required_checks, {}),
		ruleset_for({"all": true, "exclude": ["github-*"]}, required_checks, {}),
		ruleset_for({"all": true}, {"deletion": true}, {}),
		ruleset_for({"all": true}, required_checks, {"enforcement": "evaluate"}),
		ruleset_for({"all": true}, required_checks, {"enforcement": "disabled"}),
		ruleset_for({"all": true}, required_checks, {"target": "tag"}),
	] {
		warnings := access.warn with input as array.concat(base, [case]) with time.now_ns as now with data.limits as limits
		required_checks_warning in warnings
	}
}

test_a_ruleset_that_does_not_cover_main_leaves_the_warning if {
	every extra in [
		{"branches": ["refs/heads/release/*"]},
		{"branches": ["~ALL"], "branches_exclude": ["~DEFAULT_BRANCH"]},
		{"branches_exclude": ["refs/heads/main"]},
	] {
		warnings := access.warn with input as array.concat(base, [ruleset_for({"all": true}, required_checks, extra)]) with time.now_ns as now with data.limits as limits
		required_checks_warning in warnings
	}
}

test_a_ruleset_on_main_by_pattern_counts if {
	warnings := access.warn with input as array.concat(base, [ruleset_for({"all": true}, required_checks, {"branches": ["refs/heads/main"]})]) with time.now_ns as now with data.limits as limits
	not required_checks_warning in warnings
}

test_enforcing_control_checks_requires_the_named_app_and_an_owner_only_bypass if {
	strict_limits := object.union(limits, {"control_checks": ["check"], "enforce_control_checks": true})
	every invalid in [
		ruleset_for({"all": true}, {"required_status_checks": {"checks": [{"context": "check"}]}}, {}),
		ruleset_for({"all": true}, required_checks, {"bypass": [{"team": "acme-web-developers"}]}),
		ruleset_for({"all": true}, required_checks, {"bypass": [{"actor_type": "RepositoryRole", "actor_id": 5}]}),
	] {
		access.deny == {required_checks_warning} with input as array.concat(base, [invalid]) with data.limits as strict_limits with time.now_ns as now
	}
	good := ruleset_for({"all": true}, required_checks, {"bypass": [{"actor_type": "OrganizationAdmin"}]})
	count(access.deny) == 0 with input as array.concat(base, [good]) with data.limits as strict_limits with time.now_ns as now
}

test_a_repository_check_already_required_by_the_org_on_that_branch_is_denied if {
	repo := file("repos/acme-api.yaml", {
		"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "actions": true,
		"merge": {"required_checks": [{"context": "check", "app": "github-actions"}]},
	})
	org := ruleset_for({"names": ["acme-api"]}, required_checks, {})
	denials := access.deny with input as array.concat(base, [repo, org]) with data.limits as limits with time.now_ns as now
	denials == {`merge-check-is-not-the-organisations: acme-api requires "check", which org/rulesets/checks.yaml already requires there; remove it from merge`}
}

test_the_same_check_can_be_required_on_distinct_branches if {
	repo := file("repos/acme-api.yaml", {
		"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "actions": true,
		"merge": {"required_checks": [{"context": "check", "app": "github-actions"}]},
	})
	org := ruleset_for({"names": ["acme-api"]}, required_checks, {"branches": ["refs/heads/release/**"]})
	count(access.deny) == 0 with input as array.concat(base, [repo, org]) with data.limits as limits with time.now_ns as now
}
