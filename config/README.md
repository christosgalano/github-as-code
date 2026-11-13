# config/

The only place data is edited. One YAML file per thing, named after it. The Terraform units under `terraform/` read these
files; nothing here is code.

## One file per thing

A file says what it **joins**, so adding something is adding a file and never editing another one. The file name is the key
(a login, a slug, a repository name) and must equal the one inside the file.

| Path | Declares | Shape |
| --- | --- | --- |
| `members/<login>.yaml` | A person and the teams they are in | [`member`](../schemas/member.schema.json) |
| `teams/<slug>.yaml` | A team (its members come from the member files) | [`team`](../schemas/team.schema.json) |
| `repos/<name>.yaml` | A repository: owner team, visibility, the teams it grants, properties | [`repo`](../schemas/repo.schema.json) |
| `externals/<login>.yaml` | Someone outside the organisation: reason, owner, expiry, repositories | [`external`](../schemas/external.schema.json) |
| `ignored-teams/<slug>.yaml` | A team whose repository grants come from elsewhere (security manager role) | [`ignored-team`](../schemas/ignored-team.schema.json) |
| `org/organization.yaml` | How people join (files or the identity provider), and the organisation settings and Actions, if managed | [`organization`](../schemas/organization.schema.json) |
| `org/properties/<name>.yaml` | An organisation custom property | [`org-property`](../schemas/org-property.schema.json) |
| `org/rulesets/<name>.yaml` | An organisation ruleset | [`org-ruleset`](../schemas/org-ruleset.schema.json) |

To add something, copy its template from [`templates/`](templates/) (or [`org/templates/`](org/templates/) for the organisation
files) into the folder, rename it after the thing, and fill in the fields. No unit reads the templates folders, and each template
starts with the schema line that is right for the file it becomes. Files use the `.yaml` extension: other names are not read.

## The schemas are the reference

Each shape is a JSON Schema in [`schemas/`](../schemas/), with a description on every field. Unknown keys, wrong types and
unknown values fail the check, so a typo such as `team:` for `teams:` is caught. An editor that supports the YAML language
server validates and completes a file as it is typed when the file starts with

```yaml
# yaml-language-server: $schema=../../schemas/member.schema.json
```

(the path is relative to the file). A pre-commit hook checks every file against its schema when it is committed, and yamllint lints
the YAML. The rules that need more than a shape, such as an owner who must be a member or an expiry
that has not passed, are in `policy/` and `docs/design/conventions/naming.md`.

## Adding and changing

By convention automation adds: a new file, or a line appended at the end of a file. People update and remove. Nothing enforces
this in code: a reviewer does, in the pull request. A new repository is created by the pipeline before the access is applied
and is then referenced by name here, so removing a repository file removes its access and never the repository.

The step-by-step flows are in [`docs/operations/`](../docs/operations/README.md).
