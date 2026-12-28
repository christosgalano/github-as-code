# METADATA
# scope: package
# description: |
#   Naming and baseline rules for a repository entry. Input is one file from config/repos/, for example:
#     name: shop-frontend
#     team: web-frontend-developers
#     visibility: private
# entrypoint: true
package github.repository

# A name is lowercase kebab-case with at least two parts.
name_pattern := `^[a-z][a-z0-9]*(-[a-z0-9]+)+$`

max_name_length := 50

# What a legacy name is still made of: letters and digits, single hyphens or underscores between them, at most GitHub's
# 100 characters. Loose enough for most adopted names. Any other name follows name_pattern
# and max_name_length, which are stricter.
name_characters := `^[A-Za-z0-9]+([_-][A-Za-z0-9]+)*$`

max_github_name_length := 100

# Names that predate the convention. They skip the naming rules, are reported as a warning, and the list
# only ever shrinks. Loaded as data (data.legacy.repositories); empty means nothing is exempt.
default legacy_names := []

legacy_names := data.legacy.repositories

is_legacy if input.name in legacy_names

# An exception is only a reason when it is a string; the lookup avoids Rego treating a missing field as undefined.
has_exception if is_string(object.get(input, "exception", null))

# The last part of a name says what the repository is. Advisory. Loaded as data (data.naming.repository_workloads,
# policy/data/naming.yaml); empty means no warning.
default workload_types := set()

workload_types := {w | some w in data.naming.repository_workloads}

# The words that mark an environment as production. Loaded as data (data.naming.production_environments, policy/data/naming.yaml);
# empty means no environment counts as production.
production_words contains lower(w) if some w in data.naming.production_environments

# An environment name names production when one of its parts (split on anything but a letter or a digit) is a production word:
# prod, Production, tg-apply-prod and prod:eu do; preprod and product-demo do not.
production_environment(name) if {
	some part in regex.split(`[^a-z0-9]+`, lower(name))
	part in production_words
}

# METADATA
# title: Names are lowercase kebab-case with at least two parts.
# description: Use lowercase letters, digits, and hyphens, start with a letter, and have at least two parts, for example shop-frontend.
naming_violation contains msg if {
	not regex.match(name_pattern, input.name)
	msg := sprintf("repository %q: use lowercase kebab-case with at least two parts, for example shop-frontend", [input.name])
}

# METADATA
# title: Names have a maximum length.
# description: A name is at most 50 characters.
naming_violation contains msg if {
	count(input.name) > max_name_length
	msg := sprintf("repository %q: the name is longer than %d characters", [input.name, max_name_length])
}

# METADATA
# title: A repository with the secret scan runs Actions.
# description: |
#   The Secret Scanning ruleset requires the organisation's scan workflow on every repository whose secret_scanning property is
#   true, and a required workflow runs only where Actions run, so without actions: true no pull request could merge.
deny contains msg if {
	sprintf("%v", [object.get(object.get(input, "properties", {}), "secret_scanning", false)]) == "true"
	object.get(input, "actions", false) != true
	msg := sprintf("repository %q: secret_scanning is true, so the scan workflow must run: set actions: true", [input.name])
}

# METADATA
# title: A repository needs a name, a team, and a visibility.
# description: The entry must set name, team, and visibility.
deny contains msg if {
	some field in ["name", "team", "visibility"]
	not input[field]
	msg := sprintf("repository entry: %q is required", [field])
}

# METADATA
# title: Naming rules apply unless the name is on the legacy list.
# description: The violations of the naming rules block the entry, except for a legacy name.
deny contains msg if {
	not is_legacy
	some msg in naming_violation
}

# METADATA
# title: A legacy name still uses only letters, digits, hyphens and underscores.
# description: |
#   The legacy list exempts a name from the naming rules, not from these characters or GitHub's length limit.
#   A hyphen or underscore sits between letters or digits, never at an end or twice in a row; no dots.
deny contains msg if {
	is_legacy
	is_string(input.name)
	not regex.match(name_characters, input.name)
	msg := sprintf("repository %q: use only letters, digits, and a single - or _ between them", [input.name])
}

deny contains msg if {
	is_legacy
	is_string(input.name)
	count(input.name) > max_github_name_length
	msg := sprintf("repository %q: GitHub allows at most %d characters", [input.name, max_github_name_length])
}

# METADATA
# title: An exception says why.
# description: An exception is a non-empty reason, not a flag.
deny contains msg if {
	object.get(input, "exception", null) != null
	not is_string(input.exception)
	msg := sprintf("repository %q: the exception must be a reason, not %v", [input.name, input.exception])
}

deny contains msg if {
	is_string(input.exception)
	trim_space(input.exception) == ""
	msg := sprintf("repository %q: the exception is empty; say why", [input.name])
}

# METADATA
# title: Visibility is private or internal.
# description: A public repository needs an exception with a reason.
deny contains msg if {
	not input.visibility in {"private", "internal"}
	not has_exception
	msg := sprintf("repository %q: visibility %q needs an exception with a reason", [input.name, input.visibility])
}

# METADATA
# title: A setting that overrides a default says why.
# description: A repository file may override the creation defaults under settings, for example turn off push protection. Each override needs an exception with a reason. Topics are not an override.
deny contains msg if {
	not has_exception
	some key, _ in object.get(input, "settings", {})
	key != "topics"
	msg := sprintf("repository %q: settings.%s overrides a default and needs an exception with a reason", [input.name, key])
}

# METADATA
# title: Security updates need alerts.
# description: |
#   A security update is a pull request that fixes a dependency Dependabot alerts report; GitHub refuses it on a repository without
#   alerts, in the middle of an apply.
deny contains msg if {
	input.dependabot.security_updates == true
	object.get(input.dependabot, "alerts", false) != true
	msg := sprintf("repository %q: dependabot.security_updates needs dependabot.alerts: true", [input.name])
}

# METADATA
# title: A new repository does not start archived.
# description: |
#   A file without an `id` creates its repository. Created archived, nobody could merge its owner pull request or any first change;
#   archiving is a later step of a repository that exists.
deny contains msg if {
	input.archived == true
	not input.id
	msg := sprintf("repository-new-is-not-archived: repository %q has no id, so it would be created, and archived; create it first", [input.name])
}

# METADATA
# title: An archived repository has no Dependabot settings.
# description: |
#   GitHub refuses to change Dependabot alerts or security updates on an archived repository, in the middle of an apply. Unarchive
#   it first, or remove the dependabot lines.
deny contains msg if {
	input.archived == true
	dependabot := object.get(input, "dependabot", {})
	is_object(dependabot)
	count(dependabot) > 0
	msg := sprintf("archived-repository-has-no-dependabot: repository %q: archived, so GitHub refuses Dependabot settings; remove the dependabot lines", [input.name])
}

# METADATA
# title: A repository's required checks come from a workflow that can run.
# description: |
#   A check in `merge:` reported by GitHub Actions needs the repository to run Actions. Without them the check never reports, and
#   the ruleset blocks every pull request.
deny contains msg if {
	object.get(input, "actions", false) != true
	some check in object.get(object.get(input, "merge", {}), "required_checks", [])
	check.app == "github-actions"
	msg := sprintf(
		"merge-checks-can-run: repository %q requires %q from GitHub Actions without actions: true; it would never report and nothing could merge",
		[input.name, check.context],
	)
}

# METADATA
# title: A required check is named once.
# description: GitHub refuses a ruleset that requires the same context twice, in the middle of an apply.
deny contains msg if {
	checks := object.get(object.get(input, "merge", {}), "required_checks", [])
	contexts := [check.context | some check in checks]
	some context in {c | some c in contexts}
	count([c | some c in contexts; c == context]) > 1
	msg := sprintf("merge-checks-are-unique: repository %q requires %q more than once", [input.name, context])
}

# METADATA
# title: An archived repository has no required checks.
# description: Nothing merges into an archived repository, and GitHub refuses to change its rulesets. Remove the merge block.
deny contains msg if {
	input.archived == true
	object.get(input, "merge", null) != null
	msg := sprintf("archived-repository-has-no-merge: repository %q: archived, so GitHub refuses its rulesets; remove the merge block", [input.name])
}

# METADATA
# title: Only an existing repository adopts a ruleset.
# description: |
#   `merge.ruleset_id` takes over a ruleset that already exists in GitHub. A file without an id creates its repository, which has
#   no ruleset to take over.
deny contains msg if {
	object.get(object.get(input, "merge", {}), "ruleset_id", null) != null
	not input.id
	msg := sprintf("merge-adopts-on-an-existing-repository: repository %q has no id, so it would be created, and there is no ruleset to adopt; remove merge.ruleset_id", [input.name])
}

# METADATA
# title: A legacy name is exempt from the naming rules.
# description: Advisory. Rename the repository when you can, then remove it from the legacy list.
warn contains msg if {
	is_legacy
	count(naming_violation) > 0
	msg := sprintf("repository %q: legacy name, exempt from the naming rules; rename it when you can", [input.name])
}

# METADATA
# title: A legacy name that follows the rules comes off the list.
# description: Advisory. The legacy list only shrinks, so a name that now passes is removed from it.
warn contains msg if {
	is_legacy
	count(naming_violation) == 0
	msg := sprintf("repository %q: follows the naming rules, so remove it from the legacy list", [input.name])
}

# METADATA
# title: An internal repository says why.
# description: |
#   Advisory. Internal shows the repository to every member of the organisation, so a file that sets it says why in `exception`.
#   scripts/check-change.py fails a pull request that makes a repository internal without one.
warn contains msg if {
	input.visibility == "internal"
	not has_exception
	msg := sprintf("repository-internal-needs-an-exception: repository %q is internal; add an exception that says why, or make it private", [input.name])
}

# METADATA
# title: A production environment does not allow self-review.
# description: |
#   Advisory. allow_self_review lets the person who started a deployment approve it, for a non-production environment where nobody
#   else may be online. A production deployment is approved by a second person.
warn contains msg if {
	environments := object.get(input, "environments", {})
	is_object(environments)
	some env, environment in environments
	is_object(environment)
	environment.allow_self_review == true
	production_environment(env)
	msg := sprintf(
		"environment-production-has-no-self-review: repository %q: environment %q looks like production and sets allow_self_review; remove it, so a second person approves",
		[input.name, env],
	)
}

# METADATA
# title: The secret scan is on.
# description: |
#   Advisory. The secret scan runs where secret_scanning is true, as a required workflow, so only on a repository that runs Actions
#   and is not archived: elsewhere it could not run, and a warning there would bury the ones that matter. terraform/repos requires
#   it on a new repository that runs Actions; existing ones are onboarded one by one.
warn contains msg if {
	object.get(input, "archived", false) != true
	input.actions == true
	sprintf("%v", [object.get(object.get(input, "properties", {}), "secret_scanning", false)]) != "true"
	msg := sprintf("repository %q: secret_scanning is not true, so the organisation's secret scan does not run on it", [input.name])
}

# METADATA
# title: A repository has a description.
# description: Advisory. Say what the repository is for; GitHub and the README show it.
warn contains msg if {
	trim_space(object.get(input, "description", "")) == ""
	msg := sprintf("repository %q: add a description, the README shows it", [input.name])
}

# METADATA
# title: The last part of a name says what the repository is.
# description: Advisory. Prefer one of the workload types, for example frontend or backend, not fe or be.
warn contains msg if {
	regex.match(name_pattern, input.name)
	count(workload_types) > 0
	not workload(input.name) in workload_types
	msg := sprintf("repository %q: the last part %q is not a usual workload type (%s)", [input.name, workload(input.name), concat(", ", sort(workload_types))])
}

# The last part of a name: what kind of workload the repository is.
workload(name) := regex.split(`-`, name)[count(regex.split(`-`, name)) - 1]
