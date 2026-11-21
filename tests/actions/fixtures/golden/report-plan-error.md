<!-- terraform-report:fixture:plan -->
### terraform plan: `fixture`

Failed: plan failed (exit code 1): Value for undeclared variable.

Next: fix the cause and run the workflow again.

<details open><summary>Errors (1)</summary>

```text
Error: Value for undeclared variable

A variable named "nope" was assigned on the command line, but the root
module does not declare a variable of that name. To use this value, add a
"variable" block to the configuration.
```

</details>

Command: `terraform -chdir=fixture plan`

<details><summary>Full output</summary>

```text
╷
│ Error: Value for undeclared variable
│ 
│ A variable named "nope" was assigned on the command line, but the root
│ module does not declare a variable of that name. To use this value, add a
│ "variable" block to the configuration.
╵
```

</details>
