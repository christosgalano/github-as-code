<!-- terraform-report:fixture:plan -->
### terraform plan: `fixture`

Passed: plan has 2 to add, 0 to change, 0 to destroy.

<details open><summary>Changes (2)</summary>

2 resources: 2 to create.

```diff
+terraform_data.kept will be created
+terraform_data.replaced will be created
```

</details>

Command: `terraform -chdir=fixture plan`

<details><summary>Full output</summary>

```text

Terraform used the selected providers to generate the following execution
plan. Resource actions are indicated with the following symbols:
  + create

Terraform will perform the following actions:

  # terraform_data.kept will be created
  + resource "terraform_data" "kept" {
      + id     = (known after apply)
      + input  = "example"
      + output = (known after apply)
    }

  # terraform_data.replaced will be created
  + resource "terraform_data" "replaced" {
      + id               = (known after apply)
      + triggers_replace = [
          + "one",
        ]
    }

Plan: 2 to add, 0 to change, 0 to destroy.

Changes to Outputs:
  + name = (known after apply)

─────────────────────────────────────────────────────────────────────────────

```

</details>
