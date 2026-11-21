package github.access_test

import data.github.access

ghost_repo := file("repos/acme-api.yaml", {"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push", "acme-ghost": "pull"}})

ignore_ghost := [{"rule": "repository-grants-known-teams", "subject": "acme-api grants acme-ghost"}]

test_an_ignored_violation_does_not_block if {
	input_ := array.concat(base, [ghost_repo])
	count(access.deny) == 0 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
}

test_an_ignored_violation_is_still_shown if {
	input_ := array.concat(base, [ghost_repo])
	warnings := access.warn with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
	"ignored (known debt): repository-grants-known-teams: acme-api grants acme-ghost" in warnings
}

test_an_ignore_matches_the_whole_message_not_a_prefix if {
	input_ := array.concat(base, [ghost_repo])
	other := [{"rule": "repository-grants-known-teams", "subject": "acme-api"}]
	count(access.deny) == 1 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as other
}

test_an_ignore_for_another_rule_does_not_apply if {
	input_ := array.concat(base, [ghost_repo])
	other := [{"rule": "member-joins-known-teams", "subject": "acme-api grants acme-ghost"}]
	count(access.deny) == 1 with input as input_ with time.now_ns as now with data.limits as limits with data.ignores.access as other
}

test_an_ignore_with_nothing_to_ignore_asks_to_be_removed if {
	warnings := access.warn with input as base with time.now_ns as now with data.limits as limits with data.ignores.access as ignore_ghost
	"stale ignore, remove it: repository-grants-known-teams acme-api grants acme-ghost" in warnings
}
