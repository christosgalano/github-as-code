# terraform/org/

Organisation-level settings that repositories inherit instead of each carrying their own: the custom properties
(`secret_scanning`, `owner_team`, `branch_protection`), the organisation rulesets, and, when `config/org/organization.yaml`
has the sections, the organisation settings and Actions permissions (`settings.tf`). Data is in
`config/org/properties/<name>.yaml`, `config/org/rulesets/<name>.yaml` and `config/org/organization.yaml`.

The settings and Actions resources cannot be destroyed, because destroying them resets the organisation; `settings.tf` says
how to stop managing one. Import ids: the organisation's numeric id for the settings, its login for the Actions and workflow
permissions (`scripts/gen-imports.sh org` writes them).

The rulesets are the organisation's branch protection: the baseline branch protection (the default branch of every
repository) and the required secret scan (repositories whose `secret_scanning` property is true). One is opt-in:
`branch-protection-strict`, which a repository joins by the `branch_protection` property. Reading a ruleset's conditions and bypass
actors needs organisation administration. A ruleset is adopted with an import, its bypass actors already in the file, because
applying over an existing ruleset replaces them.

A ruleset reaches repositories by `all` (with `exclude`), by `names` (patterns such as `platform-*`), or by a `property` value.
Accounts that may bypass it are named by GitHub App slug (`app:`) or team slug (`team:`) and looked up for their id.

Own state key, `org.tfstate`. It runs as the pipeline App, with a token that asks for organisation administration and
organisation custom properties, and reads repositories and teams (a ruleset's workflow repositories and bypass teams), and plans on `main`, not on a pull request: GitHub has no read level for rulesets, so
its plan needs a token that could write ([pipeline setup](../../docs/operations/pipeline.md)).
