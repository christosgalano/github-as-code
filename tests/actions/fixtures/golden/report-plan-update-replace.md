<!-- terraform-report:fixture:plan -->
### terraform plan: `fixture`

Passed: plan has 1 to add, 1 to change, 1 to destroy.

> [!WARNING]
> This plan replaces 1 resource: each is destroyed and created again. Check them before you approve.

<details open><summary>Changes (2)</summary>

2 resources: 1 to update, 1 to replace. A replacement is one resource, and counts as one add and one destroy in Terraform's totals.

```diff
!terraform_data.kept will be updated in-place
!terraform_data.replaced must be replaced
```

</details>

Command: `terraform -chdir=fixture plan`

<details><summary>Full output</summary>

```text

Terraform used the selected providers to generate the following execution
plan. Resource actions are indicated with the following symbols:
  ~ update in-place
-/+ destroy and then create replacement

Terraform will perform the following actions:

  # terraform_data.kept will be updated in-place
  ~ resource "terraform_data" "kept" {
        id     = "00000000-0000-0000-0000-000000000000"
      ~ input  = "example" -> "changed"
      ~ output = "example" -> (known after apply)
    }

  # terraform_data.replaced must be replaced
-/+ resource "terraform_data" "replaced" {
      ~ id               = "00000000-0000-0000-0000-000000000000" -> (known after apply)
      ~ triggers_replace = [
          ~ "one" -> "two",
        ]
    }

Plan: 1 to add, 1 to change, 1 to destroy.

Changes to Outputs:
  ~ name = "example" -> (known after apply)

─────────────────────────────────────────────────────────────────────────────

```

</details>
