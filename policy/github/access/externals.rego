package github.access

# An outside collaborator gets at most push. maintain (settings, merging, managing issues and pull requests beyond what push has) is
# for the few who need it, so the file says why, in `exception`. admin is never allowed (external-is-not-admin).

# METADATA
# title: An external collaborator has a reason, an owner, and a review date.
# description: |
#   Access for someone outside the organisation says why, who answers for it, and when it is reviewed next. One problem per
#   missing field, so a field added to a file with known debt is a new problem.
problem contains msg if {
	some login, external in externals
	some field in ["reason", "owner", "review_due"]
	is_blank(object.get(external, field, null))
	msg := sprintf("external-has-reason-owner-and-review: %s has no %s", [login, field])
}

# METADATA
# title: The owner of an external collaborator is a member.
# description: A named member answers for the access. With membership from the identity provider there are no member files to check against.
problem contains msg if {
	membership_from_files
	some login, external in externals
	owner := object.get(external, "owner", null)
	owner != null
	not lower(sprintf("%v", [owner])) in member_logins_lower
	msg := sprintf("external-owner-is-a-member: %s owner %s", [login, owner])
}

# METADATA
# title: An external collaborator is not a member.
# description: Members reach repositories through teams, never through a direct grant.
problem contains msg if {
	some login, _ in externals
	lower(login) in member_logins_lower
	msg := sprintf("external-is-not-a-member: %s", [login])
}

# METADATA
# title: An external collaborator's maintain says why.
# description: |
#   A grant above push needs an exception: a reason in the file, read in the pull request. The reason covers every repository
#   the person is granted. Above push means maintain, a custom role based on it, or a custom role that adds permissions to push or
#   less (for example environments).
problem contains msg if {
	some [name, login, permission] in user_grants
	above_push(permission)
	external := externals[login]
	is_blank(object.get(external, "exception", null))
	msg := sprintf("external-maintain-needs-an-exception: %s on %s", [login, name])
}

# METADATA
# title: An external collaborator never holds admin.
# description: Admin lets someone change the repository's settings and who else has access.
problem contains msg if {
	some [name, login, permission] in user_grants
	login in object.keys(externals)
	grant_rank(permission) == 5
	msg := sprintf("external-is-not-admin: %s on %s", [login, name])
}

# METADATA
# title: The owner of an external collaborator has not left.
# description: |
#   Advisory. An owner whose member file has an end date that has come no longer answers for the access, so the external gets a
#   new owner or loses the grants.
warn contains msg if {
	some login, external in externals
	is_object(external)
	owner := object.get(external, "owner", null)
	owner != null
	some member_login, member in members
	lower(member_login) == lower(sprintf("%v", [owner]))
	is_object(member)
	has_ended(object.get(member, "ends", null))
	msg := sprintf("external-owner-has-ended: %s has owner %s, who ended %v; name another owner or remove the grants", [login, owner, member.ends])
}

# METADATA
# title: An external collaborator is granted somewhere.
# description: |
#   Advisory. An external file that no repository's users names is a stale identity: nothing is granted, and the file is
#   reviewed or removed.
warn contains msg if {
	some login, _ in externals
	count(granting_repositories(login)) == 0
	msg := sprintf("external-has-a-grant: %s is granted on no repository; remove the file or grant the access", [login])
}

# The repositories that grant a person (a login as written), for the rules about one identity.
granting_repositories(login) := {name | some [name, granted, _] in user_grants; granted == login}

above_push(permission) if grant_rank(permission) == 4

above_push(permission) if {
	grant_rank(permission) < 4
	adds_permissions(permission)
}
