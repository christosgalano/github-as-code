package github.access

# Organisation rulesets (org/rulesets/<name>.yaml), and what the access rules check about them: that a bypass team exists, that a
# ruleset selecting by a custom property (a group) names one that exists and is set by the organisation only, that its checks can
# run where it applies, and that the repository which runs this repository's own pipeline runs Actions and has a ruleset that
# requires status checks.

# METADATA
# title: A ruleset's bypass teams exist.
# description: A team that may bypass a ruleset has a file in teams/, so a removed or misspelled team does not leave a bypass nobody reviews.
problem contains msg if {
	some name, ruleset in rulesets
	is_object(ruleset)
	some bypass in object.get(ruleset, "bypass", [])
	is_object(bypass)
	team := object.get(bypass, "team", null)
	team != null
	not team in object.keys(teams)
	msg := sprintf("ruleset-bypass-team-is-known: %s lets %s bypass", [name, team])
}

# METADATA
# title: The control repository runs Actions.
# description: |
#   The repository that holds this configuration (limits.control_repository) has a file in repos/ and runs Actions: its
#   pipeline plans and applies every change, and cannot run where Actions are off. The organisation's Actions policy
#   (org/actions.yaml) does not switch them off for every repository either (enabled_repositories: none). With no repository file
#   at all nothing is managed yet, so the missing file is not reported.
problem contains msg if {
	control_repository
	count(repos) > 0
	not control_repository in object.keys(repos)
	msg := sprintf("control-repository-runs-actions: %s has no file in repos/", [control_repository])
}

problem contains msg if {
	control_repository
	control_repository in object.keys(repos)
	object.get(object.get(repos, control_repository, {}), "actions", false) != true
	msg := sprintf("control-repository-runs-actions: %s does not have actions: true", [control_repository])
}

problem contains msg if {
	control_repository
	is_object(org_actions)
	org_actions.enabled_repositories == "none"
	msg := sprintf("control-repository-runs-actions: org/actions.yaml has enabled_repositories: none, so %s cannot run Actions", [control_repository])
}

# METADATA
# title: A ruleset selects repositories by a property value that exists.
# description: |
#   A ruleset that selects repositories by a custom property names a property in org/properties/ and only values it allows
#   (`true` or `false` for a true_false property, one of `allowed_values` for a single select). A misspelled name or value selects
#   no repository, and the rule it carries applies nowhere without any error. Checked when the property files are in the input.
problem contains msg if {
	count(properties) > 0
	some name, ruleset in rulesets
	property := ruleset_property(ruleset)
	not property.name in object.keys(properties)
	msg := sprintf("ruleset-selects-a-defined-property: %s selects by %s, which has no file in org/properties/", [name, property.name])
}

problem contains msg if {
	some name, ruleset in rulesets
	property := ruleset_property(ruleset)
	definition := properties[property.name]
	is_object(definition)
	object.get(definition, "type", null) != "string"
	some value in object.get(property, "values", [])
	not sprintf("%v", [value]) in property_values(definition)
	msg := sprintf("ruleset-selects-a-defined-property: %s selects %s = %v, which the property does not allow", [name, property.name, value])
}

# METADATA
# title: A ruleset's checks can run where it applies.
# description: |
#   An active ruleset that requires a GitHub Actions check or a required workflow blocks every pull request in a repository that does
#   not run Actions: the check never reports. Every repository it reaches (by all, by name, or by a property value the file sets or
#   a required property's default), unless archived, runs Actions under the organisation's Actions policy (runs_actions). The control
#   repository has its own rule (control-repository-runs-actions).
problem contains msg if {
	some ruleset_name, ruleset in rulesets
	is_object(ruleset)
	ruleset.enforcement == "active"
	needs_actions(ruleset)
	some name, repo in repos
	is_object(repo)
	object.get(repo, "archived", false) != true
	not runs_actions(repo)
	name != control_repository
	ruleset_reaches(ruleset, name)
	msg := sprintf("ruleset-checks-can-run: org/rulesets/%s.yaml requires GitHub Actions checks on %s, which cannot run Actions (%s)", [ruleset_name, name, actions_reason])
}

# Whether a repository may run Actions under org/actions.yaml: every repository with enabled_repositories: all, or without the file
# (the organisation's own setting is then not known here, and GitHub's default is all); only those whose file says actions: true
# with selected; none with none.
runs_actions(_) if org_actions_scope == "all"

runs_actions(repo) if {
	org_actions_scope == "selected"
	repo.actions == true
}

default org_actions_scope := "all"

org_actions_scope := scope if {
	is_object(org_actions)
	scope := object.get(org_actions, "enabled_repositories", "all")
}

default actions_reason := "its file does not say actions: true"

actions_reason := "org/actions.yaml has enabled_repositories: none" if org_actions_scope == "none"

# The property selector of a ruleset ({name, values}), undefined when it selects repositories another way.
ruleset_property(ruleset) := property if {
	is_object(ruleset)
	property := object.get(object.get(ruleset, "repositories", {}), "property", null)
	is_object(property)
}

property_values(definition) := {"true", "false"} if definition.type == "true_false"

property_values(definition) := {v | some v in object.get(definition, "allowed_values", [])} if definition.type != "true_false"

needs_actions(ruleset) if count(object.get(object.get(ruleset, "rules", {}), "required_workflows", [])) > 0

needs_actions(ruleset) if {
	some check in ruleset_checks(ruleset)
	check.integration_id == actions_app_id
}

# METADATA
# title: The control repository has required checks.
# description: |
#   An active branch ruleset must reach the control repository and require status checks from a named App. An organisation
#   can enforce this after configuring its control repository and organisation ruleset.
control_check_problem contains msg if {
	control_repository
	control_repository in object.keys(repos)
	count(control_required_contexts) == 0
	msg := sprintf("control-repository-has-required-checks: no active ruleset requires App-bound status checks on %s with only Owners able to bypass; add one", [control_repository])
}

# METADATA
# title: The control repository's required checks are its workflow's.
# description: |
#   A ruleset requires checks there, but not every context in limits.control_checks: a renamed job would pass the first rule while
#   nothing that runs is required.
control_check_problem contains msg if {
	control_repository
	control_repository in object.keys(repos)
	count(control_required_contexts) > 0
	missing := control_checks - control_required_contexts
	count(missing) > 0
	msg := sprintf("control-repository-has-required-checks: the rulesets on %s do not require %s; require them by these context names", [control_repository, concat(", ", sort(missing))])
}

enforce_control_checks if data.limits.enforce_control_checks == true

# METADATA
# scope: rule
# title: A property that selects a ruleset is set by the organisation only.
# description: |
#   Advisory. A repository admin who can edit the property can take the repository out of the ruleset it selects. A property used
#   as a ruleset selector has editable_by: org_actors (the default when the field is left out).
warn contains msg if {
	some name, ruleset in rulesets
	property := ruleset_property(ruleset)
	definition := properties[property.name]
	is_object(definition)
	object.get(definition, "editable_by", "org_actors") != "org_actors"
	msg := sprintf("ruleset-selector-is-org-only: %s selects by %s, which repository admins can change; set editable_by: org_actors", [name, property.name])
}

warn contains msg if {
	not enforce_control_checks
	some msg in control_check_problem
}

warn contains msg if some msg in duplicate_merge_checks

deny contains msg if {
	enforce_control_checks
	some msg in control_check_problem
}

# The checks count when they require a specific App and only organisation Owners can bypass.

control_required_contexts contains check.context if {
	some ruleset in rulesets
	is_object(ruleset)
	ruleset.enforcement == "active"
	object.get(ruleset, "target", "branch") == "branch"
	ruleset_reaches(ruleset, control_repository)
	covers_default_branch(ruleset)
	every actor in object.get(ruleset, "bypass", []) {
		actor.actor_type == "OrganizationAdmin"
	}
	some check in ruleset_checks(ruleset)
	is_number(check.integration_id)
	check.integration_id > 0
}

ruleset_checks(ruleset) := object.get(object.get(object.get(ruleset, "rules", {}), "required_status_checks", {}), "checks", [])

# METADATA
# title: A repository check belongs in one ruleset at the same scope, for long.
# description: |
#   Advisory. Require a context once where the organisation and repository rulesets cover the same branch: a check an active
#   organisation ruleset already requires there belongs to it, not to the repository's `merge:` block too. A warning, not a
#   refusal: moving a check from `merge:` to a group needs both for a while, because repos applies before org, and removing it from
#   `merge:` in the same pull request would leave it unrequired until org applies. Remove it from `merge:` in a later pull request,
#   once the organisation ruleset is live (docs/operations/required-checks.md#move-a-check-to-a-group).
duplicate_merge_checks contains msg if {
	some name, repo in repos
	is_object(repo)
	merge := object.get(repo, "merge", {})
	some check in object.get(merge, "required_checks", [])
	some ruleset_name, ruleset in rulesets
	is_object(ruleset)
	ruleset.enforcement == "active"
	object.get(ruleset, "target", "branch") == "branch"
	ruleset_reaches(ruleset, name)
	branches_overlap(merge, ruleset)
	some org_check in ruleset_checks(ruleset)
	org_check.context == check.context
	msg := sprintf(
		"merge-check-is-not-the-organisations: %s requires %q, which org/rulesets/%s.yaml also requires there; remove it from merge once that is live",
		[name, check.context, ruleset_name],
	)
}

branches_overlap(merge, ruleset) if {
	merge_branches := object.get(merge, "branches", ["~DEFAULT_BRANCH"])
	org_branches := object.get(ruleset, "branches", ["~DEFAULT_BRANCH"])
	some branch in array.concat(merge_branches, org_branches)
	ref := default_ref(branch)
	matches_ref(merge_branches, ref)
	matches_ref(org_branches, ref)
	not matches_ref(object.get(ruleset, "branches_exclude", []), ref)
}

default_ref("~DEFAULT_BRANCH") := "refs/heads/main"

default_ref(branch) := branch if branch != "~DEFAULT_BRANCH"

matches_ref(patterns, _) if "~ALL" in patterns

matches_ref(patterns, ref) if {
	some branch in patterns
	pattern := default_ref(branch)
	pattern != "~ALL"
	pattern == ref
}

matches_ref(patterns, ref) if {
	some branch in patterns
	glob.match(default_ref(branch), ["/"], ref)
}

# Whether a ruleset's `repositories` selector reaches a repository: all of them (less the excluded), a name or glob in names,
# or a custom property value the repository file sets, or, when the file does not set it, the default of a required property (GitHub
# gives a default only to a required property).
ruleset_reaches(ruleset, name) if {
	selector := object.get(ruleset, "repositories", {})
	selector.all == true
	not ruleset_excludes(selector, name)
}

ruleset_reaches(ruleset, name) if {
	selector := object.get(ruleset, "repositories", {})
	not ruleset_excludes(selector, name)
	some pattern in object.get(selector, "names", [])
	glob.match(pattern, [], name)
}

ruleset_reaches(ruleset, name) if {
	property := ruleset.repositories.property
	default_value := property_default(property.name)
	value := object.get(object.get(repos[name], "properties", {}), property.name, default_value)
	value != null
	sprintf("%v", [value]) in property.values
}

# The default GitHub gives a repository that sets no value of the property: a required property's, else none.
default property_default(_) := null

property_default(name) := value if {
	definition := object.get(properties, name, {})
	definition.required == true
	value := object.get(definition, "default", null)
}

ruleset_excludes(selector, name) if {
	some pattern in object.get(selector, "exclude", [])
	glob.match(pattern, [], name)
}

# Whether a branch ruleset applies to the default branch, where changes merge: `branches` (default ~DEFAULT_BRANCH) names it, ~ALL,
# or a pattern that matches main, and `branches_exclude` does not take it out again.
names_default_branch(refs) if "~DEFAULT_BRANCH" in refs

names_default_branch(refs) if "~ALL" in refs

names_default_branch(refs) if {
	some ref in refs
	glob.match(ref, ["/"], "refs/heads/main")
}

covers_default_branch(ruleset) if {
	names_default_branch(object.get(ruleset, "branches", ["~DEFAULT_BRANCH"]))
	not names_default_branch(object.get(ruleset, "branches_exclude", []))
}
