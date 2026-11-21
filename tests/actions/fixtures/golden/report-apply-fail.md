<!-- terraform-report:fixture:apply -->
### terraform apply: `fixture`

Failed: apply failed after starting (exit code 1): local-exec provisioner error. 2 changes completed, 1 failed.

Next: the completed changes stay applied, and a failed resource may exist and may be recorded or tainted in the state. Read the error, fix the cause, then run the workflow again from the start (Re-run all jobs, not only failed jobs) so a fresh plan is made and approved. Do not run the old saved plan again.

<details open><summary>Errors (1)</summary>

```text
Error: local-exec provisioner error

  with terraform_data.boom[0],
  on main.tf line 33, in resource "terraform_data" "boom":
  33:   provisioner "local-exec" {

Error running command 'echo boom >&2; exit 1': exit status 1. Output: boom

```

</details>

<details open><summary>Changes (3)</summary>

2 completed, 1 failed.

```diff
+terraform_data.kept created
+terraform_data.replaced created
-terraform_data.boom[0] FAILED: local-exec provisioner error
```

</details>

Command: `terraform -chdir=fixture apply`

<details><summary>Full output</summary>

```text
terraform_data.kept: Creating...
terraform_data.replaced: Creating...
terraform_data.boom[0]: Creating...
terraform_data.kept: Creation complete after 0s [id=ID]
terraform_data.replaced: Creation complete after 0s [id=ID]
terraform_data.boom[0]: Provisioning with 'local-exec'...
terraform_data.boom[0] (local-exec): Executing: ["/bin/sh" "-c" "echo boom >&2; exit 1"]
terraform_data.boom[0] (local-exec): boom
╷
│ Error: local-exec provisioner error
│ 
│   with terraform_data.boom[0],
│   on main.tf line 33, in resource "terraform_data" "boom":
│   33:   provisioner "local-exec" {
│ 
│ Error running command 'echo boom >&2; exit 1': exit status 1. Output: boom
│ 
╵
```

</details>
