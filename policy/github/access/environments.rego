package github.access

# The role of a team that manages a repository's environments itself.
environments_role := "maintain-deployments"

# Whether a repository file lists at least one environment.
lists_environments(repo) if {
	is_object(repo)
	environments := object.get(repo, "environments", {})
	is_object(environments)
	count(environments) > 0
	is_object(object.get(repo, "access", {}))
}

# METADATA
# title: A repository's environments are managed in one place.
# description: |
#  Either the repository's file lists its environments and they are code, or a team holds maintain-deployments and manages
#  them itself, and the file lists none. Both at once would have Terraform and the team undo each other's changes. Admin edits
#  environments too, so a repository that lists them grants admin to platform-admins only and to no person, and no person holds
#  maintain-deployments either: one writer.
problem contains msg if {
	some name, repo in repos
	lists_environments(repo)
	some slug, permission in object.get(repo, "access", {})
	writes_environments(permission)
	grant_rank(permission) < 5
	msg := sprintf("environments-are-managed-in-one-place: %s lists environments and grants %s %s", [name, slug, permission])
}

problem contains msg if {
	some name, repo in repos
	lists_environments(repo)
	some slug, permission in object.get(repo, "access", {})
	grant_rank(permission) == 5
	slug != admin_team
	msg := sprintf("environments-are-managed-in-one-place: %s lists environments and grants %s %s", [name, slug, permission])
}

problem contains msg if {
	some [name, login, permission] in user_grants
	writes_environments(permission)
	lists_environments(repos[name])
	msg := sprintf("environments-are-managed-in-one-place: %s lists environments and grants user %s %s", [name, login, permission])
}

# METADATA
# title: An environment's reviewers are teams the repository grants.
# description: GitHub accepts a reviewer only with read on the repository, and the repository's file is the whole list of who reaches it.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	environments := object.get(repo, "environments", {})
	is_object(environments)
	some env, environment in environments
	is_object(environment)
	some slug in object.get(environment, "reviewers", [])
	not slug in object.keys(object.get(repo, "access", {}))
	msg := sprintf("environment-reviewers-are-granted: %s/%s has reviewer %s", [name, env, slug])
}
