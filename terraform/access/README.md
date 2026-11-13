# terraform/access/

Who is in the organisation and what they can reach: members, teams, repository access, external collaborators, and
repository properties. The data is in `../../config/`. One Terraform root, one state, one GitHub App.

## Checks

| Check | What it covers |
| --- | --- |
| Policy, one file | Names, visibility, required fields (`policy/github/repository`, `team`) |
| Policy, across files | Teams and repositories exist, the owner is granted, externals have a reason, an owner and an unexpired date, no direct grant for a member (`policy/github/access`) |
| Terraform tests | The files become the right resources, adding only adds, a few backstop rules (`tests/`) |

## State

The code declares no backend. The pipeline writes one (`_backend.tf`, S3 or Azure Blob) with the state key `access.tfstate`
([pipeline setup](../../docs/operations/pipeline.md)); the checks run with `init -backend=false`. `.terraform.lock.hcl` is
committed.

## Adopting what already exists

The first apply over an organisation that already has the teams and memberships would fail ("already exists") or remove grants
the files do not list. So adoption is one pull request that adds the files (from `scripts/export-org.sh`, see `SETUP.md`) and an
`imports.tf`, made by:

```sh
scripts/gen-imports.sh access <org> > terraform/access/imports.tf
```

The plan on that pull request should say `will be imported` for what exists and show only the changes meant. `imports.tf` is
removed in the next pull request. `scripts/gen-imports.sh org` does the same for `terraform/org`; it needs organisation admin to
list the rulesets, and the live bypass actors go into the ruleset file first, because applying over a live ruleset clears them.

The model has no direct grants for members, so the plan lists each direct user grant of a repository as a removal (`-`). Move the
person to a team, or list them as an external collaborator, before the first apply. The exporter's report lists them.

With `membership: identity-provider` (Enterprise Managed Users) the unit manages no membership or team members; a team with an
`idp_group` is mapped to that group ([members](../../docs/design/permissions-model/members.md)), and the imports skip members.

## Security manager teams

A team that holds the security manager role reaches every repository without a grant, and the collaborators resource would
otherwise remove it. Each one gets a `config/ignored-teams/<slug>.yaml` with a reason. No repository file grants it; its members
can still be managed with a file in `teams/`. The exporter writes these files for the teams that hold an organisation role and
for enterprise teams (`ent:` slugs), which the organisation cannot manage.
