package github.repository_test

import data.github.repository

valid := {"name": "shop-frontend", "team": "web-frontend-developers", "visibility": "private"}

test_valid_entry_has_no_denials if {
	count(repository.deny) == 0 with input as valid
}

test_missing_fields_are_denied if {
	denials := repository.deny with input as {"name": "shop-frontend"}
	count(denials) == 2
}

test_uppercase_is_denied if {
	denials := repository.deny with input as object.union(valid, {"name": "Style-guide"})
	count(denials) == 1
}

test_single_part_is_denied if {
	denials := repository.deny with input as object.union(valid, {"name": "bastion"})
	count(denials) == 1
}

test_underscore_is_denied if {
	denials := repository.deny with input as object.union(valid, {"name": "shop_frontend"})
	count(denials) == 1
}

test_too_long_is_denied if {
	long := concat("-", ["shop", "frontend", "aaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbbbbbb", "cccccccccc"])
	denials := repository.deny with input as object.union(valid, {"name": long})
	count(denials) == 1
}

test_a_platform_name_may_end_in_anything if {
	some name in ["platform-github-repo", "platform-github-as-code", "platform-workflows"]
	count(repository.deny) == 0 with input as object.union(valid, {"name": name})
}

test_public_needs_exception if {
	denials := repository.deny with input as object.union(valid, {"visibility": "public"})
	count(denials) == 1
}

test_public_with_exception_is_allowed if {
	count(repository.deny) == 0 with input as object.union(valid, {"visibility": "public", "exception": "open source library"})
}

# An entry with nothing to warn about: a description and the secret scan.
described := object.union(valid, {"description": "Customer web application", "properties": {"secret_scanning": true}})

test_unusual_workload_type_warns if {
	warnings := repository.warn with input as object.union(described, {"name": "shop-fe"})
		with data.naming.repository_workloads as ["frontend"]
	count(warnings) == 1
}

test_usual_workload_type_does_not_warn if {
	count(repository.warn) == 0 with input as described with data.naming.repository_workloads as ["frontend"]
}

test_no_workload_types_means_no_warning if {
	count(repository.warn) == 0 with input as object.union(described, {"name": "shop-fe"})
		with data.naming.repository_workloads as []
}

test_workload_helper if {
	repository.workload("shop-frontend-e2e") == "e2e"
}

test_legacy_name_skips_the_naming_rules if {
	count(repository.deny) == 0 with input as object.union(valid, {"name": "bastion"}) with data.legacy.repositories as ["bastion"]
}

test_legacy_name_is_reported_as_a_warning if {
	warnings := repository.warn with input as object.union(valid, {"name": "bastion"}) with data.legacy.repositories as ["bastion"]
	some warning in warnings
	contains(warning, "legacy name")
}

test_name_not_on_the_list_is_still_denied if {
	denials := repository.deny with input as object.union(valid, {"name": "bastion"}) with data.legacy.repositories as ["other-repo"]
	count(denials) == 1
}

test_legacy_name_that_follows_the_rules_comes_off_the_list if {
	warnings := repository.warn with input as valid with data.legacy.repositories as ["shop-frontend"]
	some warning in warnings
	contains(warning, "remove it from the legacy list")
}

test_legacy_does_not_exempt_the_baseline_rules if {
	denials := repository.deny with input as object.union(valid, {"name": "bastion", "visibility": "public"}) with data.legacy.repositories as ["bastion"]
	count(denials) == 1
}

test_legacy_does_not_exempt_missing_fields if {
	denials := repository.deny with input as {"name": "bastion"} with data.legacy.repositories as ["bastion"]
	count(denials) == 2
}

test_exception_must_be_a_reason_not_a_flag if {
	denials := repository.deny with input as object.union(valid, {"visibility": "public", "exception": true})
	count(denials) == 2
}

test_empty_exception_is_denied if {
	denials := repository.deny with input as object.union(valid, {"visibility": "public", "exception": "  "})
	count(denials) == 1
}

test_a_missing_description_warns if {
	warnings := repository.warn with input as valid
	some warning in warnings
	contains(warning, "add a description")
}

test_a_description_does_not_warn_about_itself if {
	warnings := repository.warn with input as object.union(valid, {"description": "Customer web application"})
	count({w | some w in warnings; contains(w, "add a description")}) == 0
}

test_a_setting_override_needs_an_exception if {
	denials := repository.deny with input as object.union(valid, {"settings": {"allow_forking": true}})
	"repository \"shop-frontend\": settings.allow_forking overrides a default and needs an exception with a reason" in denials
}

test_a_setting_override_with_a_reason_is_allowed if {
	count(repository.deny) == 0 with input as object.union(valid, {"settings": {"has_wiki": true}, "exception": "The team keeps its runbooks in the wiki."})
}

test_topics_are_not_an_override if {
	count(repository.deny) == 0 with input as object.union(valid, {"settings": {"topics": ["docs"]}})
}

test_no_settings_is_no_override if {
	count(repository.deny) == 0 with input as valid
}

test_a_repository_without_the_secret_scan_warns if {
	warnings := repository.warn with input as valid
	"repository \"shop-frontend\": secret_scanning is not true, so the organisation's secret scan does not run on it" in warnings
}

test_a_repository_with_the_secret_scan_does_not_warn_about_it if {
	warnings := repository.warn with input as object.union(valid, {"properties": {"secret_scanning": true}})
	not "repository \"shop-frontend\": secret_scanning is not true, so the organisation's secret scan does not run on it" in warnings
}

test_legacy_name_may_use_uppercase_and_an_underscore if {
	some name in ["Style-guide", "style_guide"]
	count(repository.deny) == 0 with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
}

test_legacy_does_not_exempt_the_characters if {
	some name in [".github", "style--guide", "-style", "style guide"]
	denials := repository.deny with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
	denials == {sprintf("repository %q: use only letters, digits, and a single - or _ between them", [name])}
}

test_legacy_does_not_exempt_githubs_length_limit if {
	name := concat("", [x | some _ in numbers.range(1, 101); x := "a"])
	denials := repository.deny with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
	denials == {sprintf("repository %q: GitHub allows at most 100 characters", [name])}
}
