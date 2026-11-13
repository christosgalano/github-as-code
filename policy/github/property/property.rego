# METADATA
# scope: package
# description: |
#  Rules for an organisation custom property entry. Input is one file from config/org/properties/, for example:
#    type: single_select
#    required: true
#    default: none
#    allowed_values: [none, standard, strict]
# entrypoint: true
package github.property

types := {"string", "single_select", "true_false"}

editors := {"org_actors", "org_and_repo_actors"}

# METADATA
# title: A property has a type.
# description: The entry must set type.
deny contains msg if {
	object.get(input, "type", null) == null
	msg := "property entry: \"type\" is required"
}

# METADATA
# title: The type is known.
# description: The type is string, single_select, or true_false (the types a repository file can set).
deny contains msg if {
	type := object.get(input, "type", null)
	type != null
	not type in types
	msg := sprintf("property: type %q is not one of %s", [type, concat(", ", sort(types))])
}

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

# METADATA
# title: Who can change the value is known.
# description: editable_by is org_actors or org_and_repo_actors.
deny contains msg if {
	editor := object.get(input, "editable_by", null)
	editor != null
	not editor in editors
	msg := sprintf("property: editable_by %q is not one of %s", [editor, concat(", ", sort(editors))])
}
