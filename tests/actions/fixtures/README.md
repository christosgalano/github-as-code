# Fixtures for the action tests

- `root/`: a Terraform root with built-in resources only (`terraform_data`, `local-exec`). No provider download, no
  credentials, local state. `-var` switches it between create, replace and a failing apply.
- `module/`: a module with `terraform test` files, for the `terraform-test` action.
- `tflint.hcl`: tflint config with the bundled ruleset only.
- `conftest/`: policies and inputs for the `conftest` action tests.
- `logs/`: real output of Terraform 1.17.1 on `root/` (ANSI colour stripped, ids, timings and local paths normalised), as
  the actions see it. A plan is `terraform plan -detailed-exitcode -out=<file>`.
- `golden/`: the Markdown reports rendered from those logs by `render-report.sh`.
