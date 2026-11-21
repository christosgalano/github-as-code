# Fixture policy for the conftest action tests: a naming rule with an allow list in data, a warning, and a message
# that needs escaping.
package fixture.repo

# Optional data: without a data file the list is empty (a bare data.names would be undefined and the rule would
# never fire).
default allowed_names := []

allowed_names := data.names

deny contains msg if {
	not startswith(input.name, "ok-")
	not input.name in allowed_names
	msg := sprintf("%s: name must start with ok-", [input.name])
}

deny contains msg if {
	input.name == "weird"
	msg := "50% done\nsecond line | with a pipe"
}

warn contains msg if {
	not input.description
	msg := sprintf("%s: has no description", [input.name])
}
