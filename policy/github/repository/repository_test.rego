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
	every name in ["platform-github-repo", "platform-github-as-code", "platform-workflows"] {
		count(repository.deny) == 0 with input as object.union(valid, {"name": name})
	}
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

no_scan_warning := "repository \"shop-frontend\": secret_scanning is not true, so the organisation's secret scan does not run on it"

test_a_repository_without_the_secret_scan_warns if {
	warnings := repository.warn with input as object.union(valid, {"actions": true})
	no_scan_warning in warnings
}

# The scan is a required workflow: it cannot run where Actions do not, or on an archived repository, so neither warns.
test_a_repository_where_the_scan_cannot_run_does_not_warn if {
	every extra in [{}, {"actions": false}, {"actions": true, "archived": true}] {
		not no_scan_warning in repository.warn with input as object.union(valid, extra)
	}
}

test_a_repository_with_the_secret_scan_does_not_warn_about_it if {
	warnings := repository.warn with input as object.union(valid, {"actions": true, "properties": {"secret_scanning": true}})
	not "repository \"shop-frontend\": secret_scanning is not true, so the organisation's secret scan does not run on it" in warnings
}

test_secret_scanning_as_the_string_true_is_on if {
	warnings := repository.warn with input as object.union(valid, {"actions": true, "properties": {"secret_scanning": "true"}})
	not "repository \"shop-frontend\": secret_scanning is not true, so the organisation's secret scan does not run on it" in warnings
}

test_legacy_name_may_use_uppercase_and_an_underscore if {
	every name in ["Style-guide", "style_guide"] {
		count(repository.deny) == 0 with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
	}
}

test_legacy_does_not_exempt_the_characters if {
	every name in [".github", "style--guide", "-style", "style guide"] {
		denials := repository.deny with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
		denials == {sprintf("repository %q: use only letters, digits, and a single - or _ between them", [name])}
	}
}

test_legacy_does_not_exempt_githubs_length_limit if {
	name := concat("", [x | some _ in numbers.range(1, 101); x := "a"])
	denials := repository.deny with input as object.union(valid, {"name": name}) with data.legacy.repositories as [name]
	denials == {sprintf("repository %q: GitHub allows at most 100 characters", [name])}
}

test_the_secret_scan_needs_actions if {
	denials := repository.deny with input as object.union(valid, {"properties": {"secret_scanning": true}})
	denials == {`repository "shop-frontend": secret_scanning is true, so the scan workflow must run: set actions: true`}
}

test_the_secret_scan_with_actions_passes if {
	count(repository.deny) == 0 with input as object.union(valid, {"properties": {"secret_scanning": true}, "actions": true})
}

test_security_updates_need_alerts if {
	denials := repository.deny with input as object.union(valid, {"dependabot": {"security_updates": true}})
	count(denials) == 1
}

test_security_updates_with_alerts_are_allowed if {
	count(repository.deny) == 0 with input as object.union(valid, {"dependabot": {"alerts": true, "security_updates": true}})
}

test_alerts_alone_and_no_field_are_allowed if {
	count(repository.deny) == 0 with input as object.union(valid, {"dependabot": {"alerts": true}})
	count(repository.deny) == 0 with input as valid
}

test_an_archived_repository_with_dependabot_is_denied if {
	denials := repository.deny with input as object.union(valid, {"archived": true, "id": 1001, "dependabot": {"alerts": true}})
	denials == {`archived-repository-has-no-dependabot: repository "shop-frontend": archived, so GitHub refuses Dependabot settings; remove the dependabot lines`}
}

test_an_archived_repository_without_dependabot_passes if {
	count(repository.deny) == 0 with input as object.union(valid, {"archived": true, "id": 1001})
	count(repository.deny) == 0 with input as object.union(valid, {"archived": true, "id": 1001, "dependabot": {}})
}

test_dependabot_on_a_repository_that_is_not_archived_passes if {
	count(repository.deny) == 0 with input as object.union(valid, {"archived": false, "dependabot": {"alerts": true}})
}

self_review_warning(env) := sprintf(`environment-production-has-no-self-review: repository "shop-frontend": environment %q looks like production and sets allow_self_review; remove it, so a second person approves`, [env])

with_environments(environments) := object.union(described, {"actions": true, "environments": environments})

test_a_production_environment_that_allows_self_review_warns_and_never_blocks if {
	every env in ["prod", "Production", "tg-apply-prod", "prod:eu"] {
		entry := with_environments({env: {"reviewers": ["shop-approvers"], "allow_self_review": true}})
		repository.warn == {self_review_warning(env)} with input as entry
			with data.naming.production_environments as ["prod", "production"]
		count(repository.deny) == 0 with input as entry with data.naming.production_environments as ["prod", "production"]
	}
}

test_a_non_production_environment_may_allow_self_review if {
	every env in ["staging", "dev", "preprod", "product-demo"] {
		count(repository.warn) == 0 with input as with_environments({env: {"reviewers": ["shop-approvers"], "allow_self_review": true}})
			with data.naming.production_environments as ["prod", "production"]
	}
}

test_a_production_environment_without_self_review_does_not_warn if {
	every entry in [{"reviewers": ["shop-approvers"]}, {"reviewers": ["shop-approvers"], "allow_self_review": false}] {
		count(repository.warn) == 0 with input as with_environments({"prod": entry})
			with data.naming.production_environments as ["prod"]
	}
}

test_no_production_words_means_no_self_review_warning if {
	count(repository.warn) == 0 with input as with_environments({"prod": {"allow_self_review": true}})
		with data.naming.production_environments as []
}

internal_warning := "repository-internal-needs-an-exception: repository \"shop-frontend\" is internal; add an exception that says why, or make it private"

test_an_internal_repository_without_an_exception_warns_and_never_blocks if {
	shared := object.union(valid, {"visibility": "internal"})
	internal_warning in repository.warn with input as shared
	count(repository.deny) == 0 with input as shared
}

test_an_internal_repository_with_an_exception_does_not_warn if {
	shared := object.union(valid, {"visibility": "internal", "exception": "Shared tooling every member reads"})
	not internal_warning in repository.warn with input as shared
}

test_a_private_repository_does_not_warn_about_visibility if {
	not internal_warning in repository.warn with input as valid
}

test_a_new_repository_cannot_start_archived if {
	denials := repository.deny with input as object.union(valid, {"archived": true})
	some d in denials
	startswith(d, "repository-new-is-not-archived")
}

merge_block := {"required_checks": [{"context": "Integration tests", "app": "github-actions"}]}

test_a_merge_block_on_a_repository_with_actions_passes if {
	count(repository.deny) == 0 with input as object.union(valid, {"actions": true, "merge": merge_block})
}

test_a_merge_block_without_actions_is_denied if {
	denials := repository.deny with input as object.union(valid, {"merge": merge_block})
	denials == {`merge-checks-can-run: repository "shop-frontend" requires "Integration tests" from GitHub Actions without actions: true; it would never report and nothing could merge`}
}

test_a_context_named_twice_is_denied if {
	twice := {"required_checks": [{"context": "Build", "app": "github-actions"}, {"context": "Build", "app": "github-actions"}]}
	denials := repository.deny with input as object.union(valid, {"actions": true, "merge": twice})
	denials == {`merge-checks-are-unique: repository "shop-frontend" requires "Build" more than once`}
}

test_an_archived_repository_with_a_merge_block_is_denied if {
	denials := repository.deny with input as object.union(valid, {"archived": true, "id": 1001, "actions": true, "merge": merge_block})
	denials == {`archived-repository-has-no-merge: repository "shop-frontend": archived, so GitHub refuses its rulesets; remove the merge block`}
}

test_adopting_a_ruleset_needs_an_existing_repository if {
	adopt := object.union(merge_block, {"ruleset_id": 91001})
	denials := repository.deny with input as object.union(valid, {"actions": true, "merge": adopt})
	denials == {`merge-adopts-on-an-existing-repository: repository "shop-frontend" has no id, so it would be created, and there is no ruleset to adopt; remove merge.ruleset_id`}
	count(repository.deny) == 0 with input as object.union(valid, {"id": 1001, "actions": true, "merge": adopt})
}
