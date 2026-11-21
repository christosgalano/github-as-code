# A rule over the JSON of a Terraform plan.
package terraform.fixture

deny contains msg if {
	some change in input.resource_changes
	change.type == "terraform_data"
	change.change.after.input == "forbidden"
	msg := sprintf("%s: input must not be 'forbidden'", [change.address])
}
