run "name_is_passed_to_the_resource" {
  command = plan

  variables {
    name = "example"
  }

  assert {
    condition     = terraform_data.this.input == "example"
    error_message = "the name must reach the resource"
  }
}

run "empty_name_is_rejected" {
  command = plan

  variables {
    name = ""
  }

  expect_failures = [var.name]
}
