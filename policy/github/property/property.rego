# METADATA
# scope: package
# description: |
#   Rules for an organisation custom property entry that the JSON Schema (schemas/org-property.schema.json) cannot express: the
#   fields that depend on each other. Input is one file from config/org/properties/, for example:
#     type: single_select
#     required: true
#     default: none
#     allowed_values: [none, standard, strict]
# entrypoint: true
package github.property

# METADATA
# title: A select property lists its allowed values.
# description: single_select needs a non-empty allowed_values.
deny contains msg if {
	input.type == "single_select"
	count(object.get(input, "allowed_values", [])) == 0
	msg := "property: a select property needs allowed_values"
}

# METADATA
# title: The default is one of the allowed values.
# description: For a select property the default must be listed in allowed_values.
deny contains msg if {
	input.type == "single_select"
	default_value := object.get(input, "default", null)
	default_value != null
	not default_value in object.get(input, "allowed_values", [])
	msg := sprintf("property: the default %q is not in allowed_values", [default_value])
}

# METADATA
# title: A required property has a default.
# description: Existing repositories get the default when a property becomes required.
deny contains msg if {
	input.required == true
	object.get(input, "default", null) == null
	msg := "property: a required property needs a default"
}
