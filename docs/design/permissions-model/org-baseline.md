# Organisation baseline

What every member gets from being in the organisation, before any team or repository grant: nothing but the ability to be
granted something. Members cannot change the shape of the organisation on their own; the pipeline does that from reviewed files.

## Settings

| Setting | Value | Why |
| --- | --- | --- |
| Base repository permission | `none` | Access comes from a repository's file only |
| Members can create repositories | Off, for public, private and internal | Repositories are created by the pipeline from a file ([roots](../roots.md#repositories)) |
| Members can delete or transfer repositories | Off | Only Owners; deleting a file never deletes a repository |
| Members can change repository visibility | Off | Set at creation from the repository file; a later change is an Owner's, then a sync ([repository lifecycle](../lifecycles/repository.md#rules)) |
| Repository admins can invite outside collaborators | Off | Externals come from `config/externals/` only; the pipeline App still adds them |
| Members can create teams | Off | A team is a reviewed file with a naming check ([naming](../conventions/naming.md)) |
| Forking of private repositories | Off | A fork leaves the organisation's controls |
| Members can create Pages | Off | A site published from a repository is a decision of the platform team |
| Two-factor authentication | Required, secure methods only | Every account is a path into the code and its history |
| SAML SSO | On, through the enterprise's identity provider | Ties a login to a company identity and ends the session when the identity ends ([members](members.md)) |
| IP allow list | On | Limits where the API and Git can be reached from. The pipeline runs on a runner with a fixed egress IP, which it admits |
| Web commit sign-off | Required | Every commit made in the browser carries its author's sign-off |
| Security features for new repositories | Dependabot alerts and security updates, the dependency graph, secret scanning and push protection: on (secret scanning on a private or internal repository only with Secret Protection) | A repository is protected from its first commit, whatever its file says ([Secret scanning](#secret-scanning), [Dependabot](#dependabot)) |

## Visibility

A new repository is `private`. `internal` (every member of the enterprise can read it) and `public` are exceptions with a reason
in the repository's file. A new file with either and no `exception` is refused (`public` by the policy, `internal` by the change check
`internal-needs-an-exception`); a repository that is `internal` already only warns (`repository-internal-needs-an-exception`), until its owner
team gives a reason or moves it to `private`. Broad read is a team such as
`engineering-readonly` with `pull` on a listed set of repositories, never the base permission, so sensitive repositories and
contractors stay out.

## Actions

| Setting | Value | Why |
| --- | --- | --- |
| Actions can create and approve pull requests | Off | Otherwise a job with `pull-requests: write` approves its own change |
| Default `GITHUB_TOKEN` | Read-only | A workflow asks for write per job |
| Which repositories run Actions | Those whose file says `actions: true`; the control repository's file is the first | A repository that builds nothing runs nothing. The `org` plan refuses a policy that selects repositories while no file says it |
| Which actions may run | The organisation's own, all of GitHub's, Marketplace actions from verified creators, and the actions in `patterns_allowed` of `config/org/actions.yaml` | A third-party action runs with the job's token and secrets |
| SHA pinning | Required | A tag can be moved to new code; a commit SHA cannot |
| Organisation Actions secrets, variables and runners | Managed by the platform team | The `ci_cd_admin` role is held by no team but the platform team, if by any ([Owners](org-owners.md)) |

`config/org/actions.yaml` holds the policy in the GitHub API's own fields. An action from outside the organisation is one line,
`owner/repository@*`, after the platform team has read its code and its publisher. A verified creator's Marketplace action runs
without a line, but one in use is listed anyway: an action outside the Marketplace or a publisher that loses the badge would
otherwise stop. No API says whether a creator is verified; the Marketplace page shows the badge. A personal account's action is not
added: it is replaced by a maintained one or copied into the organisation. Each action is allowed at any ref: the workflow pins a
third-party action by its commit SHA. Steps: [Actions](../../operations/actions.md).

## Secret scanning

Two layers. GitHub's secret scanning and push protection are on for every new repository GitHub offers them to (the settings a
new repository is created with): a secret is refused at the push, before it reaches a branch. GitHub offers them free on a public
repository, and on a private or internal one only with GitHub Secret Protection (or Advanced Security). `secret_protection: true` in
`config/org/organization.yaml` says the organisation has it; without it, a new private or internal repository is created without
them, because GitHub refuses the request, and the policy warns when a new file asks for them
(`secret-protection-is-available`). The `repos` root sends them only when it creates a repository, so a repository adopted
without them, or with one turned off since, is a finding of the hygiene report
([secret scanning and push protection](../../operations/daily-check.md#the-sections)). The organisation's own scan (a workflow in a repository it chooses, for example
gitleaks or trufflehog) is a required workflow of the `secret-scan` ruleset, on every repository whose `secret_scanning` property is
`true`; the ruleset ships with the workflow commented out until that repository exists.

The property stays: a ruleset can select repositories by name or property, not by whether they run Actions, and a required
workflow on a repository without Actions blocks every pull request. So `secret_scanning` is `true` exactly where Actions run: the
policy refuses it without `actions: true`, and a new repository with Actions must set it. Only organisation actors change
the property, so no repository admin switches the scan off.

## Dependabot

| Setting | Target | Why |
| --- | --- | --- |
| Dependabot alerts | On for every repository | Free, and it is the list of known vulnerable dependencies |
| Dependabot security updates | On for every repository managed as code | A fix arrives as a pull request the owner team reads |
| Version updates | A `.github/dependabot.yml` for `github-actions` in every repository with Actions, with a cooldown of at least 3 days and one grouped pull request | A SHA pin that nobody updates is a pin that falls behind; a cooldown lets a bad release be pulled before it is proposed |
| Dependabot's access to internal repositories | Only to the repositories that hold shared actions, granted by an Owner | It cannot update shared actions otherwise ([Dependabot](../../operations/dependabot.md)) |

Alerts and security updates are set per repository in `config/repos/<name>.yaml` and managed by `repos`
(`github_repository_vulnerability_alerts`, `github_repository_dependabot_security_updates`): one resource per repository, so the
plan shows each change. An organisation code security configuration would cover all repositories at once, but the provider
cannot manage it and the existing ones also switch on licensed features. The organisation's `*_for_new_repositories` fields are
on in `settings.yaml` for new repositories, but the per-repository resources are what is managed. A repository's `dependabot.yml` is its owner team's file; new repositories get one
from the template repository, when there is one (`config/template-repository.yaml`). Access to private and internal
repositories has no Terraform resource, so an Owner sets it by hand. Fields: [Dependabot](../../operations/dependabot.md).

## Rulesets

Organisation rulesets in `config/org/rulesets/` apply to every repository (or to those a property selects). Only Owners bypass them,
as the emergency path; no App does.

| Ruleset | Does | Applies to |
| --- | --- | --- |
| `branch-protection` | No deletion, no force push, and a pull request with one approval from a code owner | the default branch of every repository |
| `branch-protection-strict` | Two approvals, the last pusher cannot approve, conversations resolved | repositories with `branch_protection: strict` (opt-in) |
| `secret-scan` | The required secret scan workflow, no deletion, no force push | repositories with `secret_scanning: true` |
| `release-tags` | A `v*` tag can be created but never moved or deleted | every repository |
| `signed-commits` | Signed commits | the default branch of every repository; it starts in `evaluate`, and becomes `active` once the ruleset insights show no push it would have blocked |

A ruleset is loosened by a pull request that edits its file: `enforcement: evaluate` shows what it would block without blocking it, and
a repository leaves a property-selected ruleset by its property.

## As code

`org` manages these settings through `github_organization_settings`, from `config/org/settings.yaml`, next to the rulesets and
properties. The Actions policy is `config/org/actions.yaml` (`github_actions_organization_permissions`,
`github_actions_organization_workflow_permissions`). Both ship with the defaults above, and each is optional: one that is absent is not
managed. The custom repository roles are `config/org/repository-roles/`, none shipped (`github_organization_repository_role`; they need
GitHub Enterprise Cloud), with a starting file in `config/org/templates/`. A present settings file writes every field the resource
knows, so the first apply sets the organisation to what the file says: before it, set `billing_email` (a placeholder ships) and compare
the rest with the live values that `scripts/export-org.sh` or `scripts/sync-from-live.py` write. After that a setting changes only by a
pull request whose plan shows that one field, and loosening a default is that same edit.
The resource has no field for visibility changes, inviting outside collaborators, deleting or transferring repositories, creating
teams, two-factor authentication, SAML or the IP allow list: an Owner sets those in GitHub's pages.

On Enterprise Managed Users the identity provider owns accounts and team membership: `membership: identity-provider` in
`config/org/organization.yaml` hands both over ([members](members.md)).
