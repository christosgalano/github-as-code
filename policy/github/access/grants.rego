package github.access

# The people a repository grants: the `users` of its file. A key is the identity file name exactly, the canonical GitHub login, so
# one person has one spelling everywhere. Externals are granted here. A member appears only as recorded debt.

# The file names of members and externals, as written.
identity_names := object.keys(members) | object.keys(externals)

# " (use X)" when a file exists that differs from the login only in case.
spelling_hint(login) := sprintf(" (use %s)", [concat(", ", sort(candidates))]) if {
	candidates := [name | some name in identity_names; lower(name) == lower(login)]
	count(candidates) > 0
}

spelling_hint(login) := "" if {
	candidates := [name | some name in identity_names; lower(name) == lower(login)]
	count(candidates) == 0
}

# METADATA
# title: Permissions are known.
# description: |
#   A team's permission on a repository is pull, triage, push, maintain, admin, or a custom role in org/repository-roles/. A person's
#   is one of GitHub's.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	access := object.get(repo, "access", {})
	is_object(access)
	some slug, permission in access
	not permission in repo_permissions
	msg := sprintf("permission-is-known: %s grants %s %v", [name, slug, permission])
}

problem contains msg if {
	some [name, login, permission] in user_grants
	not permission in repo_permissions
	msg := sprintf("permission-is-known: %s on %s has %v", [login, name, permission])
}

# METADATA
# title: A repository grants teams that exist.
# description: Every team a repository file grants has a file in teams/.
problem contains msg if {
	some name, repo in repos
	some slug, _ in object.get(repo, "access", {})
	not slug in object.keys(teams)
	msg := sprintf("repository-grants-known-teams: %s grants %s", [name, slug])
}

# METADATA
# title: A repository has an owner team it grants.
# description: The team in a repository file is the owner, and the repository grants it access.
problem contains msg if {
	some name, repo in repos
	not object.get(repo, "team", null) in object.keys(object.get(repo, "access", {}))
	msg := sprintf("repository-has-an-owner-team-it-grants: %s", [name])
}

# METADATA
# title: A repository's owner team can write to it.
# description: |
#   The owner team is the code owner (.github/CODEOWNERS), and GitHub counts a code owner's review only from a team with write access.
#   Other teams may read only; the owner may not. An archived repository takes no changes, so its grants stay as they are.
problem contains msg if {
	some name, repo in repos
	object.get(repo, "archived", false) != true
	owner := object.get(repo, "team", null)
	permission := object.get(object.get(repo, "access", {}), owner, null)
	permission != null
	grant_rank(permission) < 3
	msg := sprintf("repository-owner-team-can-write: %s grants its owner team %s only %s", [name, owner, permission])
}

# METADATA
# title: A member reaches repositories through teams.
# description: |
#   A direct grant to a member is invisible from the team that owns the repository and outlives a move between teams. A
#   repository's users can hold one so that an import keeps what GitHub has, but each is listed as known debt and removed by
#   moving the person into a team that has the access.
problem contains msg if {
	some [name, login, permission] in user_grants
	login in object.keys(members)
	msg := sprintf("member-has-no-direct-grants: %s on %s has %v", [login, name, permission])
}

# METADATA
# title: A repository grants people who have a file.
# description: |
#   Every key of a repository's users is exactly the file name of a member or an external, the login as GitHub spells it, so one
#   person has one spelling everywhere. A key that differs only in case is reported with the name to use.
problem contains msg if {
	some [name, login, _] in user_grants
	not login in identity_names
	msg := sprintf("repository-user-is-known: %s grants %s, which has no member or external file%s", [name, login, spelling_hint(login)])
}
