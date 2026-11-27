package github.access

# Organisation rulesets (org/rulesets/<name>.yaml), and what the access rules check about them: that a bypass team exists, and that
# the repository which runs this repository's own pipeline runs Actions and has a ruleset that requires status checks.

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
#  The repository that holds this configuration (limits.control_repository) has a file in repos/ and runs Actions: its
#  pipeline plans and applies every change, and cannot run where Actions are off. The organisation's Actions policy
#  (org/actions.yaml) does not switch them off for every repository either (enabled_repositories: none). With no repository file
#  at all nothing is managed yet, so the missing file is not reported.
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
# title: The control repository has required checks.
# description: |
#  An active branch ruleset must reach the control repository and require status checks from a named App. An organisation
#  can enforce this after configuring its control repository and organisation ruleset.
control_check_problem contains msg if {
	control_repository
	control_repository in object.keys(repos)
	count(control_required_contexts) == 0
	msg := sprintf("control-repository-has-required-checks: no active ruleset requires App-bound status checks on %s with only Owners able to bypass; add one", [control_repository])
}

# METADATA
# title: The control repository's required checks are its workflow's.
# description: |
#  A ruleset requires checks there, but not every context in limits.control_checks: a renamed job would pass the first rule while
#  nothing that runs is required.
control_check_problem contains msg if {
	control_repository
	control_repository in object.keys(repos)
	count(control_required_contexts) > 0
	missing := control_checks - control_required_contexts
	count(missing) > 0
	msg := sprintf("control-repository-has-required-checks: the rulesets on %s do not require %s; require them by these context names", [control_repository, concat(", ", sort(missing))])
}

enforce_control_checks if data.limits.enforce_control_checks == true

warn contains msg if {
	not enforce_control_checks
	some msg in control_check_problem
}

deny contains msg if {
	enforce_control_checks
	some msg in control_check_problem
}

deny contains msg if some msg in duplicate_merge_checks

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
# title: A repository check belongs in one ruleset at the same scope.
# description: Require a context once where the organisation and repository rulesets cover the same branch.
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
	msg := sprintf("merge-check-is-not-the-organisations: %s requires %q, which org/rulesets/%s.yaml already requires there; remove it from merge", [name, check.context, ruleset_name])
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
# or a custom property value the repository file sets.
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
	value := object.get(repos[name], "properties", {})[property.name]
	sprintf("%v", [value]) in property.values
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
