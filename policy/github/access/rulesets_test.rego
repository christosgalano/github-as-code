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
	control_only := {"names": ["github-as-code"]}
	every invalid in [
		ruleset_for(control_only, {"required_status_checks": {"checks": [{"context": "check"}]}}, {}),
		ruleset_for(control_only, required_checks, {"bypass": [{"team": "acme-web-developers"}]}),
		ruleset_for(control_only, required_checks, {"bypass": [{"actor_type": "RepositoryRole", "actor_id": 5}]}),
	] {
		access.deny == {required_checks_warning} with input as array.concat(base, [invalid]) with data.limits as strict_limits with time.now_ns as now
	}
	good := ruleset_for(control_only, required_checks, {"bypass": [{"actor_type": "OrganizationAdmin"}]})
	count(access.deny) == 0 with input as array.concat(base, [good]) with data.limits as strict_limits with time.now_ns as now
}

# A repository's merge block: acme-api requires "check", as its own CI reports it, and is in the ci: shared group.
merge_repo := file("repos/acme-api.yaml", {
	"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "actions": true,
	"properties": {"ci": "shared"},
	"merge": {"required_checks": [{"context": "check", "app": "github-actions"}]},
})

ci_property := file("org/properties/ci.yaml", {"type": "single_select", "allowed_values": ["shared", "other"], "editable_by": "org_actors"})

# The warnings these tests are about; the base input has others (the control repository's required checks).
ruleset_warnings(warnings) := {w | some w in warnings; regex.match(`^(merge-check|ruleset-)`, w)}

# A warning, not a refusal: moving a check from merge: to a group needs both until the organisation ruleset is live.
test_a_repository_check_an_org_ruleset_also_requires_on_that_branch_warns if {
	every repositories in [{"all": true}, {"names": ["acme-*"]}, {"property": {"name": "ci", "values": ["shared"]}}] {
		inputs := array.concat(base, [merge_repo, ci_property, ruleset_for(repositories, required_checks, {})])
		count({m | some m in access.deny; startswith(m, "merge-check")}) == 0 with input as inputs with data.limits as limits with time.now_ns as now
		warnings := access.warn with input as inputs with data.limits as limits with time.now_ns as now
		`merge-check-is-not-the-organisations: acme-api requires "check", which org/rulesets/checks.yaml also requires there; remove it from merge once that is live` in warnings
	}
}

test_a_repository_check_is_its_own_where_the_org_ruleset_does_not_reach_cover_or_enforce if {
	every case in [
		ruleset_for({"names": ["acme-frontend"]}, required_checks, {}),
		ruleset_for({"names": ["acme-*"]}, required_checks, {"branches": ["refs/heads/release/**"]}),
		ruleset_for({"all": true, "exclude": ["acme-api"]}, required_checks, {}),
		ruleset_for({"property": {"name": "ci", "values": ["other"]}}, required_checks, {}),
		ruleset_for({"names": ["acme-api"]}, required_checks, {"enforcement": "evaluate"}),
	] {
		inputs := array.concat(base, [merge_repo, ci_property, case])
		warnings := access.warn with input as inputs with data.limits as limits with time.now_ns as now
		count({w | some w in warnings; startswith(w, "merge-check")}) == 0
	}
}

test_a_ruleset_selecting_an_undefined_property_or_value_is_denied if {
	every case in [
		[{"name": "cii", "values": ["shared"]}, "ruleset-selects-a-defined-property: checks selects by cii, which has no file in org/properties/"],
		[{"name": "ci", "values": ["sahred"]}, "ruleset-selects-a-defined-property: checks selects ci = sahred, which the property does not allow"],
	] {
		inputs := array.concat(base, [ci_property, ruleset_for({"property": case[0]}, {"deletion": true}, {})])
		access.deny == {case[1]} with input as inputs with data.limits as limits with time.now_ns as now
	}
}

test_a_defined_property_and_value_pass if {
	owner := file("org/properties/owner.yaml", {"type": "string"})
	every repositories in [
		{"property": {"name": "ci", "values": ["shared", "other"]}},
		{"property": {"name": "owner", "values": ["anything"]}},
	] {
		inputs := array.concat(base, [ci_property, owner, ruleset_for(repositories, {"deletion": true}, {})])
		count(access.deny) == 0 with input as inputs with data.limits as limits with time.now_ns as now
	}
}

test_a_true_false_selector_takes_true_or_false if {
	flag := file("org/properties/flag.yaml", {"type": "true_false"})
	good := ruleset_for({"property": {"name": "flag", "values": ["true"]}}, {"deletion": true}, {})
	count(access.deny) == 0 with input as array.concat(base, [flag, good]) with data.limits as limits with time.now_ns as now
	bad := ruleset_for({"property": {"name": "flag", "values": ["yes"]}}, {"deletion": true}, {})
	access.deny == {"ruleset-selects-a-defined-property: checks selects flag = yes, which the property does not allow"} with input as array.concat(base, [flag, bad]) with data.limits as limits with time.now_ns as now
}

# Without the property files in the input, an unknown name cannot be told from a run that left them out.
test_a_selector_is_not_judged_without_the_property_files if {
	inputs := array.concat(base, [ruleset_for({"property": {"name": "cii", "values": ["shared"]}}, {"deletion": true}, {})])
	count(access.deny) == 0 with input as inputs with data.limits as limits with time.now_ns as now
}

test_a_selector_property_repository_admins_can_change_warns if {
	editable := file("org/properties/ci.yaml", {"type": "single_select", "allowed_values": ["shared"], "editable_by": "org_and_repo_actors"})
	org := ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, {"deletion": true}, {})
	warnings := access.warn with input as array.concat(base, [editable, org]) with data.limits as limits with time.now_ns as now
	ruleset_warnings(warnings) == {"ruleset-selector-is-org-only: checks selects by ci, which repository admins can change; set editable_by: org_actors"}
}

test_a_selector_property_only_the_organisation_sets_passes if {
	org := ruleset_for({"property": {"name": "ci", "values": ["true"]}}, {"deletion": true}, {})
	every definition in [{"type": "true_false"}, {"type": "true_false", "editable_by": "org_actors"}] {
		inputs := array.concat(base, [file("org/properties/ci.yaml", definition), org])
		warnings := access.warn with input as inputs with data.limits as limits with time.now_ns as now
		count(ruleset_warnings(warnings)) == 0
	}
}

no_actions_repo(properties) := file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "properties": properties})

checks_can_run_denial := "ruleset-checks-can-run: org/rulesets/checks.yaml requires GitHub Actions checks on acme-api, which cannot run Actions (its file does not say actions: true)"

actions_policy(enabled) := file("org/actions.yaml", {"enabled_repositories": enabled, "allowed_actions": "selected"})

test_a_ruleset_with_actions_checks_needs_actions_where_it_applies if {
	archived := file("repos/acme-old.yaml", {"name": "acme-old", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "archived": true, "properties": {"ci": "shared"}})
	every rules in [
		required_checks,
		{"required_workflows": [{"repository": "acme-workflows", "path": ".github/workflows/ci.yml", "ref": "refs/heads/main"}]},
	] {
		org := ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, rules, {})
		inputs := array.concat(base, [actions_policy("selected"), ci_property, no_actions_repo({"ci": "shared"}), archived, org])
		access.deny == {checks_can_run_denial} with input as inputs with data.limits as limits with time.now_ns as now
	}
}

test_a_ruleset_that_needs_no_actions_or_is_not_enforced_passes_without_them if {
	other_app := {"required_status_checks": {"checks": [{"context": "check", "integration_id": 42}]}}
	every org in [
		ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, other_app, {}),
		ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, {"pull_request": {"approvals": 2}}, {}),
		ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, required_checks, {"enforcement": "evaluate"}),
		ruleset_for({"property": {"name": "ci", "values": ["other"]}}, required_checks, {}),
	] {
		count(access.deny) == 0 with input as array.concat(base, [ci_property, no_actions_repo({"ci": "shared"}), org]) with data.limits as limits with time.now_ns as now
	}
}

test_a_property_default_puts_a_repository_in_the_group if {
	defaulted := file("org/properties/ci.yaml", {"type": "single_select", "required": true, "allowed_values": ["shared", "none"], "default": "shared", "editable_by": "org_actors"})
	org := ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, required_checks, {})
	denials := access.deny with input as array.concat(base, [actions_policy("selected"), defaulted, no_actions_repo({}), org]) with data.limits as limits with time.now_ns as now
	checks_can_run_denial in denials

	# A file that sets another value is out of the group (acme-frontend, which sets none, is still in it).
	not checks_can_run_denial in access.deny with input as array.concat(base, [actions_policy("selected"), defaulted, no_actions_repo({"ci": "none"}), org]) with data.limits as limits with time.now_ns as now

	# GitHub gives a default only to a required property: an optional one's default puts nobody in the group.
	optional := file("org/properties/ci.yaml", {"type": "single_select", "allowed_values": ["shared", "none"], "default": "shared", "editable_by": "org_actors"})
	not checks_can_run_denial in access.deny with input as array.concat(base, [actions_policy("selected"), optional, no_actions_repo({}), org]) with data.limits as limits with time.now_ns as now
}

# The control repository is reached by a property default too: its required checks count.
test_a_property_default_reaches_the_control_repository if {
	defaulted := file("org/properties/ci.yaml", {"type": "single_select", "required": true, "allowed_values": ["shared"], "default": "shared"})
	org := ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, required_checks, {})
	inputs := array.concat([f | some f in base; f.path != "repos/acme-frontend.yaml"], [defaulted, org])
	warnings := access.warn with input as inputs with data.limits as limits with time.now_ns as now
	not required_checks_warning in warnings
}

# Where every repository runs Actions (enabled_repositories: all, or no org/actions.yaml and so GitHub's default), a file needs no
# actions: true for a ruleset's checks to report; with none, no repository can run them.
test_a_ruleset_with_actions_checks_follows_the_organisations_actions_policy if {
	org := ruleset_for({"property": {"name": "ci", "values": ["shared"]}}, required_checks, {})
	repo := no_actions_repo({"ci": "shared"})
	every policy in [[actions_policy("all")], []] {
		inputs := array.flatten([base, policy, [ci_property, repo, org]])
		count({m | some m in access.deny; startswith(m, "ruleset-checks-can-run")}) == 0 with input as inputs with data.limits as limits with time.now_ns as now
	}

	none := array.concat(base, [actions_policy("none"), ci_property, repo, org])
	"ruleset-checks-can-run: org/rulesets/checks.yaml requires GitHub Actions checks on acme-api, which cannot run Actions (org/actions.yaml has enabled_repositories: none)" in access.deny with input as none with data.limits as limits with time.now_ns as now
}
