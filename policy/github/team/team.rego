# METADATA
# scope: package
# description: |
#   Naming rules for a team entry. Input is one file from config/teams/, for example:
#     slug: web-frontend-developers
#     name: Web Frontend Developers
#     description: What the team does
# entrypoint: true
package github.team

# A slug is <domain>-<role>: lowercase kebab-case, ending in one of the roles.
slug_pattern := `^[a-z][a-z0-9]*(-[a-z0-9]+)+$`

# What a legacy slug is still made of: lowercase letters and digits, single hyphens or underscores between them. Loose enough
# for most adopted names. Any other slug follows slug_pattern, which is stricter.
slug_characters := `^[a-z0-9]+([_-][a-z0-9]+)*$`

# The roles a slug may end in. Loaded as data (data.naming.team_roles, policy/data/naming.yaml); empty means any last part.
default roles := set()

roles := {r | some r in data.naming.team_roles}

# Slugs that predate the convention. They skip the naming rules, are reported as a warning, and the list
# only ever shrinks. Loaded as data (data.legacy.teams); empty means nothing is exempt.
default legacy_slugs := []

legacy_slugs := data.legacy.teams

is_legacy if input.slug in legacy_slugs

# METADATA
# title: Slugs are lowercase kebab-case with at least two parts.
# description: Use lowercase letters, digits, and hyphens, and at least two parts, for example web-frontend-developers.
naming_violation contains msg if {
	not regex.match(slug_pattern, input.slug)
	msg := sprintf("team %q: use lowercase kebab-case with at least two parts, for example web-frontend-developers", [input.slug])
}

# METADATA
# title: Slugs end in a role.
# description: A slug is <domain>-<role> and the role is one of the agreed roles.
naming_violation contains msg if {
	regex.match(slug_pattern, input.slug)
	count(roles) > 0
	not role(input.slug) in roles
	msg := sprintf("team %q: the last part %q is not a role (%s)", [input.slug, role(input.slug), concat(", ", sort(roles))])
}

# METADATA
# title: Teams named managers hold an organisation role.
# description: Reserve managers for organisation roles by setting its ceiling to zero.
naming_violation contains msg if {
	data.naming.team_role_ceilings.managers == 0
	role(input.slug) == "managers"
	count(object.get(input, "org_roles", [])) == 0
	msg := sprintf("team %q: a managers team names the organisation role it holds in org_roles", [input.slug])
}

# METADATA
# title: A team needs a slug and a name.
# description: The entry must set slug and name.
deny contains msg if {
	some field in ["slug", "name"]
	not input[field]
	msg := sprintf("team entry: %q is required", [field])
}

# METADATA
# title: A legacy slug still uses only lowercase letters, digits, hyphens and underscores.
# description: The legacy list exempts a slug from the naming rules, not from these characters. A hyphen or underscore sits between letters or digits, never at an end or twice in a row.
deny contains msg if {
	is_legacy
	is_string(input.slug)
	not regex.match(slug_characters, input.slug)
	msg := sprintf("team %q: use only lowercase letters, digits, and a single - or _ between them", [input.slug])
}

# METADATA
# title: The slug is what GitHub derives from the name.
# description: GitHub makes the slug from the name (lowercase, other characters become hyphens), so a name that gives another slug would create a team the naming rules never saw.
deny contains msg if {
	regex.match(slug_pattern, input.slug)
	slugify(input.name) != input.slug
	msg := sprintf("team %q: the name %q gives the slug %q", [input.slug, input.name, slugify(input.name)])
}

# METADATA
# title: Naming rules apply unless the slug is on the legacy list.
# description: The violations of the naming rules block the entry, except for a legacy slug.
deny contains msg if {
	not is_legacy
	some msg in naming_violation
}

# METADATA
# title: A legacy slug is exempt from the naming rules.
# description: Advisory. Rename the team when you can, then remove it from the legacy list.
warn contains msg if {
	is_legacy
	count(naming_violation) > 0
	msg := sprintf("team %q: legacy slug, exempt from the naming rules; rename it when you can", [input.slug])
}

# METADATA
# title: A legacy slug that follows the rules comes off the list.
# description: Advisory. The legacy list only shrinks, so a slug that now passes is removed from it.
warn contains msg if {
	is_legacy
	count(naming_violation) == 0
	msg := sprintf("team %q: follows the naming rules, so remove it from the legacy list", [input.slug])
}

# The role of a team: the last part of the slug.
role(slug) := regex.split(`-`, slug)[count(regex.split(`-`, slug)) - 1]

# The slug GitHub derives from a name: lowercase, runs of other characters become one hyphen, no hyphen at either end.
slugify(name) := trim(regex.replace(lower(name), `[^a-z0-9]+`, "-"), "-")
