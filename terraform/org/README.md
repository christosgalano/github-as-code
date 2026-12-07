# terraform/org/

Organisation-level settings that repositories inherit instead of each carrying their own: the custom properties, the organisation
rulesets, the custom repository roles, the Actions policy and the organisation's own settings. The last root to apply
([roots](../../docs/design/roots.md)). Data is in `config/org/properties/<name>.yaml`, `config/org/rulesets/<name>.yaml`,
`config/org/repository-roles/<name>.yaml`, `config/org/actions.yaml` and `config/org/settings.yaml`.

What each setting is and why: the [organisation baseline](../../docs/design/permissions-model/org-baseline.md#as-code) (settings, Actions
policy) and [Actions](../../docs/operations/actions.md) (how to allow or stop one). The rest here is what the code does.

## Rulesets

A ruleset reaches repositories by `all` (with `exclude`), by `names` (patterns such as `acme-*`, `protected` to survive a rename), or by
a `property` value. A `branch` or `tag` ruleset names refs in `branches` and `branches_exclude`; a `push` ruleset names none and is the
only kind that takes `file_path_restriction`. Accounts that may bypass it are named by team slug (`team:`) and looked up for their id; an
App is never one ([Owners](../../docs/design/permissions-model/org-owners.md#ruleset-bypass)).

Reading a ruleset's conditions and bypass actors needs organisation administration, so `org` plans on `main` behind an approval
([pipeline](../../docs/design/pipeline.md#one-run)). A ruleset is adopted with an import, its bypass actors already in the file, because
applying over an existing ruleset replaces them ([adopt the organisation](../../docs/operations/adopt-the-organisation.md)).

## What `prevent_destroy` guards

`config/org/settings.yaml` is optional: without it the settings are not managed. With it, every field is set, because a field left out
falls back to the provider's default rather than to what GitHub has: the schema requires `billing_email`, the default permission and every
on/off setting. The settings, the custom properties and the Actions policy have `prevent_destroy`: deleting their file would reset the
organisation to GitHub's defaults, or delete a property and every repository's value of it. To stop managing one, remove it from state
with a `removed` block (`lifecycle { destroy = false }`) in the same pull request. Property defaults are set at creation and ignore
later changes because of a provider read issue. See [property default](../../docs/operations/known-limitations.md#property-default)
when updating one. The settings ignore `billing_email` once in state, because GitHub does not return it to an App
([billing email](../../docs/operations/known-limitations.md#billing-email)), and the org plan gate refuses an update that would empty a
profile field such as `description` ([checks](../../docs/operations/checks.md#org)).

## Order with the other roots

`org` needs a new repository's id, so it applies after `repos`. A custom repository role or property that a repository file uses must
exist first: define it in its own pull request, applied before any repository grants or sets it (`definition-before-use`); removing one is
the other way round, the uses first, then the definition.

`config/org/actions.yaml` is optional: without it Actions are not managed. With `enabled_repositories: selected`, Actions run on the
repositories whose own file says `actions: true`, and nowhere else; a plan with none fails (`actions-run-somewhere`), because it would
switch Actions off everywhere.

State file `org.tfstate` ([state and saved plans](../../docs/operations/state.md)), declared by the pipeline and not by the code (tests and
checks run with `terraform init -backend=false`), and the `org-plan` and `org-apply` environments. It runs as the elevated App ([its token](../../docs/design/permissions-model/apps-and-tokens.md#what-each-jobs-token-asks-for)).
