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

profile_update(before, after) := object.union(setting({}), {"change": {"actions": ["update"], "before": before, "after": after}})

live_profile := {
	"default_repository_permission": "none",
	"name": "Acme",
	"company": "Acme Inc",
	"email": "hello@acme.example",
	"blog": "https://acme.example",
	"location": "Athens",
	"twitter_username": "acme",
	"description": "Acme's code",
}

test_an_update_that_clears_a_profile_field_is_refused if {
	every field in ["name", "company", "email", "blog", "location", "twitter_username", "description"] {
		every emptied in [null, "", " "] {
			after := object.union(live_profile, {field: emptied})
			denials := plan.deny with input as {"resource_changes": [profile_update(live_profile, after)]}
			denials == {sprintf("plan: github_organization_settings.this[0] would clear the organisation's %s (%q); write the live value into config/org/settings.yaml", [field, live_profile[field]])}
		}

		# A field the file leaves out is planned as absent.
		denials := plan.deny with input as {"resource_changes": [profile_update(live_profile, object.remove(live_profile, [field]))]}
		count(denials) == 1
	}
}

test_an_update_that_keeps_or_changes_the_profile_passes if {
	every after in [
		live_profile,
		object.union(live_profile, {"description": "Acme's new code", "location": "Berlin"}),
		object.union(live_profile, {"members_can_create_repositories": false}),
	] {
		count(plan.deny) == 0 with input as {"resource_changes": [profile_update(live_profile, after)]}
	}
}

test_an_empty_profile_field_may_stay_empty if {
	before := object.union(live_profile, {"blog": "", "twitter_username": null})
	count(plan.deny) == 0 with input as {"resource_changes": [profile_update(before, object.remove(before, ["blog", "twitter_username"]))]}
}

settings_change(actions, before, after) := {
	"address": "github_organization_settings.this[0]",
	"mode": "managed",
	"type": "github_organization_settings",
	"index": 0,
	"change": {"actions": actions, "before": before, "after": after},
}

clearing(denials) := {m | some m in denials; contains(m, "would clear the organisation's")}

# Only an update is judged: a create has nothing to clear, and a no-op or a replace with a field missing from after is not an update
# (other gates refuse a create or a replace of the settings).
test_only_an_update_is_judged_as_clearing_the_profile if {
	after := object.remove(live_profile, ["description"])
	every change in [
		settings_change(["create"], null, after),
		settings_change(["no-op"], live_profile, after),
		settings_change(["delete", "create"], live_profile, after),
	] {
		count(clearing(plan.deny)) == 0 with input as {"resource_changes": [change]}
	}

	# The same before and after as an update is refused.
	count(clearing(plan.deny)) == 1 with input as {"resource_changes": [settings_change(["update"], live_profile, after)]}
}
