package github.access_test

import data.github.access

test_file_name_must_be_the_key if {
	input_ := array.concat(base, [file("members/example-dev-1.yaml", {"login": "someone-else", "role": "member"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({m | some m in denials; startswith(m, "file-name-is-the-key")}) == 1
}

test_names_that_differ_only_in_case_are_denied if {
	input_ := array.concat(base, [file("members/Example-Lead.yaml", {"login": "Example-Lead", "role": "member"})])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	"names-are-unique-without-case: members/Example-Lead.yaml" in denials
	"names-are-unique-without-case: members/example-lead.yaml" in denials
}

warn_limit_message := "limits-are-set: limits.warn_days is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"

review_limit_message := "limits-are-set: limits.externals.max_review_months is missing or not a whole number of at least 1; set it in policy/data/limits.yaml and run conftest with --data policy/data"

control_limit_message := "limits-are-set: limits.control_repository is missing or blank; set it in policy/data/limits.yaml and run conftest with --data policy/data"

test_missing_limits_fail_closed if {
	denials := access.deny with input as base with time.now_ns as now
	denials == {review_limit_message, warn_limit_message, control_limit_message}
}

test_each_bad_limit_fails_closed if {
	every months in [0, -1, 1.5, "12", null] {
		access.deny == {review_limit_message} with input as base with time.now_ns as now with data.limits as object.union(limits, {"externals": {"max_review_months": months}})
	}
}

test_each_bad_warn_days_fails_closed if {
	every days in [0, -1, 14.5, "14", null] {
		access.deny == {warn_limit_message} with input as base with time.now_ns as now with data.limits as object.union(limits, {"warn_days": days})
	}
	access.deny == {warn_limit_message} with input as base with time.now_ns as now with data.limits as object.remove(limits, ["warn_days"])
}

test_a_missing_or_blank_control_repository_fails_closed if {
	every control in [null, "", "  ", 7] {
		access.deny == {control_limit_message} with input as base with time.now_ns as now with data.limits as object.union(limits, {"control_repository": control})
	}
	access.deny == {control_limit_message} with input as base with time.now_ns as now with data.limits as object.remove(limits, ["control_repository"])
}
