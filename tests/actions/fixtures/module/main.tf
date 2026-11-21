# Fixture module for the terraform-test action tests. Built-in resource only.
terraform {
  required_version = ">= 1.6"
}

variable "name" {
  type = string

  validation {
    condition     = length(var.name) > 0
    error_message = "name must not be empty."
  }
}

resource "terraform_data" "this" {
  input = var.name
}

output "id" {
  value = terraform_data.this.id
}
