package github.access

team_role(slug) := parts[count(parts) - 1] if parts := split(slug, "-")

# Only configured suffixes have ceilings, by grant rank (built_in_ranks). Unlisted suffixes are unaffected.
default role_ceilings := {}

role_ceilings := data.naming.team_role_ceilings

default restrict_environment_writers := false

restrict_environment_writers := data.naming.restrict_environment_writers

environment_writer_roles := {"leads", "maintainers", "admins"}

# A configured role (the last part of a team slug) sets the most it may be granted (docs/design/permissions-model/teams.md#roles). The
# rules compare grant ranks, so a custom repository role is held to its base role's ceiling and needs no word of its own.

# The words for a ceiling, for the messages.
ceiling_names := {0: "no grant", 1: "pull", 2: "triage", 3: "push", 4: "maintain", 5: "admin"}

# METADATA
# title: A team is granted no more than its role allows.
# description: |
#   readonly and approvers stop at pull, triagers at triage, developers at push, leads at maintain (or a custom role based on it),
#   and managers hold an organisation role with no repository grant. More goes through the team whose role allows it (a -leads
#   team for maintain), never an exception: a repository's `exception` is one field for the whole file, so it cannot say which
#   grant it excuses. Admin is left to team-admin-needs-an-exception.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	access_of := object.get(repo, "access", {})
	is_object(access_of)
	some slug, permission in access_of
	slug != admin_team
	role := team_role(slug)
	ceiling := role_ceilings[role]
	rank := grant_rank(permission)
	rank < 5
	rank > ceiling
	msg := sprintf("team-grant-within-role: %s grants %s %s, above %s (%s)", [name, slug, permission, role, ceiling_names[ceiling]])
}

# METADATA
# title: Only a leads team edits environments.
# description: |
#   A role that can edit environments and their secrets (maintain-environments, or a custom role with an environment permission)
#   goes to the team that maintains the repository, its -leads team, even when the role's base would fit a lower ceiling.
problem contains msg if {
	restrict_environment_writers
	some name, repo in repos
	is_object(repo)
	access_of := object.get(repo, "access", {})
	is_object(access_of)
	some slug, permission in access_of
	slug != admin_team
	role := team_role(slug)
	role in object.keys(role_ceilings)
	not role in environment_writer_roles
	writes_environments(permission)
	grant_rank(permission) <= role_ceilings[role]
	msg := sprintf("team-environment-writer-is-a-lead: %s grants %s %s, which edits environments", [name, slug, permission])
}
