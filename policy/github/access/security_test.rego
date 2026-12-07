package github.access_test

import data.github.access

secret_warnings(warnings) := {m | some m in warnings; startswith(m, "secret-protection-is-available")}

asking(extra) := file("repos/acme-api.yaml", object.union({"name": "acme-api", "team": "acme-web-developers", "access": {"acme-web-developers": "push"}, "settings": {"secret_scanning": true}}, extra))

organization(secret_protection) := file("org/organization.yaml", {"organization": {"membership": "files", "secret_protection": secret_protection}})

test_a_new_private_repository_that_asks_for_secret_scanning_warns_without_secret_protection if {
	every org in [[], [organization(false)]] {
		warnings := access.warn with input as array.flatten([base, org, [asking({})]]) with data.limits as limits with time.now_ns as now
		secret_warnings(warnings) == {"secret-protection-is-available: acme-api sets secret_scanning, which GitHub gives a private or internal repository only with Secret Protection; it is created without it. Set secret_protection: true in org/organization.yaml when the organisation has it, or remove the setting"}
	}
}

test_secret_scanning_passes_with_secret_protection_on_a_public_or_an_existing_repository if {
	every inputs in [
		array.concat(base, [organization(true), asking({})]),
		array.concat(base, [asking({"visibility": "public"})]),
		array.concat(base, [asking({"id": 123})]),
		array.concat(base, [asking({"settings": {"secret_scanning": false}})]),
	] {
		count(secret_warnings(access.warn)) == 0 with input as inputs with data.limits as limits with time.now_ns as now
	}
}
