package github.access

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
# title: A file is named after the thing it holds.
# description: members/<login>.yaml says login, teams/<slug>.yaml says slug, and so on, because the file name is the key.
problem contains msg if {
	some dir, field in {"members": "login", "teams": "slug", "repos": "name", "externals": "login", "apps": "slug"}
	some name, contents in files(dir)
	object.get(contents, field, null) != name
	msg := sprintf("file-name-is-the-key: %s/%s.yaml says %s %v", [dir, name, field, object.get(contents, field, "(none)")])
}

# METADATA
# title: The limits are set.
# description: |
#   The limits come from policy/data/limits.yaml. Without them the policy cannot judge a review date, warn about an end date or
#   check the control repository, so it fails rather than let anything through.
problem contains msg if {
	not max_review_months
	msg := "limits-are-set: limits.externals.max_review_months is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"
}

problem contains msg if {
	not warn_days
	msg := "limits-are-set: limits.warn_days is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"
}

problem contains msg if {
	not control_repository
	msg := "limits-are-set: limits.control_repository is missing or blank; set it in policy/data/limits.yaml and run conftest with --data policy/data"
}

problem contains "limits-are-set: set limits.control_checks before enforcing required checks on the control repository" if {
	enforce_control_checks
	count(control_checks) == 0
}
