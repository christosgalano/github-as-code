# Fixture root for the Terraform action tests. Only built-in resources: no provider download, no credentials,
# local state. Variables switch the plan between create, update, replace and a failing apply.
terraform {
  required_version = ">= 1.6"
}

variable "name" {
  type    = string
  default = "example"
}

variable "replace_token" {
  type    = string
  default = "one"
}

variable "fail" {
  type    = bool
  default = false
}

resource "terraform_data" "kept" {
  input = var.name
}

resource "terraform_data" "replaced" {
  triggers_replace = [var.replace_token]
}

resource "terraform_data" "boom" {
  count = var.fail ? 1 : 0

  provisioner "local-exec" {
    command = "echo boom >&2; exit 1"
  }
}

output "name" {
  value = terraform_data.kept.output
}
