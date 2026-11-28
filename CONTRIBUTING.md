# Contributing

Fork the repository, clone your fork and create a branch for your change. Use [SETUP.md](SETUP.md) when you want to run the
pipeline for your own organisation.

## Open a pull request

1. Keep the defaults usable in a fresh checkout. Use fictional entries for examples and fixtures. Keep live organisation data,
   credentials, Terraform plans and state in your private deployment repository or state store.
2. Update the relevant schema, policy, Terraform and runbook together when the configuration model changes. Test the behavior
   with fixtures or a mocked provider.
3. Run the checks below. Open a pull request against upstream `main` and describe the change and how you verified it. Call out
   any change adopters need to make to their existing configuration.

GitHub Actions runs the static checks on fork pull requests. Terraform previews and applies run in repositories configured for
an organisation.

## Run the checks

Install Task, Terraform (see `.terraform-version`), TFLint, OPA, Regal, Conftest, Python 3, `check-jsonschema`, `jq`,
ShellCheck, actionlint and pre-commit. CI pins its tools in
[checks.yml](.github/workflows/checks.yml) and the [actionlint installer](.github/scripts/install-actionlint.sh).

```sh
pre-commit install --install-hooks
task check
```

Run `pre-commit run --all-files` for the hooks alone. The full suite runs without an organisation, cloud account or deployment
credentials. See the [local checks runbook](docs/operations/checks.md#run-checks-locally) for individual checks and the cases the mocks cover.
