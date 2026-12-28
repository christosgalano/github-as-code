# Contributing

Fork the repository, clone your fork and create a branch for your change. Use [SETUP.md](SETUP.md) when you want to run the
pipeline for your own organisation. Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Report a bug or ask

Open an issue with the bug, feature or question form. Running the template in an organisation? The field report form says
what held and what did not; reports from Enterprise Managed Users and SAML team sync organisations are most wanted, as those
modes have run only against a simulated GitHub. Use made-up organisation data, and leave out tokens, member lists, state
and plans. A security problem goes to private vulnerability reporting ([SECURITY.md](SECURITY.md)), never an issue.

## Open a pull request

1. Keep the defaults usable in a fresh checkout. Use fictional entries for examples and fixtures. Keep live organisation data,
   credentials, Terraform plans and state in your private deployment repository or state store.
2. Update the relevant schema, policy, Terraform and runbook together when the configuration model changes. Test the behavior
   with fixtures or a mocked provider. Add a line under **Unreleased** in [CHANGELOG.md](CHANGELOG.md), and under **Upgrade**
   when adopters must change their configuration.
3. Run the checks below. Open a pull request against upstream `main` and describe the change and how you verified it. Call out
   any change adopters need to make to their existing configuration.
4. Keep commits atomic, with the subject style in [AGENTS.md](AGENTS.md#rules). That file has the repository's rules and routing
   for people and coding agents alike; `CLAUDE.md` imports it.

GitHub Actions runs the static checks on fork pull requests. Terraform previews and applies run in repositories configured for
an organisation.

## Run the checks

Install Task, Terraform (see `.terraform-version`), TFLint, OPA, Regal, Conftest, Python 3, `check-jsonschema`, `jq`,
ShellCheck, actionlint and pre-commit. CI pins its tools in
[checks.yml](.github/workflows/checks.yml) and the [actionlint installer](.github/scripts/install-actionlint.sh); a newer
linter can report what CI does not.

```sh
pre-commit install --install-hooks
task check
```

Run `pre-commit run --all-files` for the hooks alone. The full suite runs without an organisation, cloud account or deployment
credentials. See the [local checks runbook](docs/operations/checks.md#run-checks-locally) for individual checks and the cases the mocks cover.
