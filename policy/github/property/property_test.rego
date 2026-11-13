package github.property_test

import data.github.property

valid := {"type": "single_select", "required": true, "default": "none", "allowed_values": ["none", "standard"], "editable_by": "org_actors"}

test_a_valid_property_has_no_denials if {
	count(property.deny) == 0 with input as valid
}

test_a_plain_string_property_is_valid if {
	count(property.deny) == 0 with input as {"type": "string"}
}

test_type_is_required if {
	denials := property.deny with input as {}
	count(denials) == 1
}

test_type_must_be_known if {
	denials := property.deny with input as {"type": "number"}
	count(denials) == 1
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

test_editable_by_must_be_known if {
	denials := property.deny with input as object.union(valid, {"editable_by": "everyone"})
	count(denials) == 1
}
