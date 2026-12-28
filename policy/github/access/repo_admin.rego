package github.access

# `admin` on a repository lets a team switch off the secret scan, change visibility, add collaborators by hand and delete the
# repository, so it stays with platform-admins. Any other team holds it only as an exception: a reason (`exception`) and an end date
# (`exception_ends`) in the repository's file.

# Whether the repository's file says why and until when.
has_admin_exception(repo) if {
	not is_blank(object.get(repo, "exception", null))
	date_ns(object.get(repo, "exception_ends", null))
}

# METADATA
# title: A team's admin on a repository is an exception with a reason and an end date.
# description: |
#   Only platform-admins holds admin as the standard. Another team's admin needs `exception` and `exception_ends` in the repository's file,
#   so the grant is read in a pull request and has a day it is looked at again. The date only warns when it comes.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	access_of := object.get(repo, "access", {})
	is_object(access_of)
	some slug, permission in access_of
	grant_rank(permission) == 5
	slug != admin_team
	not has_admin_exception(repo)
	msg := sprintf("team-admin-needs-an-exception: %s grants %s admin", [name, slug])
}
