package github.access

# Dates that end or review something: an external's review_due, a contractor member's ends, a team admin exception's exception_ends.
# They only warn. A pull request is never blocked by someone else's date, so a date that has passed does not stop unrelated
# work, and nothing is removed because of it; the daily run lists what is near or past, and the owner sets a new date or removes
# the thing.

# A date in a file (YYYY-MM-DD, or a full timestamp that starts that way) as nanoseconds. Undefined when it is not a date, or a
# day that does not exist, such as 2026-02-31.
date_ns(value) := time.parse_ns("2006-01-02", substring(sprintf("%v", [value]), 0, 10)) if {
	regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [value]))
}

# Whether a date has come (today counts), and whether it is within the warning window.
has_ended(value) if date_ns(value) <= time.now_ns()

ends_soon(value) if {
	now := time.now_ns()
	date_ns(value) > now
	date_ns(value) <= time.add_date(now, 0, 0, warn_days)
}

# A value shaped like a date that is not a day on the calendar.
impossible_date(value) if {
	value != null
	regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [value]))
	not date_ns(value)
}

# METADATA
# title: A member's end date is a day that exists.
# description: |
#   A contractor's ends is YYYY-MM-DD, which the JSON Schema checks. A day that matches that shape but is not on the calendar
#   (2027-02-30) has no meaning, so the date warnings would skip it silently.
problem contains msg if {
	some login, member in members
	is_object(member)
	ends := object.get(member, "ends", null)
	impossible_date(ends)
	msg := sprintf("member-end-is-a-date: %s has ends %v, a day that does not exist", [login, ends])
}

# METADATA
# title: A repository exception's end date is a day that exists.
# description: The same for `exception_ends`; a day that is not on the calendar would silence the exception's warnings.
problem contains msg if {
	some name, repo in repos
	is_object(repo)
	ends := object.get(repo, "exception_ends", null)
	impossible_date(ends)
	msg := sprintf("repository-exception-end-is-a-date: %s has exception_ends %v, a day that does not exist", [name, ends])
}

# METADATA
# title: An App exception's end date is a day that exists.
# description: The same for an App's `exception_ends`.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	ends := object.get(app, "exception_ends", null)
	impossible_date(ends)
	msg := sprintf("app-exception-end-is-a-date: %s has exception_ends %v, a day that does not exist", [slug, ends])
}

# METADATA
# title: A review date is a date.
# description: A review date is YYYY-MM-DD, or a full timestamp that starts that way.
problem contains msg if {
	some login, external in externals
	is_object(external)
	review_due := object.get(external, "review_due", null)
	review_due != null
	not regex.match(`^\d{4}-\d{2}-\d{2}`, sprintf("%v", [review_due]))
	msg := sprintf("review-date-is-a-date: %s has %v", [login, review_due])
}

problem contains msg if {
	some login, external in externals
	is_object(external)
	review_due := object.get(external, "review_due", null)
	impossible_date(review_due)
	msg := sprintf("review-date-is-a-date: %s has %v, a day that does not exist", [login, review_due])
}

# METADATA
# title: A review date is within the limit.
# description: An external collaborator's access is reviewed by its owner in a pull request at least every max_review_months (policy/data/limits.yaml). A date further ahead is refused.
problem contains msg if {
	some login, external in externals
	is_object(external)
	object.get(external, "review_due", null) != null
	date_ns(external.review_due) > time.add_date(time.now_ns(), 0, max_review_months, 0)
	msg := sprintf(
		"external-review-is-within-limit: %s review_due %v, more than %d months ahead (policy/data/limits.yaml); set an earlier date and review the access then",
		[login, external.review_due, max_review_months],
	)
}

# METADATA
# title: An external collaborator's review that is overdue is reported.
# description: |
#   Advisory. The access stays: a review date removes nothing by itself. The warning asks the owner to review the access and set
#   a new date, or to remove the grants.
warn contains msg if {
	some login, external in externals
	has_ended(object.get(external, "review_due", null))
	msg := sprintf("external-review-is-overdue: %s review_due %v; review the access and set a new date, or remove the grants", [login, external.review_due])
}

# METADATA
# title: An external collaborator's review that is due soon is reported.
# description: Advisory. The owner reviews the access and sets a new date, or removes the grants.
warn contains msg if {
	some login, external in externals
	ends_soon(object.get(external, "review_due", null))
	msg := sprintf("external-review-is-due-soon: %s review_due %v; review the access and set a new date, or remove the grants", [login, external.review_due])
}

# METADATA
# title: A contractor's end date that has come is reported.
# description: |
#   Advisory. The access is not removed by itself: an offboarding is a pull request that deletes the member file
#   (docs/design/permissions-model/offboarding.md).
warn contains msg if {
	some login, member in members
	is_object(member)
	has_ended(object.get(member, "ends", null))
	msg := sprintf("member-has-ended: %s ended %v; offboard them or move the date", [login, member.ends])
}

# METADATA
# title: A contractor's end date that comes soon is reported.
# description: Advisory. The owner of the engagement moves the date or offboards the person.
warn contains msg if {
	some login, member in members
	is_object(member)
	ends_soon(object.get(member, "ends", null))
	msg := sprintf("member-ends-soon: %s ends %v; offboard them or move the date", [login, member.ends])
}

# METADATA
# title: A repository exception that has ended is reported.
# description: Advisory. The team's admin is lowered to the standard access, or the date is moved with a reason.
warn contains msg if {
	some name, repo in repos
	is_object(repo)
	has_ended(object.get(repo, "exception_ends", null))
	msg := sprintf("repository-exception-has-ended: %s ended %v; lower the access or move the date", [name, repo.exception_ends])
}

# METADATA
# title: A repository exception that ends soon is reported.
# description: Advisory. The owner team lowers the access or moves the date with a reason.
warn contains msg if {
	some name, repo in repos
	is_object(repo)
	ends_soon(object.get(repo, "exception_ends", null))
	msg := sprintf("repository-exception-ends-soon: %s ends %v; lower the access or move the date", [name, repo.exception_ends])
}

# METADATA
# title: An App exception that has ended is reported.
# description: Advisory. The owner team settles it (the reason is gone, or the App is removed) or moves the date with a reason.
warn contains msg if {
	some slug, app in apps
	is_object(app)
	has_ended(object.get(app, "exception_ends", null))
	msg := sprintf("app-exception-has-ended: %s ended %v; settle the exception or move the date", [slug, app.exception_ends])
}

# METADATA
# title: An App exception that ends soon is reported.
# description: Advisory. The owner team settles it or moves the date with a reason.
warn contains msg if {
	some slug, app in apps
	is_object(app)
	ends_soon(object.get(app, "exception_ends", null))
	msg := sprintf("app-exception-ends-soon: %s ends %v; settle the exception or move the date", [slug, app.exception_ends])
}
