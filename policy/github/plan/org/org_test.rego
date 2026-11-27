package github.plan.org_test

import data.github.plan.org as plan

# Inputs are cut-down `terraform show -json` plans of the org root: only the fields the rules read.

change(type, key, actions) := {
	"address": sprintf("%s.this[%q]", [type, key]),
	"mode": "managed",
	"type": type,
	"index": key,
	"change": {"actions": actions, "before": {}, "after": {}},
}

test_ordinary_changes_pass if {
	count(plan.deny) == 0 with input as {"resource_changes": [
		change("github_organization_ruleset", "baseline", ["update"]),
		change("github_organization_ruleset", "new-rule", ["create"]),
		change("github_organization_ruleset", "old-rule", ["delete"]),
		change("github_organization_repository_role", "release", ["update"]),
		change("github_organization_settings", "this", ["update"]),
	]}
}

test_an_empty_plan_passes if {
	count(plan.deny) == 0 with input as {}
}

test_replacing_a_ruleset_or_a_role_is_refused if {
	denials := plan.deny with input as {"resource_changes": [
		change("github_organization_ruleset", "baseline", ["delete", "create"]),
		change("github_organization_repository_role", "release", ["create", "delete"]),
	]}
	count(denials) == 2
}

test_destroying_an_organisation_wide_setting_is_refused if {
	every type in [
		"github_organization_custom_properties",
		"github_organization_settings",
		"github_actions_organization_permissions",
		"github_actions_organization_workflow_permissions",
	] {
		denials := plan.deny with input as {"resource_changes": [change(type, "this", ["delete"])]}
		count(denials) == 1
	}
}

test_creating_an_organisation_wide_setting_is_refused if {
	every type in [
		"github_organization_settings",
		"github_actions_organization_permissions",
		"github_actions_organization_workflow_permissions",
	] {
		denials := plan.deny with input as {"resource_changes": [change(type, "this", ["create"])]}
		count(denials) == 1
	}
}

test_defining_a_new_custom_property_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [change("github_organization_custom_properties", "branch_protection", ["create"])]}
}

setting(after) := {
	"address": "github_organization_settings.this[0]",
	"mode": "managed",
	"type": "github_organization_settings",
	"index": 0,
	"change": {"actions": ["update"], "before": {"default_repository_permission": "none"}, "after": after},
}

test_widening_the_base_permission_is_refused if {
	denials := plan.deny with input as {"resource_changes": [setting({"default_repository_permission": "read"})]}
	count(denials) == 1
}

test_a_settings_change_that_keeps_none_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [setting({"default_repository_permission": "none", "billing_email": "x"})]}
}

property(actions, after) := object.union(change("github_organization_custom_properties", "secret_scanning", actions), {"change": {"actions": actions, "before": {}, "after": after}})

test_a_required_property_updated_with_an_empty_default_is_refused if {
	every after in [
		{"required": true, "default_value": ""},
		{"required": true, "default_value": null},
		{"required": true},
	] {
		count(plan.deny) == 1 with input as {"resource_changes": [property(["update"], after)]}
	}
}

test_a_property_update_with_its_default_passes if {
	count(plan.deny) == 0 with input as {"resource_changes": [property(["update"], {"required": true, "default_value": "false"})]}
	count(plan.deny) == 0 with input as {"resource_changes": [property(["update"], {"required": false, "default_value": ""})]}
	count(plan.deny) == 0 with input as {"resource_changes": [property(["create"], {"required": true, "default_value": "false"})]}
}
