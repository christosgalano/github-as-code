package github.access

# GitHub Apps installed on the organisation (config/apps/<slug>.yaml). The files record each installation, who answers for it and
# what it may reach; Terraform does not manage them, since an Owner installs an App in GitHub. The policy keeps the record honest
# about the rules in docs/design/permissions-model/apps-and-tokens.md.

# METADATA
# title: An App has an owner team that exists.
# description: An App nobody answers for is not reviewed, so its team has a file in teams/.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	not object.get(app, "team", null) in object.keys(teams)
	msg := sprintf("app-has-an-owner-team: %s names %v", [slug, object.get(app, "team", "(none)")])
}

# METADATA
# title: An App says what it is for.
# description: The reason is read at the twice-yearly review, so it is not blank.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	is_blank(object.get(app, "reason", null))
	msg := sprintf("app-has-a-reason: %s", [slug])
}

# METADATA
# title: An App is installed on repositories that exist.
# description: A listed repository has a file in repos/.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	repositories := app.repositories
	is_array(repositories)
	some name in repositories
	not name in object.keys(repos)
	msg := sprintf("app-names-known-repositories: %s names %s", [slug, name])
}

# METADATA
# title: An App on all repositories only reads.
# description: |
#   An installation on every repository is limited to read permissions. An App that writes (code, settings, workflows, or
#   administration) is installed on the repositories it works on.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	app.repositories == "all"
	permissions_of := object.get(app, "permissions", {})
	is_object(permissions_of)
	some permission, level in permissions_of
	level != "read"
	msg := sprintf("app-on-all-repositories-only-reads: %s holds %s %s", [slug, permission, level])
}

# METADATA
# title: An App's exception has an end date.
# description: |
#   An exception says why an App departs from the rules (an owner that is a personal account, say); without exception_ends nobody
#   looks at it again, so the two go together.
problem contains msg if {
	some slug, app in apps
	is_object(app)
	not is_blank(object.get(app, "exception", null))
	is_blank(object.get(app, "exception_ends", null))
	msg := sprintf("app-exception-has-an-end: %s has an exception without exception_ends", [slug])
}
