package github.access

# METADATA
# title: A new private repository asks only for the secret scanning the organisation has.
# description: |
#   Advisory. GitHub gives secret scanning and push protection to a private or internal repository only with Secret Protection (or
#   Advanced Security), so without secret_protection: true in org/organization.yaml terraform/repos creates it without them. A new
#   file (no id) that sets either to true would not get it; say so in the file, or set secret_protection once the licence is there.
warn contains msg if {
	not secret_protection
	some name, repo in repos
	is_object(repo)
	object.get(repo, "visibility", "private") != "public"
	object.get(repo, "id", null) == null
	some field in ["secret_scanning", "push_protection"]
	repo.settings[field] == true
	msg := sprintf(
		"%s: %s sets %s, which %s; it is created without it. Set secret_protection: true in org/organization.yaml when the organisation has it, or remove the setting",
		["secret-protection-is-available", name, field, "GitHub gives a private or internal repository only with Secret Protection"],
	)
}
