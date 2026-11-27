# Ruleset scope

GitHub applies every active organisation and repository ruleset that targets a branch. A repository ruleset can add requirements. It
takes an organisation ruleset exclusion to make a repository an exception to that ruleset.

| Where the requirement applies | Where it lives |
| --- | --- |
| All repositories | The [organisation baseline](permissions-model/org-baseline.md#rulesets) |
| A group of repositories | An organisation ruleset targeting a custom property. Set that property in each repository file. |
| A single repository | Its repository file's optional `merge:` block for its own CI status checks. |
| The repository running this pipeline | An organisation ruleset targeting the repository in `limits.control_repository`. The pipeline's required `checks` job is managed independently of the `repos` root. |

Define a status check once for any given branch. The cross-file policy catches matching contexts on overlapping organisation and
repository selectors. Review effective rules for complex glob combinations and rules configured outside this repository.

## Repository CI

`repos` creates one branch ruleset named `<repository>: required checks` for each `merge:` block. Each check names its reporting App.
The template supports GitHub Actions using its integration ID. The default scope is the default branch, with optional strict
up-to-date enforcement. Branch creation can proceed while checks are pending. Organisation Owners can bypass through a pull request
to recover broken CI.

Existing ruleset and classic branch protection settings continue to apply. A `merge.ruleset_id` imports an existing repository
ruleset into the `repos` root. The plan warns if the import drops rules, contexts, or branch patterns, or relaxes strict mode. The
preview App cannot read the old bypass actors. An Owner compares the live bypass actors when reviewing an import.
[Configure and adopt required checks](../operations/required-checks.md).

## Control repository

An active organisation ruleset on the default branch can supply the contexts in `limits.control_checks`. Each check must name
its reporting App. Bypass actors are limited to organisation Owners. During adoption, missing protection generates a warning. Set
`limits.enforce_control_checks: true` once the ruleset is represented in configuration.
[Protect the control repository](../operations/required-checks.md#protect-the-control-repository).
