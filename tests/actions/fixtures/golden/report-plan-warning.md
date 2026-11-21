<!-- terraform-report:fixture:plan -->
### terraform plan: `fixture`

Passed: plan has 1 to add, 0 to change, 0 to destroy.

<details open><summary>Changes (1)</summary>

1 resource: 1 to create.

```diff
+terraform_data.a will be created
```

</details>

<details open><summary>Warnings (1)</summary>

```text
Warning: Check block assertion failed

  on main.tf line 7, in check "demo":
   7:     condition     = terraform_data.a.input == "y"
    ├────────────────
    │ terraform_data.a.input is "x"

input should be y
```

</details>

Command: `terraform -chdir=fixture plan`

<details><summary>Full output</summary>

```text

Terraform used the selected providers to generate the following execution
plan. Resource actions are indicated with the following symbols:
  + create

Terraform will perform the following actions:

  # terraform_data.a will be created
  + resource "terraform_data" "a" {
      + id     = (known after apply)
      + input  = "x"
      + output = (known after apply)
    }

Plan: 1 to add, 0 to change, 0 to destroy.
╷
│ Warning: Check block assertion failed
│ 
│   on main.tf line 7, in check "demo":
│    7:     condition     = terraform_data.a.input == "y"
│     ├────────────────
│     │ terraform_data.a.input is "x"
│ 
│ input should be y
╵
```

</details>
