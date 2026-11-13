# METADATA
# scope: package
# description: |
#  Rules that look across the files of config/: members/, teams/, repos/ and externals/. Run with
#  every file at once, so the input is a list of {path, contents}:
#    conftest test --combine config/members config/teams config/repos config/externals \
#      --policy policy --namespace github.access
#  Found problems are collected in `problem` (not `violation`: conftest treats a rule of that name as a failure).
#  Each message starts with the id of the rule it breaks. The rules of a single file (names, visibility) are
#  in github.repository and github.team.
#  Known debt can be listed as data (data.ignores.access: a list of {rule, subject}). An ignored problem does
#  not block, shows up as a warning, and an ignore that no longer matches anything asks to be removed, so the
#  list only shrinks.
# entrypoint: true
package github.access

# The contents of every file in a directory, keyed by the file name without .yaml.
files(dir) := {name: file.contents |
	some file in input
	parts := split(file.path, "/")
	parts[count(parts) - 2] == dir
	name := trim_suffix(parts[count(parts) - 1], ".yaml")
}

members := files("members")

teams := files("teams")

repos := files("repos")

externals := files("externals")

ignored_teams := files("ignored-teams")

# How people join: files (the member files are applied) or identity-provider (Enterprise Managed Users: the identity provider
# owns accounts and membership). From org/organization.yaml when it is in the input; files without it.
default membership := "files"

membership := m if {
	some file in input
	endswith(file.path, "org/organization.yaml")
	m := object.get(object.get(file.contents, "organization", {}), "membership", "files")
}

membership_from_files if membership == "files"

# Known debt: problems that are listed and so do not block. Loaded as data; empty means nothing is ignored.
default ignores := []

ignores := data.ignores.access

# The logins that may be organisation Owners. Loaded as data (data.owners.logins); empty means nobody may.
default owner_logins := []

owner_logins := data.owners.logins

# A problem message is "<rule>: <subject> ...". An ignore matches the rule and the whole subject.
matches(msg, ignore) if msg == sprintf("%s: %s", [ignore.rule, ignore.subject])

matches(msg, ignore) if startswith(msg, sprintf("%s: %s ", [ignore.rule, ignore.subject]))

ignored(msg) if {
	some ignore in ignores
	matches(msg, ignore)
}

# The logins that belong to a team, from the member files.
team_members(slug) := [login |
	some login, member in members
	slug in object.keys(object.get(member, "teams", {}))
]

# When an external collaborator's access ends. YAML dates arrive as a date or a full timestamp. Undefined for a date that
# does not exist, such as 2026-02-31, which expiry-is-a-date reports.
expires_ns(external) := time.parse_ns("2006-01-02", substring(sprintf("%v", [external.expires]), 0, 10))

# How far ahead an expiry may be, in months. Set in policy/data/limits.yaml (data.limits.externals.max_expiry_months), not
# here. Undefined when it is missing or not a whole number of at least 1, and then limits-are-set fails every check.
max_expiry_months := months if {
	months := data.limits.externals.max_expiry_months
	is_number(months)
	months == round(months)
	months >= 1
}

# Permission levels GitHub knows, and the roles a member can hold in a team and in the organisation.
permissions := {"pull", "triage", "push", "maintain", "admin"}

team_roles := {"member", "maintainer"}

org_roles := {"member", "admin"}

# The fields of a file that must be maps. A set of pairs, because an object literal cannot hold "repos" twice.
map_fields := {
	["members", "teams"],
	["repos", "access"],
	["repos", "properties"],
	["externals", "repos"],
}

# The problem an ignored team has without a reason, if any.
ignored_team_problem(slug, ignored) := sprintf("ignored-team-is-valid: %s needs a reason", [slug]) if {
	trim_space(object.get(ignored, "reason", "")) == ""
}

# METADATA
# title: Every file is an object, and its lists of things are objects.
# description: An empty file, a list, or a null where a map belongs is rejected here, because the other rules would skip it silently.
problem contains msg if {
	some dir in ["members", "teams", "repos", "externals"]
	some name, contents in files(dir)
	not is_object(contents)
	msg := sprintf("file-is-an-object: %s/%s.yaml", [dir, name])
}

problem contains msg if {
	some [dir, field] in map_fields
	some name, contents in files(dir)
	is_object(contents)
	value := object.get(contents, field, {})
	not is_object(value)
	msg := sprintf("file-is-an-object: %s/%s.yaml has %s that is not a map", [dir, name, field])
}

# METADATA
# title: Logins and names are unique without regard to case.
# description: GitHub treats logins and repository names as case-insensitive, so two files that differ only in case are one thing.
problem contains msg if {
	some dir in ["members", "teams", "repos", "externals"]
	names := [name | some name, _ in files(dir)]
	some name in names
	count([other | some other in names; lower(other) == lower(name)]) > 1
	msg := sprintf("names-are-unique-without-case: %s/%s.yaml", [dir, name])
}

# METADATA
# title: Member and team roles are known.
# description: A member's role is member or admin, and their role in a team is member or maintainer.
problem contains msg if {
	some login, member in members
	is_object(member)
	role := object.get(member, "role", null)
	not role in org_roles
	msg := sprintf("member-role-is-known: %s has role %v", [login, role])
}

problem contains msg if {
	some login, member in members
	is_object(member)
	teams_of := object.get(member, "teams", {})
	is_object(teams_of)
	some slug, role in teams_of
	not role in team_roles
	msg := sprintf("member-role-is-known: %s has role %v in %s", [login, role, slug])
}

# METADATA
# title: An organisation Owner is on the list of Owners.
# description: |
#  role admin makes someone an Owner of the organisation, so the login must also be in policy/data/owners.yaml.
#  A new Owner is then a change to that file as well, which a reviewer cannot miss.
problem contains msg if {
	some login, member in members
	is_object(member)
	member.role == "admin"
	not lower(login) in {lower(owner) | some owner in owner_logins}
	msg := sprintf("organisation-owner-is-listed: %s", [login])
}

# METADATA
# title: Permissions are known.
# description: A permission on a repository is pull, triage, push, maintain, or admin.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	access := object.get(repo, "access", {})
	is_object(access)
	some slug, permission in access
	not permission in permissions
	msg := sprintf("permission-is-known: %s grants %s %v", [name, slug, permission])
}

problem contains msg if {
	some login, external in externals
	is_object(external)
	repos_of := object.get(external, "repos", {})
	is_object(repos_of)
	some name, permission in repos_of
	not permission in permissions
	msg := sprintf("permission-is-known: %s on %s has %v", [login, name, permission])
}

# METADATA
# title: An external collaborator never holds admin.
# description: Admin lets someone change the repository's settings and who else has access.
problem contains msg if {
	some login, external in externals
	is_object(external)
	repos_of := object.get(external, "repos", {})
	is_object(repos_of)
	some name, permission in repos_of
	permission == "admin"
	msg := sprintf("external-is-not-admin: %s on %s", [login, name])
}

# METADATA
# title: An expiry is a date.
# description: An expiry is YYYY-MM-DD, or a full timestamp that starts that way.
problem contains msg if {
	some login, external in externals
	is_object(external)
	expires := object.get(external, "expires", null)
	expires != null
	not regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [expires]))
	msg := sprintf("expiry-is-a-date: %s has %v", [login, expires])
}

problem contains msg if {
	some login, external in externals
	is_object(external)
	expires := object.get(external, "expires", null)
	expires != null
	regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [expires]))
	not expires_ns(external)
	msg := sprintf("expiry-is-a-date: %s has %v, a day that does not exist", [login, expires])
}

# METADATA
# title: The limits are set.
# description: The limits come from policy/data/limits.yaml. Without them the policy cannot judge an expiry, so it fails rather than let any date through.
problem contains msg if {
	not max_expiry_months
	msg := "limits-are-set: limits.externals.max_expiry_months is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"
}

# METADATA
# title: An expiry is within the limit.
# description: An external collaborator's access is renewed by its owner in a pull request at least every max_expiry_months (policy/data/limits.yaml). A date further ahead is refused.
problem contains msg if {
	some login, external in externals
	is_object(external)
	object.get(external, "expires", null) != null
	expires_ns(external) > time.add_date(time.now_ns(), 0, max_expiry_months, 0)
	msg := sprintf("external-expiry-is-within-limit: %s expires %v, more than %d months ahead (policy/data/limits.yaml); set an earlier date and renew it then", [login, external.expires, max_expiry_months])
}

# METADATA
# title: A file is named after the thing it holds.
# description: members/<login>.yaml says login, teams/<slug>.yaml says slug, and so on, because the file name is the key.
problem contains msg if {
	some dir, field in {"members": "login", "teams": "slug", "repos": "name", "externals": "login"}
	some name, contents in files(dir)
	object.get(contents, field, null) != name
	msg := sprintf("file-name-is-the-key: %s/%s.yaml says %s %v", [dir, name, field, object.get(contents, field, "(none)")])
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
# description: A team no member file names is never created empty. With membership from the identity provider, its groups fill the teams.
problem contains msg if {
	membership_from_files
	some slug, _ in teams
	count(team_members(slug)) == 0
	msg := sprintf("team-has-members: %s", [slug])
}

# METADATA
# title: A team takes an identity provider group only when the identity provider owns membership.
# description: With membership from files, a team's members come from the member files, so an idp_group would fight them.
problem contains msg if {
	membership_from_files
	some slug, team in teams
	object.get(team, "idp_group", null) != null
	msg := sprintf("idp-group-needs-identity-provider: %s", [slug])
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
# title: An external collaborator names repositories that exist.
# description: Every repository an external file lists has a file in repos/.
problem contains msg if {
	some login, external in externals
	some name, _ in object.get(external, "repos", {})
	not name in object.keys(repos)
	msg := sprintf("external-names-known-repositories: %s names %s", [login, name])
}

# METADATA
# title: An external collaborator has a reason, an owner, and an expiry.
# description: Access for someone outside the organisation says why, who answers for it, and when it ends.
problem contains msg if {
	some login, external in externals
	some field in ["reason", "owner", "expires"]
	object.get(external, field, null) == null
	msg := sprintf("external-has-reason-owner-and-expiry: %s has no %s", [login, field])
}

# METADATA
# title: An ignored team says why, and no repository grants it.
# description: |
#  A team in ignored-teams/ reaches repositories by another route (a security manager role), so the collaborators resource leaves
#  its grants alone and says why. A repository file that also grants it would contradict that. The team's members can still be
#  managed here with a file in teams/.
problem contains msg if {
	some slug, ignored in ignored_teams
	msg := ignored_team_problem(slug, ignored)
}

problem contains msg if {
	some slug, _ in ignored_teams
	some name, repo in repos
	slug in object.keys(object.get(repo, "access", {}))
	msg := sprintf("ignored-team-is-valid: %s is ignored, but %s grants it", [slug, name])
}

# METADATA
# title: The owner of an external collaborator is a member.
# description: A named member answers for the access. With membership from the identity provider there are no member files to check against.
problem contains msg if {
	membership_from_files
	some login, external in externals
	owner := object.get(external, "owner", null)
	owner != null
	not owner in object.keys(members)
	msg := sprintf("external-owner-is-a-member: %s owner %s", [login, owner])
}

# METADATA
# title: An external collaborator's access has not expired.
# description: Expired access is removed by a person; until then the pull request fails.
problem contains msg if {
	some login, external in externals
	object.get(external, "expires", null) != null
	regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [external.expires]))
	expires_ns(external) <= time.now_ns()
	msg := sprintf("external-has-not-expired: %s expired %v", [login, external.expires])
}

# METADATA
# title: An external collaborator is not a member.
# description: Members reach repositories through teams, never through a direct grant.
problem contains msg if {
	some login, _ in externals
	login in object.keys(members)
	msg := sprintf("external-is-not-a-member: %s", [login])
}

# METADATA
# title: A problem that is not ignored blocks.
# description: Problems found by the rules above block the change unless they are listed as known debt in data.ignores.access.
deny contains msg if {
	some msg in problem
	not ignored(msg)
}

# METADATA
# title: Ignored problems are still shown.
# description: Advisory. Known debt does not block, but it is not forgotten.
warn contains msg if {
	some problem_msg in problem
	ignored(problem_msg)
	msg := sprintf("ignored (known debt): %s", [problem_msg])
}

# METADATA
# title: An ignore that matches nothing comes off the list.
# description: Advisory. The list only shrinks, so an ignore whose problem is gone is removed.
warn contains msg if {
	some ignore in ignores
	not any_violation_matches(ignore)
	msg := sprintf("stale ignore, remove it: %s %s", [ignore.rule, ignore.subject])
}

# METADATA
# title: A problem an ignore applies to.
# description: True when some problem message belongs to the ignore's rule and subject.
any_violation_matches(ignore) if {
	some msg in problem
	matches(msg, ignore)
}
