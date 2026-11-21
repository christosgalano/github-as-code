package github.access_test

import data.github.access

contractor(ends) := file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor", "ends": ends})

admin_exception(ends) := file("repos/acme-api.yaml", {
	"name": "acme-api",
	"team": "acme-web-developers",
	"access": {"acme-web-developers": "admin"},
	"exception": "Runs its own releases",
	"exception_ends": ends,
})

test_a_member_end_date_that_is_not_on_the_calendar_is_denied if {
	every bad in ["2027-02-30", "2027-13-01", "2026-04-31", "2027-02-29"] {
		denials := access.deny with input as array.concat(base, [contractor(bad)]) with time.now_ns as now with data.limits as limits
		denials == {sprintf("member-end-is-a-date: example-dev-1 has ends %s, a day that does not exist", [bad])}
	}
}

test_a_member_end_date_on_the_calendar_is_not_denied if {
	every good in ["2028-02-29", "2027-02-28", "2027-06-30"] {
		count(access.deny) == 0 with input as array.concat(base, [contractor(good)]) with time.now_ns as now with data.limits as limits
	}
}

test_a_missing_or_null_member_end_date_is_not_a_calendar_problem if {
	count({m | some m in access.deny; startswith(m, "member-end-is-a-date")}) == 0 with input as array.concat(base, [contractor(null)]) with time.now_ns as now with data.limits as limits
}

test_a_repository_exception_end_that_is_not_on_the_calendar_is_denied if {
	every bad in ["2027-02-30", "2027-00-10"] {
		denials := access.deny with input as array.concat(base, [admin_exception(bad)]) with time.now_ns as now with data.limits as limits
		sprintf("repository-exception-end-is-a-date: acme-api has exception_ends %s, a day that does not exist", [bad]) in denials
	}
}

test_a_repository_exception_end_on_the_calendar_is_not_denied if {
	count({m | some m in access.deny; startswith(m, "repository-exception-end-is-a-date")}) == 0 with input as array.concat(base, [admin_exception("2027-02-28")]) with time.now_ns as now with data.limits as limits
}

test_warn_days_comes_from_the_limits if {
	# 2026-11-20 is 14 days after the mocked day, and 2026-11-12 is 6.
	soon := array.concat(base, [contractor("2026-11-20")])
	"member-ends-soon: example-dev-1 ends 2026-11-20; offboard them or move the date" in access.warn with input as soon with time.now_ns as now with data.limits as limits
	not "member-ends-soon: example-dev-1 ends 2026-11-20; offboard them or move the date" in access.warn with input as soon with time.now_ns as now with data.limits as object.union(limits, {"warn_days": 7})

	nearer := array.concat(base, [contractor("2026-11-12")])
	"member-ends-soon: example-dev-1 ends 2026-11-12; offboard them or move the date" in access.warn with input as nearer with time.now_ns as now with data.limits as object.union(limits, {"warn_days": 7})
}

test_without_warn_days_nothing_is_due_soon_and_the_limits_fail if {
	soon := array.concat(base, [contractor("2026-11-20")])
	no_days := object.remove(limits, ["warn_days"])
	count({m | some m in access.warn; startswith(m, "member-ends-soon")}) == 0 with input as soon with time.now_ns as now with data.limits as no_days
}

test_a_contractor_end_date_warns_but_never_blocks if {
	past := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor", "ends": "2026-11-05"})])
	count(access.deny) == 0 with input as past with time.now_ns as now with data.limits as limits
	"member-has-ended: example-dev-1 ended 2026-11-05; offboard them or move the date" in access.warn with input as past with time.now_ns as now with data.limits as limits

	soon := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor", "ends": "2026-11-20"})])
	"member-ends-soon: example-dev-1 ends 2026-11-20; offboard them or move the date" in access.warn with input as soon with time.now_ns as now with data.limits as limits

	later := array.concat(base, [file("members/example-dev-1.yaml", {"login": "example-dev-1", "role": "member", "type": "contractor", "ends": "2027-06-30"})])
	count({m | some m in access.warn; startswith(m, "member-")}) == 0 with input as later with time.now_ns as now with data.limits as limits
}

external_reviewed(date) := with_vendor({"review_due": date}, {"example-vendor-2": "pull"})

test_an_overdue_review_warns_and_does_not_block if {
	input_ := external_reviewed("2026-11-05")
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits
	"external-review-is-overdue: example-vendor-2 review_due 2026-11-05; review the access and set a new date, or remove the grants" in warnings
}

test_a_review_due_today_is_overdue if {
	warnings := access.warn with input as external_reviewed("2026-11-06") with time.now_ns as now with data.limits as limits
	"external-review-is-overdue: example-vendor-2 review_due 2026-11-06; review the access and set a new date, or remove the grants" in warnings
}

test_an_external_warns_14_days_before_the_review if {
	warnings := access.warn with input as external_reviewed("2026-11-20") with time.now_ns as now with data.limits as limits
	"external-review-is-due-soon: example-vendor-2 review_due 2026-11-20; review the access and set a new date, or remove the grants" in warnings
}

test_an_external_does_not_warn_before_the_window if {
	warnings := access.warn with input as external_reviewed("2026-11-21") with time.now_ns as now with data.limits as limits
	count([w | some w in warnings; startswith(w, "external-review-")]) == 0
}

test_the_review_warnings_never_ask_for_the_file_to_be_deleted if {
	warnings := access.warn with input as external_reviewed("2026-11-05") with time.now_ns as now with data.limits as limits
	every w in warnings {
		not contains(w, "delete")
	}
}

test_a_review_date_accepts_a_full_timestamp if {
	input_ := with_vendor({"review_due": "2027-03-31T00:00:00Z"}, {"example-vendor-2": "pull"})
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_review_date_must_be_a_date if {
	every bad in ["never", "31/12/2020", "tomorrow"] {
		input_ := with_vendor({"review_due": bad}, {"example-vendor-2": "pull"})
		denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
		sprintf("review-date-is-a-date: example-vendor-2 has %s", [bad]) in denials
	}
}

test_a_review_date_on_a_day_that_does_not_exist_is_refused if {
	input_ := with_vendor({"review_due": "2027-02-30"}, {"example-vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"review-date-is-a-date: example-vendor-2 has 2027-02-30, a day that does not exist"}
}

test_a_review_twelve_months_ahead_is_allowed if {
	input_ := with_vendor({"review_due": "2027-11-06"}, {"example-vendor-2": "pull"})
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

test_a_review_past_the_limit_is_refused if {
	input_ := with_vendor({"review_due": "2027-11-07"}, {"example-vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	denials == {"external-review-is-within-limit: example-vendor-2 review_due 2027-11-07, more than 12 months ahead (policy/data/limits.yaml); set an earlier date and review the access then"}
}

test_the_review_limit_comes_from_data if {
	input_ := with_vendor({"review_due": "2027-05-07"}, {"example-vendor-2": "pull"})
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as object.union(limits, {"externals": {"max_review_months": 6}})
	denials == {"external-review-is-within-limit: example-vendor-2 review_due 2027-05-07, more than 6 months ahead (policy/data/limits.yaml); set an earlier date and review the access then"}
}

test_an_exception_date_warns_but_never_blocks if {
	past := array.concat(base, [file("repos/acme-api.yaml", object.union(admin_repo, {"exception": "x", "exception_ends": "2026-11-05"}))])
	count(access.deny) == 0 with input as past with time.now_ns as now with data.limits as limits
	"repository-exception-has-ended: acme-api ended 2026-11-05; lower the access or move the date" in access.warn with input as past with time.now_ns as now with data.limits as limits

	soon := array.concat(base, [file("repos/acme-api.yaml", object.union(admin_repo, {"exception": "x", "exception_ends": "2026-11-20"}))])
	"repository-exception-ends-soon: acme-api ends 2026-11-20; lower the access or move the date" in access.warn with input as soon with time.now_ns as now with data.limits as limits
}
