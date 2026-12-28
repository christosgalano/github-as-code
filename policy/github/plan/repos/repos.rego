# METADATA
# scope: package
# description: |
#   The plan gate of the repos root: rules over its saved plan, as `terraform show -json` writes it. The plan job runs them on
#   main before the approval is asked, and on pull requests as a preview; a denial stops the run, so nothing is applied. They judge
#   what only the plan knows: what Terraform will replace, recreate, or write to an archived repository. docs/operations/checks.md
#   says what to do for each.
# entrypoint: true
package github.plan.repos

# The resources of the repos root that belong to one repository. Each instance's for_each key starts with the repository's key,
# the lowercased name: github_repository.this["<repo>"], github_repository_environment.this["<repo>/<environment>"], and so on.
types_of_one_repository := {
	"github_repository",
	"github_repository_collaborators",
	"github_repository_custom_property",
	"github_repository_vulnerability_alerts",
	"github_repository_dependabot_security_updates",
	"github_repository_environment",
	"github_repository_environment_deployment_policy",
	"github_repository_ruleset",
}

# The resources the provider replaces when the repository's name changes to one that does not resolve to the same id at plan time.
# A replace deletes an environment's secrets, or removes every grant for a while.
replace_refused := {
	"github_repository_environment",
	"github_repository_collaborators",
	"github_repository_custom_property",
	"github_repository_environment_deployment_policy",
}

# The managed changes to a repository's resources, each with the repository's key.
changes contains {"rc": rc, "repo": repo_key(rc)} if {
	some rc in object.get(input, "resource_changes", [])
	rc.mode == "managed"
	rc.type in types_of_one_repository
	is_string(rc.index)
}

repo_key(rc) := lower(split(rc.index, "/")[0])

writes(rc) if {
	not only_ignores_teams(rc)
	some action in rc.change.actions
	not action in {"no-op", "read"}
}

# A collaborators update that grants and removes nothing: an ignored team (`ignore_team`, which the provider leaves alone) moves
# out of `team`, and `owner_configured` is filled in, as after an import. GitHub receives no call for it.
only_ignores_teams(rc) if {
	rc.type == "github_repository_collaborators"
	rc.change.actions == ["update"]
	ignored := {t.team_id | some t in object.get(rc.change.after, "ignore_team", [])}
	grants(rc.change.before, ignored) == grants(rc.change.after, ignored)
}

grants(state, ignored) := {
	"teams": {[t.team_id, t.permission] | some t in object.get(state, "team", []); not t.team_id in ignored},
	"users": {[u.username, u.permission] | some u in object.get(state, "user", [])},
}

# The repositories by key, with `archived` before and after the plan.
archived_before[c.repo] if {
	some c in changes
	c.rc.type == "github_repository"
	c.rc.change.before.archived == true
}

# Archiving is an update of a repository in state. A repository the plan creates (or adopts without an import, in a preview) is not
# being archived, even when its file says archived.
archiving contains c.repo if {
	some c in changes
	c.rc.type == "github_repository"
	c.rc.change.actions == ["update"]
	not archived_before[c.repo]
	c.rc.change.after.archived == true
}

# The repositories that disappeared when the state was refreshed: deleted or renamed outside Terraform.
vanished contains rc.address if {
	some rc in object.get(input, "resource_drift", [])
	rc.mode == "managed"
	rc.type == "github_repository"
	"delete" in rc.change.actions
}

# The repositories a file binds to by `id`: the plan reads each one through data.github_repository.bound, so it exists in GitHub.
bound contains rc.index if {
	some rc in object.get(input, "resource_changes", [])
	rc.mode == "data"
	rc.type == "github_repository"
	rc.name == "bound"
}

bound contains r.index if {
	some r in object.get(object.get(object.get(object.get(input, "prior_state", {}), "values", {}), "root_module", {}), "resources", [])
	r.mode == "data"
	r.type == "github_repository"
	r.name == "bound"
}

# The environments a release takes out of state: the `removed` block with destroy = false plans them as `forget`.
released_environments contains rc.index if {
	some rc in object.get(input, "resource_changes", [])
	rc.type == "github_repository_environment"
	"forget" in rc.change.actions
}

# The repositories this plan imports. A repository created by an earlier apply that stopped before its grants has no grant list
# in state, and creating it on the next run is the recovery; an imported repository's list is not, because GitHub has its grants.
imported_repos contains c.repo if {
	some c in changes
	c.rc.type == "github_repository"
	object.get(c.rc.change, "importing", null) != null
}

# METADATA
# title: No replace of a repository's environments, grants, property values or branch policies.
# description: The provider replaces them on a rename to a name that does not resolve to the same id; an Owner renames in GitHub first.
deny contains msg if {
	some c in changes
	c.rc.type in replace_refused
	"delete" in c.rc.change.actions
	"create" in c.rc.change.actions
	msg := sprintf("plan: %s would be replaced (deleted, then created); rename the repository in GitHub first", [c.rc.address])
}

# METADATA
# title: No re-creation of a repository that vanished from state.
# description: A repository in state that is gone on refresh was deleted or renamed outside; creating it again from the template hides that.
deny contains msg if {
	some c in changes
	c.rc.type == "github_repository"
	"create" in c.rc.change.actions
	c.rc.address in vanished
	msg := sprintf("plan: %s was in state and is gone in GitHub; find out what happened before it is created again", [c.rc.address])
}

# METADATA
# title: No repository that exists is created.
# description: |
#   A file with an `id` names a repository that exists. Creating it means it is not in state: it needs an import (the adoption), or
#   it was released. Creating it would fail on the name, or make a second repository from the template.
deny contains msg if {
	some c in changes
	c.rc.type == "github_repository"
	"create" in c.rc.change.actions
	not "delete" in c.rc.change.actions
	c.rc.index in bound
	msg := sprintf("plan: repository %q exists (its file has an id) but the plan creates it; it needs an import block (adopt-the-organisation.md)", [c.rc.index])
}

# METADATA
# title: Archiving changes nothing else.
# description: A repository being archived has no other change in the same plan, its name included.
deny contains msg if {
	some c in changes
	c.repo in archiving
	c.rc.type != "github_repository"
	writes(c.rc)
	msg := sprintf("plan: %s changes while repository %q is archived in the same plan; archive it in its own pull request", [c.rc.address, c.repo])
}

deny contains msg if {
	some c in changes
	c.repo in archiving
	c.rc.type == "github_repository"
	c.rc.change.before.name != c.rc.change.after.name
	msg := sprintf("plan: repository %q is renamed and archived in the same plan; archive it in its own pull request", [c.repo])
}

# METADATA
# title: No write to an archived repository.
# description: GitHub refuses most writes to an archived repository; an Owner unarchives it first.
deny contains msg if {
	some c in changes
	archived_before[c.repo]
	writes(c.rc)
	msg := sprintf("plan: %s would change, and repository %q is archived", [c.rc.address, c.repo])
}

# METADATA
# title: A release keeps the environment's branch policies.
# description: |
#   Releasing an environment without its deployment branch policies deletes them from GitHub, so the team takes over an environment
#   that deploys from any branch. Each policy needs its own `moved` block into the released address (release-from-state.md).
deny contains msg if {
	some c in changes
	c.rc.type == "github_repository_environment_deployment_policy"
	"delete" in c.rc.change.actions
	some env in released_environments
	startswith(c.rc.index, concat("", [env, "/"]))
	msg := sprintf("plan: %s would be deleted while its environment %q is released; move it to the released address too", [c.rc.address, env])
}

# METADATA
# title: An imported repository has its grants imported too.
# description: |
#   A repository's grant list is authoritative. Created over an imported repository (the list's import was left out), it replaces
#   every grant GitHub has, and the plan shows only the new list, not what it removes.
deny contains msg if {
	some c in changes
	c.rc.type == "github_repository_collaborators"
	"create" in c.rc.change.actions
	not "delete" in c.rc.change.actions
	c.repo in imported_repos
	msg := sprintf("plan: repository %q is imported but its grants are created; import them too, so the plan shows what changes", [c.repo])
}

# METADATA
# title: A ruleset taken over keeps what it gave, or the organisation gives it.
# description: |
#   A merge block with ruleset_id imports a ruleset a team made and reduces it to required checks. Every other rule it had (a pull
#   request, no deletion, no force push) disappears from it. That is meant only where an organisation ruleset already gives the same
#   rule on the same branches: check the repository's effective rules before approving (docs/operations/required-checks.md).
warn contains msg if {
	some c in takeovers
	dropped := [name |
		some name, value in object.get(c.rc.change.before, "rules", [{}])[0]
		rule_is_set(value)
		not rule_is_set(object.get(object.get(c.rc.change.after, "rules", [{}])[0], name, null))
	]
	count(dropped) > 0
	msg := sprintf(
		"plan: %s takes over a ruleset and drops %s from it; the organisation's rulesets must already give them there",
		[c.rc.address, concat(", ", sort(dropped))],
	)
}

# METADATA
# title: A ruleset taken over requires no less.
# description: |
#   The import reduces the ruleset to the merge block. A required context the block does not list, strict mode turned off, or a branch
#   pattern the block does not keep is a narrower rule. The pattern may be the same branch under another name (refs/heads/main and
#   ~DEFAULT_BRANCH), so it warns and the reviewer checks.
warn contains msg if {
	some c in takeovers
	some context in (required_contexts(c.rc.change.before) - required_contexts(c.rc.change.after))
	msg := sprintf("plan: %s takes over a ruleset and no longer requires %q", [c.rc.address, context])
}

warn contains msg if {
	some c in takeovers
	strict(c.rc.change.before) == true
	strict(c.rc.change.after) != true
	msg := sprintf("plan: %s takes over a ruleset and no longer requires branches to be up to date", [c.rc.address])
}

warn contains msg if {
	some c in takeovers
	some pattern in (ref_patterns(c.rc.change.before, "include") - ref_patterns(c.rc.change.after, "include"))
	msg := sprintf("plan: %s takes over a ruleset and no longer names branch %q; check it is the same branch, or the rule is lost there", [c.rc.address, pattern])
}

# METADATA
# title: A ruleset taken over keeps its bypass until an Owner changes it.
# description: |
#   GitHub returns a ruleset's bypass actors only to a caller that can edit it, so the read-only App's plan cannot see them, and the
#   ruleset ignores them after creation. The import keeps the live bypass list; an Owner sets it to Owners on a pull request after
#   the apply (docs/operations/required-checks.md).
warn contains msg if {
	some c in takeovers
	msg := sprintf("plan: %s takes over a ruleset and keeps its live bypass list; an Owner sets it to Owners on a pull request after the apply", [c.rc.address])
}

takeovers contains c if {
	some c in changes
	c.rc.type == "github_repository_ruleset"
	object.get(c.rc.change, "importing", null) != null
}

required_contexts(state) := {check.context |
	some checks in object.get(object.get(state, "rules", [{}])[0], "required_status_checks", [])
	some check in object.get(checks, "required_check", [])
}

strict(state) := object.get(object.get(object.get(state, "rules", [{}])[0], "required_status_checks", [{}])[0], "strict_required_status_checks_policy", false)

ref_patterns(state, kind) := {pattern |
	some ref in object.get(object.get(state, "conditions", [{}])[0], "ref_name", [])
	some pattern in object.get(ref, kind, [])
}

rule_is_set(true)

rule_is_set(value) if {
	is_array(value)
	count(value) > 0
}
