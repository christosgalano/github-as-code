package github.access

# Who a member is: the login alone says little, so every member file also says an email, whether the person is an employee or a
# contractor, and the company. A contractor also has an end date.

# METADATA
# title: An organisation Owner is on the list of Owners.
# description: |
#   role admin makes someone an Owner of the organisation, so the login must also be in policy/data/owners.yaml.
#   A new Owner is then a change to that file as well, which a reviewer cannot miss.
problem contains msg if {
	some login, member in members
	is_object(member)
	member.role == "admin"
	not lower(login) in {lower(owner) | some owner in owner_logins}
	msg := sprintf("organisation-owner-is-listed: %s", [login])
}

# METADATA
# title: A member says who they are.
# description: |
#   email, type and company are in every member file, so that an account can be tied to a person when access is reviewed or
#   ended. One problem per member names what is missing, so a partly fixed file is a new problem (see policy/data/ignores.yaml).
problem contains msg if {
	some login, member in members
	is_object(member)
	missing := [field | some field in ["email", "type", "company"]; is_blank(object.get(member, field, null))]
	count(missing) > 0
	msg := sprintf("member-is-identified: %s is missing %s", [login, concat(", ", missing)])
}

# METADATA
# title: A contractor has an end date.
# description: |
#   A contractor's engagement ends, and the end date is what the daily run and the policy warn about; without one nobody is asked
#   whether the access should continue.
problem contains msg if {
	some login, member in members
	is_object(member)
	member.type == "contractor"
	is_blank(object.get(member, "ends", null))
	msg := sprintf("member-contractor-has-an-end-date: %s is a contractor without ends", [login])
}

# METADATA
# title: A GitHub id belongs to one file.
# description: |
#   The id ties a file to an account or a repository that outlives a rename, so two files with the same id are one thing named
#   twice. Members and externals share the user id space; repository files have their own.
problem contains msg if {
	some group in [["members", "externals"], ["repos"]]
	some id in {contents.id | some dir in group; some contents in files(dir); is_object(contents)}
	id != null
	paths := sort([sprintf("%s/%s.yaml", [dir, name]) |
		some dir in group
		some name, contents in files(dir)
		is_object(contents)
		contents.id == id
	])
	count(paths) > 1
	msg := sprintf("identity-id-is-unique: id %v is in %s", [id, concat(", ", paths)])
}

# METADATA
# title: A member or an external has an id.
# description: |
#   Advisory. The GitHub user id survives a rename of the login, so it is what ties a file to the account. scripts/sync-from-live.py
#   writes it.
warn contains msg if {
	some dir in ["members", "externals"]
	some login, identity in files(dir)
	is_object(identity)
	object.get(identity, "id", null) == null
	msg := sprintf("identity-has-an-id: %s/%s.yaml has no id", [dir, login])
}
