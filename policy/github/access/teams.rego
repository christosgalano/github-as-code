package github.access

# METADATA
# title: A member joins teams that exist.
# description: Every team a member file lists has a file in teams/.
problem contains msg if {
	some login, member in members
	some slug, _ in object.get(member, "teams", {})
	not slug in object.keys(teams)
	msg := sprintf("member-joins-known-teams: %s joins %s", [login, slug])
}

# METADATA
# title: A team has members.
# description: |
#   A team no member file names is never created empty. With membership from the identity provider, its groups fill the teams;
#   with team synchronization, a team's team_sync_groups fill it.
problem contains msg if {
	membership_from_files
	some slug, _ in teams
	not slug in synced_teams
	count(team_members(slug)) == 0
	msg := sprintf("team-has-members: %s", [slug])
}

# METADATA
# title: A team takes an identity provider group only when the identity provider owns membership.
# description: With membership from files, a team's members come from the member files, so an idp_group would fight them.
problem contains msg if {
	membership_from_files
	some slug, team in teams
	is_object(team)
	object.get(team, "idp_group", null) != null
	msg := sprintf("idp-group-needs-identity-provider: %s", [slug])
}

# METADATA
# title: A team takes team synchronization groups only when the organisation uses team synchronization.
# description: |
#   team_sync_groups link a team to identity provider groups, which only an organisation with team synchronization has (team_sync:
#   true in org/organization.yaml, with membership from files). Enterprise Managed Users name an idp_group instead.
problem contains msg if {
	not team_sync
	some slug in synced_teams
	msg := sprintf("team-sync-needs-team-sync: %s", [slug])
}

# METADATA
# title: No member file names a synchronized team.
# description: |
#   GitHub fills a team that names team_sync_groups from its groups and refuses any other change to its members, so a member
#   file that names it would never be applied. The person joins one of the team's groups in the identity provider instead.
problem contains msg if {
	some login, member in members
	is_object(member)
	teams_of := object.get(member, "teams", {})
	is_object(teams_of)
	some slug, _ in teams_of
	slug in synced_teams
	msg := sprintf("synced-team-takes-no-member-files: %s joins %s, whose members come from its identity provider groups", [login, slug])
}

# METADATA
# title: Only an Owner holds a team's maintainer role.
# description: |
#   GitHub lets a team maintainer add and remove members and drop the team's repositories in GitHub's pages, outside a pull
#   request. Membership changes only through config/, so everyone else is a member, and the team's lead is named in the team
#   file instead. An Owner can do all of that anyway. An Owner is a member file with role admin (the actual role, which
#   organisation-owner-is-listed ties to policy/data/owners.yaml), not a login on the list alone. A member named for that team in
#   policy/data/maintainers.yaml is a deliberate exception.
problem contains msg if {
	some login, member in members
	is_object(member)
	teams_of := object.get(member, "teams", {})
	is_object(teams_of)
	some slug, role in teams_of
	role == "maintainer"
	object.get(member, "role", null) != "admin"
	not lower(login) in {lower(l) | some l in object.get(maintainer_exceptions, slug, [])}
	msg := sprintf("team-maintainer-is-an-owner: %s in %s", [login, slug])
}

# METADATA
# title: An Owner's team role is maintainer.
# description: |
#   GitHub stores an organisation Owner as maintainer of every team they join, whatever the request said. A member file with
#   role admin that joins a team as member would show the role changing back on every plan, and the apply would never settle it.
#   Membership comes from the files only when they are applied (membership: files).
problem contains msg if {
	membership_from_files
	some login, member in members
	is_object(member)
	member.role == "admin"
	teams_of := object.get(member, "teams", {})
	is_object(teams_of)
	some slug, role in teams_of
	role == "member"
	msg := sprintf("team-owner-is-maintainer: %s in %s is an Owner, which GitHub stores as maintainer; write maintainer", [login, slug])
}

# METADATA
# title: A team's lead is one of its members.
# description: |
#   The lead confirms requests to join the team or for its repositories, so the lead's member file names the team. With
#   membership from the identity provider there are no member files to check against. A synchronized team takes its members from
#   its groups, which no file lists, so its lead (a contact here, not a GitHub role) is checked to be a member of the organisation.
problem contains msg if {
	membership_from_files
	some slug, team in teams
	is_object(team)
	not slug in synced_teams
	some lead in object.get(team, "leads", [])
	not lower(lead) in {lower(login) | some login in team_members(slug)}
	msg := sprintf("team-lead-is-a-member: %s in %s", [lead, slug])
}

problem contains msg if {
	membership_from_files
	some slug in synced_teams
	some lead in object.get(teams[slug], "leads", [])
	not lower(lead) in member_logins_lower
	msg := sprintf("team-lead-is-a-member: %s in %s has no member file", [lead, slug])
}

# METADATA
# title: A team that holds a role reaching every repository is ignored.
# description: |
#   GitHub lists such a team on every repository, and the collaborators resource would remove it from each one on every apply
#   unless the team is in ignored-teams/, with the role as its reason.
problem contains msg if {
	some slug, team in teams
	is_object(team)
	some role in object.get(team, "org_roles", [])
	role in repo_wide_org_roles
	not slug in object.keys(ignored_teams)
	msg := sprintf("org-role-team-is-ignored: %s holds %s", [slug, role])
}

# METADATA
# title: all_repo_admin goes to a named person, never a team.
# description: |
#   Through a team, whoever changes the team's members could hand out admin on every repository. A person's own file names it, so
#   each holder is a reviewed change of its own (org-owners.md).
problem contains msg if {
	some slug, team in teams
	is_object(team)
	"all_repo_admin" in object.get(team, "org_roles", [])
	msg := sprintf("all-repo-admin-is-personal: team %s holds all_repo_admin; give it to each person in their own file", [slug])
}

# METADATA
# title: An ignored team says why, and no repository grants it.
# description: |
#   A team in ignored-teams/ reaches repositories by another route (a security manager role), so the collaborators resource leaves
#   its grants alone and says why. A repository file that also grants it would contradict that. The team's members can still be
#   managed here with a file in teams/.
problem contains msg if {
	some slug, ignored in ignored_teams
	is_blank(object.get(ignored, "reason", null))
	msg := sprintf("ignored-team-is-valid: %s needs a reason", [slug])
}

problem contains msg if {
	some slug, _ in ignored_teams
	some name, repo in repos
	slug in object.keys(object.get(repo, "access", {}))
	msg := sprintf("ignored-team-is-valid: %s is ignored, but %s grants it", [slug, name])
}

# The ignore exists only for the role: a team that no longer holds a repo-wide organisation role is reconciled again, so retiring
# the role removes the ignored-teams file in the same change.
problem contains msg if {
	some slug, _ in ignored_teams
	held := {role | some role in object.get(object.get(teams, slug, {}), "org_roles", [])}
	count(held & repo_wide_org_roles) == 0
	msg := sprintf("ignored-team-is-valid: %s is ignored, but holds no organisation role that reaches every repository; remove its ignored-teams file", [slug])
}

# METADATA
# title: A team names its lead.
# description: Advisory until every team has one. Without a lead, a request to join the team has nobody to confirm it.
warn contains msg if {
	some slug, team in teams
	is_object(team)
	count(object.get(team, "leads", [])) == 0
	msg := sprintf("team-has-a-lead: %s names no lead", [slug])
}

# METADATA
# title: An ignored team has an owner and a review date.
# description: |
#   Advisory. Leaving a team out of the collaborators resource is a standing exception, so a member answers for it (owner) and
#   says when it is looked at again (review_due). One warning per team names what is missing.
warn contains msg if {
	some slug, ignored in ignored_teams
	is_object(ignored)
	missing := [field | some field in ["owner", "review_due"]; is_blank(object.get(ignored, field, null))]
	count(missing) > 0
	msg := sprintf("ignored-team-has-owner-and-review: %s has no %s", [slug, concat(", ", missing)])
}
