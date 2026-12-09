# Checks and what to do when one fails

Three layers judge a change, each at a different point. A failure names the rule; this page says what it means and the fix. Always fix
the file, never the policy, and never add to `legacy.yaml` or `ignores.yaml` to pass ([ignores](ignore-and-exceptions.md)).

| Layer | Judges | When | Where |
| --- | --- | --- | --- |
| Policy | one state of `config/`: each file, and all files together | every pull request, and daily | `policy/`, `scripts/check-config.sh` |
| Change checks | a step: the base branch's `config/` against the pull request's | every pull request | `scripts/check-change.py` |
| Plan gates | the plan of each root | every pull request as a preview (`identity`, `repos`); on `main` before the approval (all three) | `policy/github/plan/<root>/`, over the plan's JSON |

## Run checks locally

Install the [tools for contributors](../../CONTRIBUTING.md#run-the-checks), run `pre-commit install --install-hooks` once per clone and
use `task check` for the full local suite. The commit hooks check YAML, JSON Schema, Markdown, workflows (actionlint, and zizmor for their security; what it ignores and why is in `.github/zizmor.yml`) and Rego formatting. They run the policy
over all of `config/` so a deletion can still surface a broken reference. CI evaluates the proposed config against the pull request's
base policy and runs the change checks against the base config. [Pipeline checks](../design/pipeline.md#what-runs)

The commit hooks see only the files git knows: a new file in `config/` is not checked until it is added. Run `git add -N <file>`
(or `git add`) first, so `pre-commit run --all-files` and `task check` check its shape too.

```sh
pre-commit run --all-files                                # every hook, including actionlint and config policy
scripts/check-config.sh                                   # the policy over config/
git worktree add ../base origin/main                      # the base files
python3 scripts/check-change.py ../base/config config \
  --base-policy-data ../base/policy/data --head-policy-data policy/data   # the change checks, debt-only-shrinks included
opa test policy && conftest verify --policy policy        # the policy tests
scripts/check-fixtures.sh && scripts/check-examples.sh    # the policy over the fixtures and the examples
regal lint policy                                         # the Rego linter
scripts/check-providers.sh                                # only the GitHub provider
for t in scripts/tests/*.sh; do "$t"; done                # the script tests, run as CI runs them (each must be executable)
tests/actions/run.sh                                      # the tests of the actions, with stub aws and az
task github-api                                           # the org plan, and each root applied and read back, against a loopback API
shellcheck -x -S warning scripts/*.sh scripts/tests/*.sh .github/actions/*/*.sh .github/scripts/*.sh
```

For Terraform changes, initialise the affected root locally and run its mocked tests. Set `root` to `identity`, `repos` or `org`.

```sh
root=identity
terraform -chdir="terraform/$root" init -backend=false && terraform -chdir="terraform/$root" test
```

The Terraform mock suites cover all three roots. The loopback API test uses the pinned provider to resolve a repository ID for
the organisation's Actions policy and verifies that the plan fails when GitHub returns a 403 or 404. It runs with fictional
data and a temporary local working directory. Provider installation can require a registry connection. The action tests stub
cloud commands. Live GitHub App permissions, cloud OIDC and environment approvals are verified in a configured deployment.

## Policy rules

A rule that **warns** never blocks. A pull request still passes; a known debt shows as `ignored (known debt)`, and an ignore that matches
nothing as `stale ignore, remove it`. Naming, visibility, exception and settings rules for one repository or team file run per file; their
messages name the field, for example `repository "x": visibility "internal" needs an exception with a reason` ([naming](../design/conventions/naming.md)).
Other per-file rules, each fixed in the file it names (a repository file is also refused with more than six reviewers on one
environment, which GitHub does not accept):

| Message | Do |
| --- | --- |
| `repository "x": secret_scanning is true, so the scan workflow must run: set actions: true` | set `actions: true`, or `secret_scanning: false` |
| `repository "x": dependabot.security_updates needs dependabot.alerts: true` | turn on the alerts, or drop the security updates |
| `ruleset "x": a push ruleset takes no <field>` | remove the branch fields from a `target: push` ruleset |
| `ruleset "x": file_path_restriction needs target push` | set `target: push`, or drop the restriction |
| `ruleset "x": a bypass actor sets exactly one of app, team, or actor_type` | keep one of the three in each bypass entry |
| `ruleset "x": <actor> bypasses a required pull request always; use pull_request mode` *(warns)* | set `bypass_mode: pull_request` |
| `property: a select property needs allowed_values`, `property: the default "x" is not in allowed_values`, `property: a required property needs a default` | complete the property file |

### Files and people

| Rule | Fails when | Fix |
| --- | --- | --- |
| `file-name-is-the-key` | the `login`, `slug` or `name` inside a file is not its file name | rename the file or the field |
| `names-are-unique-without-case` | two files of one kind differ only in case | keep GitHub's spelling |
| `member-is-identified` | a member lacks `email`, `type` or `company` (one problem per field) | fill it in |
| `organisation-owner-is-listed` | `role: admin` and the login is not in `policy/data/owners.yaml` | add it, with the Owner's approval ([Owners](../design/permissions-model/org-owners.md#how-an-owner-is-made)) |
| `member-contractor-has-an-end-date`, `member-end-is-a-date` | a contractor has no `ends`, or it is not a real day | set it ([dates](../design/permissions-model/dates.md)) |
| `member-joins-known-teams` | a member names a team with no file | create the team or correct the slug |
| `identity-id-is-unique` | two member or external files share an `id` | one of them is wrong: look the id up again |
| `identity-has-an-id` *(warns)* | a member or external file has no `id` | `gh api users/<login> --jq .id`, or run sync |
| `member-ends-soon`, `member-has-ended` *(warn)* | `ends` is within 14 days, or past | extend, or [offboard](remove-from-team-and-offboarding.md#offboard-a-member) |

### Teams and repositories

| Rule | Fails when | Fix |
| --- | --- | --- |
| `team-has-members` | no member file names the team (`membership: files` only; a team with `team_sync_groups` is filled by its groups) | add a member, or retire the team |
| `team-lead-is-a-member` | a lead is not a member of the team, or, for a team filled from `team_sync_groups`, has no member file (`membership: files` only) | pick a member |
| `team-sync-needs-team-sync` *(also a Terraform check)* | a team names `team_sync_groups` while `config/org/organization.yaml` does not say `team_sync: true` with `membership: files` | drop the groups, or turn team synchronization on ([members](../design/permissions-model/members.md#team-synchronization)) |
| `synced-team-takes-no-member-files` | a member file names a team that takes its members from `team_sync_groups` | remove the line: the person joins one of the team's groups in the identity provider |
| `idp-group-needs-identity-provider` | a team names an `idp_group` while the member files are the membership | drop the group, or set `membership: identity-provider` ([members](../design/permissions-model/members.md#enterprise-managed-users)) |
| `idp-group-is-known` *(Terraform check)* | with `membership: identity-provider`, a team's `idp_group` is not a group GitHub knows | correct the group name |
| `team-has-a-lead` *(warns)* | a team names no `leads:` | name one ([who confirms](../design/permissions-model/README.md#who-confirms-a-request)) |
| `team-maintainer-is-an-owner` | a team `maintainer` is not an Owner (`role: admin`) | make them `member` |
| `team-owner-is-maintainer` | an Owner (`role: admin`) joins a team as `member`; GitHub stores an Owner as maintainer of every team they join, so the plan would show the role changing every time (`membership: files` only) | make them `maintainer` |
| `repository-grants-known-teams` | a repository grants a team with no file | create the team or correct the slug |
| `repository-has-an-owner-team-it-grants` | the owner team (`team:`) is not in `access:` | grant it |
| `repository-new-is-not-archived` | a file without an `id` (a repository to create) says `archived: true` | create it first; archive it later, in its own pull request |
| `repository-owner-team-can-write` | the owner team of a repository that is not archived is granted less than `push`; GitHub counts a code owner's review only from a team with write access | grant it `push` or more; other teams may stay at `pull` |
| `permission-is-known` | a permission is not `pull`, `triage`, `push`, `maintain`, `admin`, or a file in `config/org/repository-roles/` | correct it |
| `team-admin-needs-an-exception` | a team other than the platform team holds `admin` with no `exception` and `exception_ends` | lower it, or record the reason and date |
| `repository-exception-end-is-a-date` | `exception_ends` is not a real day | correct it |
| `repository-exception-ends-soon`, `repository-exception-has-ended` *(warn)* | the exception ends within 14 days, or has | lower the access or move the date |
| `repository-user-is-known` | a `users:` key is not exactly the name of a member or external file | create the identity file, or use the spelling the message gives |
| `member-has-no-direct-grants` | a member is granted under `users:` | give the access through a team ([access requests](access-request.md)) |
| `environments-are-managed-in-one-place` | a file lists `environments:` and also grants a team `admin` (but the platform team), or a team or user any custom role that can edit environments (an environment permission, or an `admin` base), or a user `admin` | choose one owner of the environments ([repository access](../design/permissions-model/repository-access.md#environments-secrets-and-webhooks)) |
| `environment-reviewers-are-granted` | an environment's reviewer team is not granted on the repository | grant it `pull` |
| `archived-repository-has-no-dependabot` | an archived repository has `dependabot:` lines | remove them in an earlier pull request |
| `repository-internal-needs-an-exception` *(warns)* | an existing repository is `internal` with no `exception` | give the reason, or move it to `private` |
| `secret-protection-is-available` *(warns)* | a new private or internal repository file sets `secret_scanning` or `push_protection` to `true` while `config/org/organization.yaml` does not say `secret_protection: true`; GitHub refuses them there without the licence, so the repository is created without them | set `secret_protection: true` when the organisation has GitHub Secret Protection, or remove the setting |
| `environment-production-has-no-self-review` *(warns)* | an environment whose name has a production word (`production_environments` in `policy/data/naming.yaml`) sets `allow_self_review` | remove it, so a second person approves |

### Externals

| Rule | Fails when | Fix |
| --- | --- | --- |
| `external-has-reason-owner-and-review` | a file has no `reason`, `owner` or `review_due` (one problem per field) | fill it in |
| `external-owner-is-a-member` | the `owner` is not a member (`membership: files` only) | name a member |
| `external-is-not-a-member` | a login has both an external and a member file | keep one |
| `external-is-not-admin` | an external holds `admin`, or a custom role based on it | lower to `push` at most |
| `external-maintain-needs-an-exception` | an external holds more than push with no `exception` in their file: `maintain`, a custom role based on it, or a custom role that adds permissions (environments, for example) | lower it, or give the reason |
| `review-date-is-a-date`, `external-review-is-within-limit`, `limits-are-set` | `review_due` is not a real day, is over 12 months ahead, or `policy/data/limits.yaml` lacks a limit | set an earlier real date |
| `external-has-a-grant` *(warns)* | no repository grants the external | remove the file, or grant the access |
| `external-review-is-due-soon`, `external-review-is-overdue`, `external-owner-has-ended` *(warn)* | the review date is near or past, or the owner's own end has passed | review, then move the date or remove the grants ([dates](../design/permissions-model/dates.md)) |

### The organisation

| Rule | Fails when | Fix |
| --- | --- | --- |
| `org-role-team-is-ignored` | a team that holds an organisation role reaching every repository has no `ignored-teams/` file | add it ([ignore](ignore-and-exceptions.md#add-an-ignored-team)) |
| `all-repo-admin-is-personal` | a team's file names `all_repo_admin` | give the role to each person in their own file ([organisation Owners](../design/permissions-model/org-owners.md)) |
| `ignored-team-is-valid` | an ignored team has no `reason`, a repository grants it, or its team holds no organisation role that reaches every repository | add the reason, or remove the grant; when the role is retired, remove the ignored-teams file in the same pull request |
| `ignored-team-has-owner-and-review` *(warns)* | an ignored team has no owner or review date | add them |
| `ruleset-bypass-team-is-known` | a ruleset's `bypass` names a team with no file | correct the slug |
| `ruleset-bypass-is-not-an-app` | a ruleset lists an App or integration as a bypass actor | remove it: no App bypasses |
| `control-repository-runs-actions` | the repository named by `control_repository` in `limits.yaml` has no file or no `actions: true` | restore it |
| `control-repository-has-required-checks` | the active organisation rulesets on the default branch lack some named App-bound contexts, or permit bypass outside organisation Owners. Warns until `limits.enforce_control_checks` is enabled. | follow [protect the control repository](required-checks.md#protect-the-control-repository) |
| `merge-check-is-not-the-organisations` *(warns)* | a repository and an active organisation ruleset require the same check on an overlapping branch | expected while a check [moves to a group](required-checks.md#move-a-check-to-a-group); once the organisation ruleset is live, remove it from `merge:` |
| `ruleset-selects-a-defined-property` | a ruleset selects by a property with no file in `config/org/properties/`, or by a value the property does not allow | correct the name or value, or define it first ([groups](groups.md)) |
| `ruleset-checks-can-run` | an active ruleset that requires a GitHub Actions check or a required workflow reaches a repository that cannot run Actions: `config/org/actions.yaml` has `enabled_repositories: none`, or `selected` and the file has no `actions: true` (reached by name, by all, or by a property value the file sets or a required property's default; archived repositories and the control repository aside) | turn Actions on in that repository's file in an earlier pull request, or take it out of the ruleset |
| `ruleset-selector-is-org-only` *(warns)* | a ruleset selects by a property that repository admins can change | set `editable_by: org_actors` in the property's file |
| `team-grant-within-role`, `team-environment-writer-is-a-lead` | a grant exceeds a configured team-role ceiling or environment permission | use a team whose role fits the grant |
| `app-exception-has-an-end`, `app-exception-end-is-a-date` | an App exception lacks a valid review date | set `exception_ends` to a real calendar date |
| `app-has-an-owner-team`, `app-has-a-reason`, `app-names-known-repositories`, `app-on-all-repositories-only-reads` | an App record has no owner team or reason, names an unknown repository, or holds write on all repositories | complete the record, or select repositories |

## Change checks

`scripts/check-change.py <base-config> <head-config>` prints one `FAIL <check>: <how to fix it>` line per finding. It exits 0 with none,
1 with findings, 2 when it cannot read its input.

| Check | Fails when | Fix |
| --- | --- | --- |
| `archive-only` | a repository file becomes archived and also changes something else | archive in a pull request that changes nothing else |
| `archived-is-frozen` | a file archived on the base branch changes in any way but dropping `archived` (and, while unarchiving, raising the owner team's grant) | a platform team member or an Owner unarchives it in GitHub first ([undo](archive-a-repository.md#undo)); make other changes in their own pull request ([archive a repository](archive-a-repository.md#remove-a-grant-from-an-archived-repository)) |
| `staged-team-removal` | a deleted team is, on the base branch, a repository's owner team or an environment reviewer | replace it there, merge, then delete the team ([team changes](team-changes.md#remove-a-team)) |
| `definition-before-use` | a property or repository role added in this pull request is used by a repository file in it | define it in its own pull request first |
| `reviewer-team-before-use` | a team added in this pull request is an environment reviewer in it | the repos plan looks the reviewer up in GitHub, and the team exists only after `identity` applies: add the team in its own pull request first |
| `internal-needs-an-exception` | a new repository file is `internal` with no `exception` | use `private`, or give the reason |
| `group-change-alone` | a team's existing identity provider groups (`team_sync_groups` or `idp_group`) change or go, and the pull request changes anything else in `config/` (another field of that team, another team, a member file, an external, a repository, a property, a role, `org/settings.yaml`, `org/organization.yaml`). A team whose groups go returns to the member files: member files that change only by naming it under `teams:` belong to the record | change the groups in GitHub first, then record them in a pull request of their own ([change a team's groups](team-changes.md#change-a-teams-groups)) |
| `org-setting-before-new-repository` | `config/org/settings.yaml` stops enforcing sign-off or starts allowing private forks (a field the file leaves out counts as enforced), and a new repository file (no `id`; for forking, a private or internal one) is added in the same pull request | `repos` applies before `org`, so the new repository would be sent a setting GitHub still enforces and its creation fails halfway: change the setting in its own pull request first, and add the repository after `org` applies |
| `debt-only-shrinks` | an entry is added to `policy/data/ignores.yaml` or `legacy.yaml` | fix the file instead; those lists only shrink |

## Plan gates

Each root's plan job runs that root's policy over the saved plan's JSON (`github.plan.identity`, `github.plan.repos`,
`github.plan.org`; the report is headed `conftest: <root> plan`). A refusal stops that root before its approval, and the roots after it;
a root before it may already have applied. The reviewer is told why.

### identity

| It refuses | Why | Do |
| --- | --- | --- |
| A team's link to identity provider groups changed, replaced or removed while the team stays (`github_team_sync_group_mapping`, `github_emu_group_mapping`): an update to other group ids, a replace, a delete. A link GitHub already holds empty may go; a first link, an update that keeps the groups (a description) and an import pass | the provider makes some of these changes by clearing the team's groups before it sets the new ones, and GitHub removes the team's people before the groups fill it again (under Enterprise Managed Users, from the organisation too); the groups are changed in GitHub first, so a plan that still changes them means the file and GitHub differ | change the groups in GitHub first, then let the file match ([change a team's groups](team-changes.md#change-a-teams-groups)); when they already match, the provider read a cached answer ([limits](known-limitations.md#team-synchronization)): run again later |
| A team replaced (deleted, then created) | the new team has a new id: every grant, environment reviewer and organisation role that names it is lost until `repos` applies, and CODEOWNERS lines naming it stop counting | change it in place, or rename it in GitHub first |
| An Owner's membership removed | removing an Owner is two reviewed steps | make them a member in one pull request, remove them in the next |
| A membership created for someone who is already an active member | the membership exists but is not in state: it needs an import | add the import ([adopt the organisation](adopt-the-organisation.md)) |
| A team imported in the plan while its member list is created | the list is authoritative: created over an unimported list, it replaces the team's members without showing who leaves. A team that was already in state with no list (all its members were pending) gets its list created when the first one accepts; that passes | import the list too ([adopt the organisation](adopt-the-organisation.md)) |

### org

| It refuses | Why | Do |
| --- | --- | --- |
| A ruleset or a repository role replaced | a ruleset is briefly gone and returns with a new id; a role's new id drops it from every team that holds it | change it in place |
| The custom properties, the settings or the Actions policy destroyed | each resets to GitHub's default for the whole organisation | keep the file; change values, not the resource |
| The organisation's base permission set to anything but `none` | every member, present and future, would reach every repository without a reviewed grant | keep `none`; grant a team or a person, or give an organisation role |
| The settings or an Actions policy created | they always exist in GitHub: a create means the import was left out, and the apply would overwrite the live setting unseen. The provider's create of the settings also skips every field the file sets to `false`, so the apply would not converge; an imported resource is updated, which sends them | import it ([adopt the organisation](adopt-the-organisation.md)) |
| A settings update that takes a profile field (`name`, `company`, `email`, `blog`, `location`, `twitter_username`, `description`) from a value to empty | a field `config/org/settings.yaml` leaves out is planned as empty, which would clear the public profile or show the same change on every plan | write the live value into `settings.yaml`; to clear a field on purpose, clear it in GitHub first |

### repos

| It refuses | Why | Do |
| --- | --- | --- |
| A replace (delete, then create) of an environment, collaborators, a property value or a deployment policy | the provider replaces them when a repository's name changes to one that does not resolve to the same id: environment secrets would be deleted and access removed for a while | stop; an Owner renames in GitHub first ([rename a repository](rename-a-repository.md)) |
| Creating a repository that was in state and vanished on refresh | it was deleted or renamed outside, and a re-creation from the template would hide that | find out what happened; restore it ([limits](known-limitations.md#restore-a-deleted-repository)) or release it ([release from state](release-from-state.md)) |
| An archiving plan that changes anything else | the file rule alone cannot see an earlier unapplied commit | split it: archive in its own pull request |
| Any write to an archived repository | GitHub refuses most writes there | drop the change, or have a platform team member or an Owner unarchive it first ([undo](archive-a-repository.md#undo)) |
| Creating a repository whose file has an `id` | it exists but is not in state: it needs an import | add the import ([adopt the organisation](adopt-the-organisation.md)) |
| A repository imported in the plan while its grants are created | the grant list is authoritative: created over an unimported list, it replaces every grant without showing what it removes. A repository already in state whose earlier apply stopped before its grants gets them created; that passes | import the grants too ([adopt the organisation](adopt-the-organisation.md)) |
| A release that deletes one of the environment's branch policies | the team would take over an environment that deploys from any branch | move each branch policy to the released address too ([release from state](release-from-state.md)) |

A repository's `merge:` block requires GitHub Actions to be enabled, unique contexts, and an existing repository when adopting by ID.
The `repos` plan gate also refuses changes to an archived repository's ruleset. Follow the [required checks runbook](required-checks.md)
when changing a context or interpreting a takeover warning.
