package github.property_test

import data.github.property

# The type, and who may edit, are the JSON Schema's job: schemas/tests/invalid/org-property/. These rules judge the fields that
# depend on each other.

valid := {"type": "single_select", "required": true, "default": "none", "allowed_values": ["none", "standard"], "editable_by": "org_actors"}

test_a_valid_property_has_no_denials if {
	count(property.deny) == 0 with input as valid
}

test_a_plain_string_property_is_valid if {
	count(property.deny) == 0 with input as {"type": "string"}
}

test_a_select_needs_allowed_values if {
	denials := property.deny with input as {"type": "single_select"}
	count(denials) == 1
}

test_the_default_must_be_allowed if {
	denials := property.deny with input as object.union(valid, {"default": "strict"})
	count(denials) == 1
}

test_a_required_property_needs_a_default if {
	denials := property.deny with input as {"type": "string", "required": true}
	count(denials) == 1
}
