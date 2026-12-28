# METADATA
# scope: package
# description: |
#   Rules for an organisation ruleset entry that the JSON Schema (schemas/org-ruleset.schema.json) cannot express: what goes
#   with what, and who may bypass. Input is one file from config/org/rulesets/, for example:
#     name: Secret Scanning
#     enforcement: active
#     repositories:
#       property: {name: secret_scanning, values: ["true"]}
#     rules:
#       deletion: true
# entrypoint: true
package github.ruleset

# METADATA
# title: A push ruleset names no branches, and only a push ruleset restricts file paths.
# description: |
#   A push ruleset applies to every push to a repository, whatever the branch, so branches and branches_exclude mean nothing on
#   it. A file path restriction is a push rule; on a branch or tag ruleset GitHub refuses it.
deny contains msg if {
	input.target == "push"
	some field in ["branches", "branches_exclude"]
	object.get(input, field, null) != null
	msg := sprintf("ruleset %q: a push ruleset takes no %s", [input.name, field])
}

deny contains msg if {
	object.get(input, "target", "branch") != "push"
	object.get(object.get(input, "rules", {}), "file_path_restriction", null) != null
	msg := sprintf("ruleset %q: file_path_restriction needs target push", [input.name])
}

# METADATA
# title: Each bypass actor names one account.
# description: An entry of bypass is a GitHub App (`app`), a team (`team`), or a raw `actor_type`, never more than one of them.
deny contains msg if {
	msg := sprintf("ruleset %q: a bypass actor sets exactly one of app, team, or actor_type", [input.name])
	some entry in object.get(input, "bypass", [])
	accounts := [key | some key in ["app", "team", "actor_type"]; object.get(entry, key, null) != null]
	count(accounts) != 1
}

# METADATA
# title: An App never bypasses a ruleset.
# description: |
#   A pipeline App that could skip a ruleset could merge its own change. Apps get their permissions from the installation, and no
#   ruleset lists one as a bypass actor (docs/design/permissions-model/apps-and-tokens.md).
deny contains msg if {
	some entry in object.get(input, "bypass", [])
	is_app(entry)
	msg := sprintf("ruleset-bypass-is-not-an-app: ruleset %q: %s may not bypass it", [input.name, bypass_account(entry)])
}

# METADATA
# title: Only Owners skip a required review.
# description: |
#   On a ruleset that requires a pull request, a team that bypasses in always mode can push straight to the branch, without one.
#   It uses pull_request mode (docs/design/permissions-model/org-owners.md). A ruleset without a pull request rule (who may
#   create or delete a release branch or tag) is not judged: always is how the release team uses it. A warning, not a denial, so
#   an existing ruleset can move to pull_request mode in a pull request of its own. An App is denied, not warned about.
warn contains msg if {
	object.get(object.get(input, "rules", {}), "pull_request", null) != null
	some entry in object.get(input, "bypass", [])
	entry.bypass_mode == "always"
	object.get(entry, "actor_type", "") != "OrganizationAdmin"
	not is_app(entry)
	msg := sprintf("ruleset %q: %s bypasses a required pull request always; use pull_request mode", [input.name, bypass_account(entry)])
}

# A bypass entry for a GitHub App: by slug, or by the raw actor type.
is_app(entry) if object.get(entry, "app", null) != null

is_app(entry) if entry.actor_type == "Integration"

# The account a bypass entry names, for messages: a team, an App, or the raw actor type.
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
