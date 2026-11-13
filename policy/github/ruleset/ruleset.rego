# METADATA
# scope: package
# description: |
#  Rules for an organisation ruleset entry. Input is one file from config/org/rulesets/, for example:
#    name: branch-protection-strict
#    enforcement: active
#    repositories:
#      property: {name: branch_protection, values: [strict]}
#    rules:
#      deletion: true
# entrypoint: true
package github.ruleset

enforcements := {"active", "evaluate", "disabled"}

bypass_modes := {"always", "pull_request"}

actor_types := {"Integration", "OrganizationAdmin", "RepositoryRole", "Team", "DeployKey"}

max_name_length := 100

# METADATA
# title: A ruleset needs a name, an enforcement, and the repositories it applies to.
# description: The entry must set name, enforcement, repositories, and rules.
deny contains msg if {
	some field in ["name", "enforcement", "repositories", "rules"]
	object.get(input, field, null) == null
	msg := sprintf("ruleset entry: %q is required", [field])
}

# METADATA
# title: A ruleset name is a short, non-empty string.
# description: The name is what GitHub shows. Existing rulesets have names with spaces and slashes, so it is not a slug.
deny contains msg if {
	name := object.get(input, "name", null)
	name != null
	not valid_name(name)
	msg := sprintf("ruleset %v: the name must be a string of 1 to %d characters", [name, max_name_length])
}

# METADATA
# title: Enforcement is known.
# description: Enforcement is active, evaluate, or disabled.
deny contains msg if {
	enforcement := object.get(input, "enforcement", null)
	enforcement != null
	not enforcement in enforcements
	msg := sprintf("ruleset %q: enforcement %q is not one of %s", [input.name, enforcement, concat(", ", sort(enforcements))])
}

# METADATA
# title: A ruleset names exactly one way to reach repositories.
# description: |
#  All repositories (with optional exclusions), the repositories whose name matches, or the repositories that have a
#  custom property value. Never two and never none. The provider rejects the combinations later with a worse message.
deny contains msg if {
	repositories := object.get(input, "repositories", null)
	is_object(repositories)
	count([key | some key in ["all", "names", "property"]; object.get(repositories, key, null) != null]) != 1
	msg := sprintf("ruleset %q: repositories must set exactly one of all, names, or property", [input.name])
}

# METADATA
# title: A list of names is not empty, and exclude goes with all or names.
# description: names needs at least one pattern, and exclude (a list) only makes sense next to all or names.
deny contains msg if {
	repositories := object.get(input, "repositories", null)
	is_object(repositories)
	names := object.get(repositories, "names", null)
	names != null
	not is_non_empty_list(names)
	msg := sprintf("ruleset %q: repositories.names needs at least one name or pattern", [input.name])
}

deny contains msg if {
	repositories := object.get(input, "repositories", null)
	is_object(repositories)
	object.get(repositories, "exclude", null) != null
	not is_list(repositories.exclude)
	msg := sprintf("ruleset %q: repositories.exclude must be a list", [input.name])
}

deny contains msg if {
	repositories := object.get(input, "repositories", null)
	is_object(repositories)
	object.get(repositories, "exclude", null) != null
	object.get(repositories, "property", null) != null
	msg := sprintf("ruleset %q: repositories.exclude does not go with property", [input.name])
}

# METADATA
# title: Each bypass actor names one account and a known mode.
# description: |
#  An entry of bypass is a GitHub App (app: slug), a team (team: slug), or a raw actor_type, never more than one of them.
#  The mode is always or pull_request.
deny contains msg if {
	msg := sprintf("ruleset %q: a bypass actor sets exactly one of app, team, or actor_type", [input.name])
	some entry in object.get(input, "bypass", [])
	accounts := [key | some key in ["app", "team", "actor_type"]; object.get(entry, key, null) != null]
	count(accounts) != 1
}

deny contains msg if {
	some entry in object.get(input, "bypass", [])
	mode := object.get(entry, "bypass_mode", null)
	mode != null
	not mode in bypass_modes
	msg := sprintf("ruleset %q: bypass_mode %q is not one of %s", [input.name, mode, concat(", ", sort(bypass_modes))])
}

deny contains msg if {
	some entry in object.get(input, "bypass", [])
	actor_type := object.get(entry, "actor_type", null)
	actor_type != null
	not actor_type in actor_types
	msg := sprintf("ruleset %q: actor_type %q is not one of %s", [input.name, actor_type, concat(", ", sort(actor_types))])
}

# METADATA
# title: A property condition names the property and its values.
# description: repositories.property needs a name and at least one value.
deny contains msg if {
	property := object.get(object.get(input, "repositories", {}), "property", null)
	property != null
	not property_is_complete(property)
	msg := sprintf("ruleset %q: repositories.property needs a name and at least one value", [input.name])
}

# METADATA
# title: A pull request rule has a sensible approval count.
# description: Approvals are a whole number from 0 to 10.
deny contains msg if {
	approvals := object.get(object.get(object.get(input, "rules", {}), "pull_request", {}), "approvals", null)
	approvals != null
	not valid_approvals(approvals)
	msg := sprintf("ruleset %q: approvals must be a whole number from 0 to 10, not %v", [input.name, approvals])
}

# METADATA
# title: Only Owners skip a required review.
# description: |
#  On a ruleset that requires a pull request, a team or an App that bypasses in always mode can push straight to the
#  branch, without one. They use pull_request mode (docs/design/permissions-model/org-owners.md). A
#  ruleset without a pull request rule (who may create or delete a release branch or tag) is not judged: always is how the
#  release team uses it. A warning, not a denial, so an existing ruleset can move to pull_request mode in a pull request of its own.
warn contains msg if {
	object.get(object.get(input, "rules", {}), "pull_request", null) != null
	some entry in object.get(input, "bypass", [])
	entry.bypass_mode == "always"
	object.get(entry, "actor_type", "") != "OrganizationAdmin"
	msg := sprintf("ruleset %q: %s bypasses a required pull request always; use pull_request mode", [input.name, bypass_account(entry)])
}

# METADATA
# title: A property condition is complete.
# description: True when the condition has a name and a non-empty list of values.
property_is_complete(property) if {
	is_string(object.get(property, "name", null))
	count(object.get(property, "values", [])) > 0
}

# METADATA
# scope: document
# title: The account a bypass entry names.
# description: For messages. A team, an App, or the raw actor type.
bypass_account(entry) := sprintf("team %s", [entry.team]) if is_string(object.get(entry, "team", null))

bypass_account(entry) := sprintf("app %s", [entry.app]) if {
	not is_string(object.get(entry, "team", null))
	is_string(object.get(entry, "app", null))
}

bypass_account(entry) := sprintf("actor type %v", [entry.actor_type]) if {
	not is_string(object.get(entry, "team", null))
	not is_string(object.get(entry, "app", null))
	object.get(entry, "actor_type", null) != null
}

# METADATA
# title: A valid approval count.
# description: A whole number from 0 to 10.
valid_approvals(approvals) if {
	is_number(approvals)
	approvals == round(approvals)
	approvals >= 0
	approvals <= 10
}

# METADATA
# title: A valid name.
# description: A string of 1 to 100 characters.
valid_name(name) if {
	is_string(name)
	count(name) > 0
	count(name) <= max_name_length
}

# METADATA
# title: A non-empty list.
# description: True for a list with at least one element.
is_non_empty_list(value) if {
	is_array(value)
	count(value) > 0
}

# METADATA
# title: A list.
# description: True for a list.
is_list(value) if is_array(value)
