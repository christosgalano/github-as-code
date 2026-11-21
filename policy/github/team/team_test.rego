package github.team_test

import data.github.team

valid := {"slug": "web-frontend-developers", "name": "Web Frontend Developers"}

test_valid_team_has_no_denials if {
	count(team.deny) == 0 with input as valid
}

test_the_owners_team_is_a_valid_name if {
	count(team.deny) == 0 with input as {"slug": "github-owners", "name": "github-owners"}
}

test_missing_fields_are_denied if {
	denials := team.deny with input as {}
	count(denials) == 2
}

test_single_part_slug_is_denied if {
	denials := team.deny with input as {"slug": "architect", "name": "architect"}
	count(denials) == 1
}

test_slug_without_a_role_is_denied if {
	denials := team.deny with input as {"slug": "shop-studio", "name": "shop-studio"} with data.naming.team_roles as ["developers"]
	count(denials) == 1
}

test_slug_ending_in_a_role_is_allowed if {
	count(team.deny) == 0 with input as {"slug": "shop-developers", "name": "shop-developers"}
		with data.naming.team_roles as ["developers"]
}

test_no_roles_means_any_last_part if {
	count(team.deny) == 0 with input as {"slug": "shop-studio", "name": "shop-studio"} with data.naming.team_roles as []
}

test_uppercase_slug_is_denied if {
	denials := team.deny with input as {"slug": "Web-Developers", "name": "Web Developers"}
	count(denials) == 1
}

test_legacy_slug_skips_the_naming_rules if {
	count(team.deny) == 0 with input as {"slug": "architect", "name": "architect"} with data.legacy.teams as ["architect"]
}

test_legacy_slug_is_reported_as_a_warning if {
	warnings := team.warn with input as {"slug": "architect", "name": "architect"} with data.legacy.teams as ["architect"]
	some warning in warnings
	contains(warning, "legacy slug")
}

test_slug_not_on_the_list_is_still_denied if {
	denials := team.deny with input as {"slug": "architect", "name": "architect"} with data.legacy.teams as ["other-team"]
	count(denials) == 1
}

test_legacy_slug_that_follows_the_rules_comes_off_the_list if {
	warnings := team.warn with input as valid with data.legacy.teams as ["web-frontend-developers"]
	some warning in warnings
	contains(warning, "remove it from the legacy list")
}

test_legacy_does_not_exempt_missing_fields if {
	denials := team.deny with input as {"slug": "architect"} with data.legacy.teams as ["architect"]
	count(denials) == 1
}

test_slug_must_match_the_name if {
	denials := team.deny with input as object.union(valid, {"name": "Totally Different"})
	count(denials) == 1
}

test_slug_is_what_github_derives_from_the_name if {
	count(team.deny) == 0 with input as {"slug": "data-bi", "name": "Data / BI"} with data.legacy.teams as ["data-bi"]
	team.slugify("Web Frontend  Developers") == "web-frontend-developers"
}

test_legacy_slug_may_use_an_underscore if {
	count(team.deny) == 0 with input as {"slug": "data_bi", "name": "data_bi"} with data.legacy.teams as ["data_bi"]
}

test_legacy_does_not_exempt_the_characters if {
	every slug in ["data--bi", "data-bi-", "data.bi", "ent:security"] {
		denials := team.deny with input as {"slug": slug, "name": slug} with data.legacy.teams as [slug]
		denials == {sprintf("team %q: use only lowercase letters, digits, and a single - or _ between them", [slug])}
	}
}
