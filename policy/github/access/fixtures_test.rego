package github.access_test

import data.github.access

# 2026-11-06T00:00:00Z
now := 1793923200000000000

# As in policy/data/limits.yaml.
limits := {"externals": {"max_review_months": 12}, "warn_days": 14, "control_repository": "github-as-code"}

identity := {"email": "someone@example.com", "type": "employee", "company": "Example Co"}

# A member file gets the identity fields unless the test is about them (see bare).
file(path, contents) := {"path": path, "contents": object.union(identity, contents)} if {
	startswith(path, "members/")
	is_object(contents)
}

file(path, contents) := {"path": path, "contents": contents} if {
	not startswith(path, "members/")
}

bare(path, contents) := {"path": path, "contents": contents}

base := [
	file("members/example-lead.yaml", {"login": "example-lead", "role": "member", "teams": {"acme-web-developers": "member"}}),
	file("teams/acme-web-developers.yaml", {"slug": "acme-web-developers", "name": "Acme Web Developers", "leads": ["example-lead"]}),
	file("repos/acme-frontend.yaml", {
		"name": "acme-frontend",
		"team": "acme-web-developers",
		"access": {"acme-web-developers": "push"},
		"users": {"example-vendor-1": "push"},
	}),
	file("repos/github-as-code.yaml", {
		"name": "github-as-code",
		"team": "acme-web-developers",
		"access": {"acme-web-developers": "push"},
		"actions": true,
	}),
	file("externals/example-vendor-1.yaml", {
		"login": "example-vendor-1",
		"id": 3001,
		"reason": "Contract work",
		"owner": "example-lead",
		"review_due": "2027-03-31",
	}),
]

# A second external, and a repository that grants the given users, added to the base set.
vendor := {"login": "example-vendor-2", "reason": "x", "owner": "example-lead", "review_due": "2027-03-31"}

with_vendor(external, users) := array.concat(base, [
	file("externals/example-vendor-2.yaml", object.union(vendor, external)),
	file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "users": users}),
])

test_a_consistent_set_has_no_denials if {
	count(access.deny) == 0 with input as base with time.now_ns as now with data.limits as limits
}

# The base set plus a member who also has a direct grant on acme-api.
with_member_grant(permission) := array.concat(base, [
	file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "teams": {"acme-web-developers": "member"}}),
	file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "users": {"example-dev-1": permission}}),
])

role := file("org/repository-roles/maintain-deployments.yaml", {"name": "maintain-deployments", "base": "maintain", "permissions": ["write_repository_actions_environments"]})

env_repo(access_of, users) := file("repos/acme-api.yaml", {
	"name": "acme-api",
	"team": "acme-web-developers",
	"access": object.union({"acme-web-developers": "push"}, access_of),
	"users": users,
	"environments": {"prod": {}},
})

admin_repo := {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "admin"}}
