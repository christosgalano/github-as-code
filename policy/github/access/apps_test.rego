package github.access_test

import data.github.access

app := {"slug": "example-deploy", "team": "acme-web-developers", "reason": "Deploys the frontend.", "repositories": ["acme-frontend"], "permissions": {"contents": "write"}}

test_an_app_on_selected_repositories_may_write if {
	input_ := array.concat(base, [file("apps/example-deploy.yaml", app)])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits
}

bare_app := object.remove(app, ["permissions"])

test_an_app_on_all_repositories_only_reads if {
	reads := array.concat(base, [file("apps/example-deploy.yaml", object.union(bare_app, {"repositories": "all", "permissions": {"metadata": "read"}}))])
	count(access.deny) == 0 with input as reads with time.now_ns as now with data.limits as limits

	writes := array.concat(base, [file("apps/example-deploy.yaml", object.union(bare_app, {"repositories": "all", "permissions": {"metadata": "read", "administration": "admin", "workflows": "write"}}))])
	denials := access.deny with input as writes with time.now_ns as now with data.limits as limits
	denials == {
		"app-on-all-repositories-only-reads: example-deploy holds administration admin",
		"app-on-all-repositories-only-reads: example-deploy holds workflows write",
	}
}

test_an_app_has_an_owner_team_that_exists if {
	ghost := array.concat(base, [file("apps/example-deploy.yaml", object.union(app, {"team": "acme-ghost"}))])
	denials := access.deny with input as ghost with time.now_ns as now with data.limits as limits
	denials == {"app-has-an-owner-team: example-deploy names acme-ghost"}

	missing := array.concat(base, [file("apps/example-deploy.yaml", object.remove(app, ["team"]))])
	denials_missing := access.deny with input as missing with time.now_ns as now with data.limits as limits
	denials_missing == {"app-has-an-owner-team: example-deploy names (none)"}
}

test_an_app_says_what_it_is_for_and_where if {
	blank := array.concat(base, [file("apps/example-deploy.yaml", object.union(app, {"reason": " "}))])
	denials := access.deny with input as blank with time.now_ns as now with data.limits as limits
	denials == {"app-has-a-reason: example-deploy"}

	null_reason := array.concat(base, [file("apps/example-deploy.yaml", object.union(app, {"reason": null}))])
	denials_null := access.deny with input as null_reason with time.now_ns as now with data.limits as limits
	denials_null == {"app-has-a-reason: example-deploy"}

	unknown := array.concat(base, [file("apps/example-deploy.yaml", object.union(app, {"repositories": ["acme-frontend", "acme-ghost"]}))])
	denials_unknown := access.deny with input as unknown with time.now_ns as now with data.limits as limits
	denials_unknown == {"app-names-known-repositories: example-deploy names acme-ghost"}
}

test_an_app_file_is_named_after_its_slug if {
	input_ := array.concat(base, [file("apps/other.yaml", app)])
	denials := access.deny with input as input_ with time.now_ns as now with data.limits as limits
	count({m | some m in denials; startswith(m, "file-name-is-the-key")}) == 1
}

app_with(extra) := array.concat(base, [file("apps/example-deploy.yaml", object.union(app, extra))])

test_an_app_exception_needs_an_end_date if {
	"app-exception-has-an-end: example-deploy has an exception without exception_ends" in access.deny with input as app_with({"exception": "Owned by a personal account"}) with time.now_ns as now with data.limits as limits
	count({d | some d in access.deny; startswith(d, "app-exception")}) == 0 with input as app_with({"exception": "Owned by a personal account", "exception_ends": "2027-05-27"}) with time.now_ns as now with data.limits as limits
}

test_an_app_exception_end_is_a_real_day if {
	"app-exception-end-is-a-date: example-deploy has exception_ends 2027-02-30, a day that does not exist" in access.deny with input as app_with({"exception": "x", "exception_ends": "2027-02-30"}) with time.now_ns as now with data.limits as limits
}

test_an_app_exception_warns_near_and_after_its_end if {
	ended := access.warn with input as app_with({"exception": "x", "exception_ends": "2020-01-01"}) with time.now_ns as now with data.limits as limits
	"app-exception-has-ended: example-deploy ended 2020-01-01; settle the exception or move the date" in ended
	far := access.warn with input as app_with({"exception": "x", "exception_ends": "2099-01-01"}) with time.now_ns as now with data.limits as limits
	count({w | some w in far; startswith(w, "app-exception")}) == 0
}
