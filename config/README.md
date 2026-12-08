# config/

The only place data is edited. One YAML file per thing, named after it. The Terraform roots under `terraform/` read these
files; nothing here is code.

## One file per thing

A file says what it **joins**, so adding something is adding a file and never editing another one. The file name is the key
(a login, a slug, a repository name) and must equal the one inside the file.

| Path | Declares | Shape |
| --- | --- | --- |
| `members/<login>.yaml` | A person (with their GitHub `id`), the teams they are in, and any organisation role they hold by name. No repository: grants are in the repository file | [`member`](../schemas/member.schema.json) |
| `teams/<slug>.yaml` | A team and the organisation roles it holds (its members come from the member files, or from its `team_sync_groups` with team synchronization) | [`team`](../schemas/team.schema.json) |
| `repos/<name>.yaml` | A repository: its `id` once bound, `archived`, owner team, visibility, every explicit grant (`access:` for teams, `users:` for people), properties, environments, whether it runs Actions, Dependabot alerts and security updates | [`repo`](../schemas/repo.schema.json) |
| `externals/<login>.yaml` | Someone outside the organisation: `id`, reason, owner, `review_due`. The repositories they reach are the `users:` of the repository files | [`external`](../schemas/external.schema.json) |
| `apps/<slug>.yaml` | A GitHub App an Owner installed: owner team, reason, repositories, permissions. A record only: an Owner installs the App in GitHub, and no Terraform unit reads the file | [`app`](../schemas/app.schema.json) |
| `ignored-teams/<slug>.yaml` | A team whose repository grants come from elsewhere (security manager role): reason, owner and a review date | [`ignored-team`](../schemas/ignored-team.schema.json) |
| `org/organization.yaml` | How people join: `membership: files` (member files) or `identity-provider` (Enterprise Managed Users; a team then names an `idp_group`); `team_sync`, whether a team can take its members from identity provider groups (team synchronization, with `files`); and `secret_protection`, whether the organisation has GitHub Secret Protection for private repositories | [`organization`](../schemas/organization.schema.json) |
| `org/properties/<name>.yaml` | An organisation custom property | [`org-property`](../schemas/org-property.schema.json) |
| `org/rulesets/<name>.yaml` | An organisation ruleset; the baseline ships `branch-protection`, `branch-protection-strict` (opt-in), `secret-scan`, `release-tags` and `signed-commits` ([org baseline](../docs/design/permissions-model/org-baseline.md#rulesets)) | [`org-ruleset`](../schemas/org-ruleset.schema.json) |
| `org/repository-roles/<name>.yaml` | A custom repository role, granted in a repository's file like a permission (none ships; needs GitHub Enterprise Cloud) | [`org-repository-role`](../schemas/org-repository-role.schema.json) |
| `org/actions.yaml` | The Actions policy in the GitHub API's fields: which actions workflows may use and the default token; the repositories that run Actions say `actions: true` in their own file. Ships with GitHub's and verified creators' actions, SHA pinning, a read-only token and no pull request approval by workflows; the `org` plan refuses it until a repository file says `actions: true` (optional: absent, Actions are not managed) | [`org-actions`](../schemas/org-actions.schema.json) |
| `org/settings.yaml` | The organisation's settings, every one the provider can set. Ships with the defaults of the [org baseline](../docs/design/permissions-model/org-baseline.md#settings); replace the `billing_email` placeholder before the first apply (optional: absent, they are not managed) | [`org-settings`](../schemas/org-settings.schema.json) |
| `template-repository.yaml` | The template repository new repositories are created from (optional: without it a new repository starts empty and no pull request adds its CODEOWNERS) | [`template-repository`](../schemas/template-repository.schema.json) |

To add something, copy its template from [`templates/`](templates/) (or [`org/templates/`](org/templates/) for the organisation
files) into the folder, rename it after the thing, and fill in the fields. `org/settings.yaml` and `org/actions.yaml` ship in place;
`template-repository.yaml` is a single optional file: copy its starting file from `templates/template-repository.yaml` to the place in
the table. All three can be written from the live organisation with `scripts/export-org.sh`. No root reads the templates folders, and each template
starts with the schema line that is right for the file it becomes. Files use the `.yaml` extension: other names are not read.

## The schemas are the reference

Each shape is a JSON Schema in [`schemas/`](../schemas/), with a description on every field. Unknown keys, wrong types and
unknown values fail the check, so a typo such as `team:` for `teams:` is caught. An editor that supports the YAML language
server validates and completes a file as it is typed when the file starts with

```yaml
# yaml-language-server: $schema=../../schemas/member.schema.json
```

(the path is relative to the file). A pre-commit hook checks every file against its schema when it is committed, and yamllint lints
the YAML. The rules that need more than a shape, such as an owner who must be a member or a member
that says who they are, are in `policy/` and `docs/design/conventions/naming.md`.

## Adding and changing

By convention automation adds: a new file, or a line appended at the end of a file. People update and remove. Nothing enforces
this in code: a reviewer does, in the pull request. The one exception is
[`scripts/sync-from-live.py`](../scripts/sync-from-live.py), which a person runs to write back what was changed in GitHub's pages
([how](../docs/operations/sync-from-live.md)) and to fill the `id` of each file.

- **Ids.** A member or external file's `id` is GitHub's user id; a repository file's `id` is its repository id. A plan fails when a name
  resolves to another id, so a released login or name never inherits access ([roots](../docs/design/roots.md#identity)).
- **Grants** are in the repository file only. A member's direct grant under `users:` is there because it exists in GitHub; the model gives
  access through teams, and the policy lists it as debt.
- **Dates** are `review_due`, `ends` and `exception_ends`; none removes anything ([dates](../docs/design/permissions-model/dates.md)).
- A new repository is created by the pipeline and bound to its `id` by the next sync. Removing a repository file never deletes the
  repository ([lifecycle](../docs/design/lifecycles/repository.md)).

The step-by-step flows are in [`docs/operations/`](../docs/operations/README.md).

A repository's optional `merge:` block describes its required CI checks. Use an organisation ruleset for shared policy, and an App
record's `exception_ends` for its owning team's review date. [Required checks](../docs/operations/required-checks.md) ·
[Review dates](../docs/design/permissions-model/dates.md).
