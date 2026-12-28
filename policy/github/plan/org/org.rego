# METADATA
# scope: package
# description: |
#   The plan gate of the org root: rules over its saved plan, as `terraform show -json` writes it. The org-plan job runs them before
#   org-apply is asked to approve; a denial stops the run, so nothing is applied. They refuse what would reset an organisation-wide
#   control. docs/operations/checks.md says what to do for each.
# entrypoint: true
package github.plan.org

managed contains rc if {
	some rc in object.get(input, "resource_changes", [])
	rc.mode == "managed"
}

replaced(rc) if {
	"delete" in rc.change.actions
	"create" in rc.change.actions
}

# The organisation-wide resources: each holds a setting for every repository, so destroying one resets it to GitHub's default.
whole_organisation := {
	"github_organization_custom_properties",
	"github_organization_settings",
	"github_actions_organization_permissions",
	"github_actions_organization_workflow_permissions",
}

# The settings that always exist in GitHub, one per organisation. A new custom property, by contrast, is a real create.
always_exist := {
	"github_organization_settings",
	"github_actions_organization_permissions",
	"github_actions_organization_workflow_permissions",
}

# METADATA
# title: No ruleset or repository role is replaced.
# description: |
#   A replaced ruleset is briefly gone and comes back with a new id and the bypass list of the file, so a protection lapses. A replaced
#   repository role gets a new id, and every team that holds it loses it until repos applies again.
deny contains msg if {
	some rc in managed
	rc.type in {"github_organization_ruleset", "github_organization_repository_role"}
	replaced(rc)
	msg := sprintf("plan: %s would be replaced (deleted, then created); change it in place", [rc.address])
}

# METADATA
# title: No organisation-wide setting is destroyed.
# description: The resources also keep prevent_destroy; this stops the plan before the approval with the reason.
deny contains msg if {
	some rc in managed
	rc.type in whole_organisation
	"delete" in rc.change.actions
	msg := sprintf("plan: %s would be destroyed, which resets it to GitHub's default for the whole organisation", [rc.address])
}

# METADATA
# title: No organisation-wide setting is created.
# description: |
#   The settings and the two Actions policies always exist in GitHub. A create means its import was left out, and the apply would overwrite the live setting
#   without the plan showing what it was.
deny contains msg if {
	some rc in managed
	rc.type in always_exist
	"create" in rc.change.actions
	not "delete" in rc.change.actions
	msg := sprintf("plan: %s would be created, but it always exists in GitHub; import it, so the plan shows what changes", [rc.address])
}

# METADATA
# title: The base permission stays none.
# description: |
#   A base permission above none gives every member, present and future, access to every repository without a grant anyone reviews.
#   Access is a grant to a team or a person, or an organisation role.
deny contains msg if {
	some rc in managed
	rc.type == "github_organization_settings"
	writes_base := object.get(object.get(rc.change, "after", {}), "default_repository_permission", "none")
	writes_base != "none"
	msg := sprintf("plan: the organisation's base permission would become %q; it stays none, and access is granted to teams or people", [writes_base])
}

# METADATA
# title: A required property is not updated with an empty default.
# description: |
#   terraform/org ignores a custom property's default_value: provider 6.13.0 reads a true_false default back empty
#   (integrations/terraform-provider-github#3580), so every plan would set it again. An update of the property then sends the
#   empty default the state holds, which GitHub refuses, or clears, for a required property. To change an existing property, lift
#   that ignore_changes in the same pull request (docs/operations/known-limitations.md#property-default).
deny contains msg if {
	some rc in managed
	rc.type == "github_organization_custom_properties"
	"update" in rc.change.actions
	after := object.get(rc.change, "after", {})
	after.required == true
	object.get(after, "default_value", "") in {"", null}
	msg := sprintf(
		"plan: %s would be updated with an empty default_value, which a required property cannot have; %s",
		[rc.address, "lift ignore_changes = [default_value] in terraform/org/main.tf in this pull request (known-limitations, property default)"],
	)
}

# METADATA
# title: An update does not clear the organisation's profile.
# description: |
#   The profile is often set in GitHub's pages, and a field config/org/settings.yaml leaves out is planned as empty. Taking one from
#   a value to empty either clears the public profile, or, where the provider leaves an empty field out of the request, shows the
#   same change on every plan. Write the live value into settings.yaml; to clear a field on purpose, clear it in GitHub first.
deny contains msg if {
	some rc in managed
	rc.type == "github_organization_settings"
	"update" in rc.change.actions
	before := object.get(rc.change, "before", {})
	after := object.get(rc.change, "after", {})
	some field in profile_fields
	not is_empty(object.get(before, field, null))
	is_empty(object.get(after, field, null))
	msg := sprintf("plan: %s would clear the organisation's %s (%q); write the live value into config/org/settings.yaml", [rc.address, field, before[field]])
}

# The organisation's public profile, which the settings resource writes.
profile_fields := ["name", "company", "email", "blog", "location", "twitter_username", "description"]

is_empty(null)

is_empty(value) if trim_space(value) == ""
