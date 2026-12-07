# Ruleset scope

What must hold before a change merges into a branch, and where each rule is defined. GitHub applies every active organisation and
repository ruleset that targets a branch, and the strictest rule wins: a repository ruleset can add requirements, never loosen
them. It takes an organisation ruleset exclusion to make a repository an exception to that ruleset. So each rule is defined once,
at the widest level it is the same for.

## Where a rule goes

| Where the requirement applies | Where it lives |
| --- | --- |
| All repositories | The [organisation baseline](permissions-model/org-baseline.md#rulesets) |
| A group of repositories | An organisation ruleset that targets a custom property value; each repository sets the value in its file ([groups](#groups)) |
| A single repository | Its repository file's optional `merge:` block for its own CI status checks ([repository CI](#repository-ci)) |
| The repository running this pipeline | An organisation ruleset targeting the repository in `limits.control_repository`. The pipeline's required `checks` job is managed independently of the `repos` root ([control repository](#control-repository)) |

A repository that must be looser than the baseline is an exception: an `exclude` entry in the baseline, with its reason in the file's
comment.

Define a status check once for any given branch. The cross-file policy warns about matching contexts on overlapping organisation and
repository selectors (`merge-check-is-not-the-organisations`), which is expected only while a check [moves](#moving-a-rule-between-levels).
Review effective rules for complex glob combinations and rules configured outside this repository.

## Groups

A group is three parts: a property in `config/org/properties/`, an organisation ruleset that selects one of its values, and that
value in each member repository's file. The baseline ships two: `branch_protection: strict` (`branch-protection-strict.yaml`) and
`secret_scanning: true` (`secret-scan.yaml`). How to join, add, change or retire one: [groups](../operations/groups.md).

- **A single select, one value per repository.** A repository is in at most one group of each property. A value names the whole rule
  a member gets; a repository that needs two rules of one kind gets a value that names both, or a second property.
- **Set by the organisation only** (`editable_by: org_actors`, the default), or a repository admin could take the repository out of
  its group. The policy warns otherwise (`ruleset-selector-is-org-only`).
- **The ruleset names only a property and values that exist** (`ruleset-selects-a-defined-property`): a typo selects nothing, without
  an error.
- **A required property's `default` puts every repository that does not set it into the group**, as GitHub applies it, and the
  policy counts it (GitHub gives only a required property a default).
  A group property has no default unless every repository belongs.
- **A required check must always report.** Every repository in a group whose ruleset requires a GitHub Actions check or a required
  workflow runs Actions (`ruleset-checks-can-run`), and the check's job runs on every pull request to every branch the ruleset covers:
  no `paths` filter, no `if:` that skips it. A check that never reports blocks every merge in every member.
- **Branch patterns name every depth.** `refs/heads/release/**` reaches one level below `release/` (`release/1.2`), not
  `release/stage/1.2`; a group that covers deeper branches also lists `refs/heads/release/**/*`. `~DEFAULT_BRANCH` is each
  repository's own default branch.
- **Bypass** follows the [ruleset bypass](permissions-model/org-owners.md#ruleset-bypass) rules: a team bypasses a ruleset with a pull
  request rule in `pull_request` mode, and only Owners bypass `always`, as the emergency path. Creating release branches stays a ruleset
  of its own, so the people who cut releases can bypass creation without bypassing review and checks on those branches.

## Moving a rule between levels

A rule stays required the whole time it moves. `repos` applies before `org`, so:

- **Add before remove.** Removing a check from `merge:` in the pull request that adds its group would leave it unrequired until `org`
  applies. Add the group first; the policy warns about the overlap but does not refuse it, so the reviewer reads it. Confirm the
  organisation ruleset is live on every branch it covers, then remove the old rule in a second pull request
  ([move a check to a group](../operations/required-checks.md#move-a-check-to-a-group)).
- **Define before use.** A property or value is defined in one pull request and set in a repository's file in the next, and a value
  leaves every file before its definition goes. The change checks refuse a new property used in the pull request that adds it
  (`definition-before-use`); for a new value of an existing property the reviewer holds it.
- **Actions on before joining.** A repository joining a group whose ruleset requires an Actions check turns Actions on in one pull
  request and joins in the next: `repos` sets the property before `org` enables Actions for it.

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

What to do when a ruleset rule fails: [checks](../operations/checks.md#the-organisation).
