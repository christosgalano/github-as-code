# METADATA
# scope: package
# description: |
#   Rules that look across the files of config/: members/, teams/, repos/, externals/, apps/, the custom repository
#   roles in org/repository-roles/, the rulesets in org/rulesets/, the custom properties in org/properties/ and the Actions policy
#   in org/actions.yaml. Run with every file at once, so the input is a list of {path, contents}:
#     conftest test --combine config/members config/teams config/repos config/externals config/ignored-teams config/apps \
#       config/org/repository-roles config/org/rulesets config/org/properties config/org/actions.yaml --policy policy \
#       --namespace github.access --data policy/data
#   Found problems are collected in `problem` (not `violation`: conftest treats a rule of that name as a failure).
#   Each message starts with the id of the rule it breaks. The rules of a single file (names, visibility) are
#   in github.repository and github.team.
#   Known debt is data (data.ignores.access: a list of {rule, subject}). An ignored problem does not block and shows up as a
#   warning, and an ignore that no longer matches anything asks to be removed. The shape of each file is the JSON Schema's job
#   (schemas/); these rules judge what a schema cannot: other files, other fields, the clock.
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

# Custom repository roles (org/repository-roles/<name>.yaml): a repository can grant one to a team or a person like any permission.
roles := files("repository-roles")

# The organisation's Actions policy (org/actions.yaml); empty when the file is not part of the input.
org_actions := object.get(files("org"), "actions", {})

apps := files("apps")

# How people join: files (the member files are applied) or identity-provider (Enterprise Managed Users: the identity provider
# owns accounts and membership). From org/organization.yaml when it is in the input; files without it.
default membership := "files"

membership := m if {
	some file in input
	endswith(file.path, "org/organization.yaml")
	m := object.get(object.get(file.contents, "organization", {}), "membership", "files")
}

membership_from_files if membership == "files"

# Whether the organisation uses team synchronization (org/organization.yaml says team_sync: true): a team can then take its
# members from identity provider groups. Only with membership from files; the schema refuses it with identity-provider.
team_sync if {
	membership_from_files
	some file in input
	endswith(file.path, "org/organization.yaml")
	file.contents.organization.team_sync == true
}

# The teams that name team synchronization groups: GitHub fills them from the groups, so no member file names them.
synced_teams contains slug if {
	some slug, team in teams
	is_object(team)
	object.get(team, "team_sync_groups", null) != null
}

# Whether the organisation has GitHub Secret Protection for private and internal repositories (org/organization.yaml); without the
# file, or the field, it has not.
secret_protection if {
	some file in input
	endswith(file.path, "org/organization.yaml")
	file.contents.organization.secret_protection == true
}

rulesets := files("rulesets")

# The custom property definitions (org/properties/<name>.yaml); empty when they are not part of the input.
properties := files("properties")

# The App id GitHub Actions reports its checks as. It is GitHub's own App, the same in every organisation
# (check_apps in terraform/repos/locals.tf maps `app: github-actions` to it).
actions_app_id := 15368

# The logins that may be organisation Owners. Loaded as data (data.owners.logins); empty means nobody may.
default owner_logins := []

owner_logins := data.owners.logins

# A reviewed exception for an individual to maintain a particular team.
default maintainer_exceptions := {}

maintainer_exceptions := data.maintainers.teams

# The logins that belong to a team, from the member files.
team_members(slug) := [login |
	some login, member in members
	slug in object.keys(object.get(member, "teams", {}))
]

# GitHub treats logins as case-insensitive.
member_logins_lower contains lower(login) if some login, _ in members

# How far ahead a review date may be, in months. Set in policy/data/limits.yaml (data.limits.externals.max_review_months), not
# here. Undefined when it is missing or not a whole number of at least 1, and then limits-are-set fails every check.
max_review_months := months if {
	months := data.limits.externals.max_review_months
	is_number(months)
	months == round(months)
	months >= 1
}

# How many days before an end date the policy starts to warn. Set in policy/data/limits.yaml (data.limits.warn_days), which the
# daily check reads too. Undefined when it is missing or not a whole number of at least 1, and then limits-are-set fails every check.
warn_days := days if {
	days := data.limits.warn_days
	is_number(days)
	days == round(days)
	days >= 1
}

# The repository that runs this repository's own pipeline. Set in policy/data/limits.yaml (data.limits.control_repository).
# Undefined when it is missing or blank, and then limits-are-set fails every check.
control_repository := name if {
	name := data.limits.control_repository
	is_string(name)
	trim_space(name) != ""
}

# The status checks a ruleset must require on the control repository (data.limits.control_checks). Empty when unset: then any
# required check counts.
control_checks := {c | some c in object.get(data.limits, "control_checks", [])}

# Permission levels GitHub knows.
permissions := {"pull", "triage", "push", "maintain", "admin"}

# Organisation roles that reach every repository: GitHub lists a team that holds one on each repository.
repo_wide_org_roles := {"security_manager", "all_repo_read", "all_repo_triage", "all_repo_write", "all_repo_maintain", "all_repo_admin"}

# What a repository can grant a team: GitHub's permissions, and the custom roles.
repo_permissions := permissions | object.keys(roles)

# The team that holds admin on every repository: the platform team. Change it here when the platform team has another slug.
admin_team := "platform-admins"

# What a grant allows, whatever it is called: a built-in permission is its own level, a custom repository role is its base role's,
# plus its extra permissions. Rules compare these, never a role's name, so a renamed role cannot get around them.
built_in_ranks := {"pull": 1, "triage": 2, "push": 3, "maintain": 4, "admin": 5}

grant_ranks := object.union(built_in_ranks, {name: rank |
	some name, role in roles
	rank := built_in_ranks[object.get(role, "base", "")]
})

grant_rank(permission) := grant_ranks[permission]

# Whether a custom role adds permissions to its base role: what it allows is then more than the base's level says.
adds_permissions(permission) if count(object.get(roles[permission], "permissions", [])) > 0

# The fine-grained permissions that let a role edit a repository's environments (and their secrets and variables).
environment_permissions := {"write_repository_actions_environments"}

# Whether a grant can edit the repository's environments: admin, or a custom role with an environment permission or an admin base.
writes_environments(permission) if grant_rank(permission) == 5

writes_environments(permission) if {
	some extra in object.get(roles[permission], "permissions", [])
	extra in environment_permissions
}

# The explicit grants to people: [repository, login, permission], from the `users` of every repository file.
user_grants contains [name, login, permission] if {
	some name, repo in repos
	is_object(repo)
	users := object.get(repo, "users", {})
	is_object(users)
	some login, permission in users
}

# A field that is missing or only spaces.
is_blank(null)

is_blank(value) if trim_space(sprintf("%v", [value])) == ""
