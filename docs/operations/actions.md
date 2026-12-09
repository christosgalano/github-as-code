# Actions: which repositories run them, and which actions they may use

Two files decide it:

| What | Where | GitHub API it becomes |
| --- | --- | --- |
| A repository may run Actions | `actions: true` in `config/repos/<name>.yaml` | `PUT /orgs/<org>/actions/permissions/repositories` (the list of repository ids) |
| Which actions any workflow may use, and what the default token may do | `config/org/actions.yaml` | `PUT /orgs/<org>/actions/permissions`, `.../selected-actions` and `.../workflow`, field for field |

`terraform/org` applies both (`github_actions_organization_permissions`, `github_actions_organization_workflow_permissions`).
`config/org/actions.yaml` ships with the baseline policy ([org baseline](../design/permissions-model/org-baseline.md#actions)) and is optional:
without it the organisation's Actions policy is not managed. Compare it with what `scripts/export-org.sh` or
`scripts/sync-from-live.py` write before the first apply. The `org` plan refuses it until at least one repository file says
`actions: true`: add the control repository's file first.
GitHub then enforces them on every run: a job that uses an action the policy does not allow fails at the start, with an
error that names the action as not allowed, and a repository not on the list runs no workflow at all.

What is always allowed: the organisation's own actions and reusable workflows (`acme/*`), GitHub's (`actions/*`, `github/*`, `github_owned_allowed`) and Marketplace
actions from verified creators (`verified_allowed`). Everything else is a line in `patterns_allowed`.

```mermaid
flowchart LR
  PR["Pull request<br/>config/org/actions.yaml"] --> CHK["checks<br/>schema"] --> MERGE["merge"]
  MERGE --> OP["org plan<br/>approval"] --> OA["org apply<br/>approval"] --> GH(("GitHub enforces<br/>on every run"))
```

## Allow a new action

A team wants `example-owner/example-action` in its workflow.

1. **Read it first** (the platform team): the action's code at the version the team will pin, its publisher, and whether its
   Marketplace page shows the verified creator badge. No API says whether a creator is verified.
   - Verified, and listed in the Marketplace: it already runs; nothing to add.
   - From a personal account: do not add it. Offer a maintained action, or copy it into the organisation.
2. **One line** in `config/org/actions.yaml` (the change record's Confirmed by is the platform team's lead;
   [what it says](README.md#every-change-explains-itself)), under `selected_actions.patterns_allowed`, in alphabetical order:

   ```yaml
       - example-owner/example-action@*
   ```

   `@*` allows any ref: the workflow pins the version by commit SHA. An action in a subfolder is
   `owner/repository/path@*`. A whole owner (`owner/*`) is refused by the schema, so each action is read before it runs.
3. The pull request's checks validate the line (`schemas/org-actions.schema.json`). After the merge, `org` plans and waits for
   approval ([review and approve](review-and-approve.md#after-the-merge)): the plan shows the pattern added to `patterns_allowed` and nothing else.
4. Once applied, the team's workflow runs it.

## Stop allowing an action

1. Find who uses it: `gh search code "uses: example-owner/example-action" --owner acme`. Agree a replacement and a date
   with those teams first: from the apply on, their jobs fail.
2. Remove the line from `patterns_allowed`. The `org` plan shows it removed.
3. After the apply, a job that still uses it fails at the start. Undo is the same line added back.

## Let a repository run Actions

`actions: true` in the repository's file (a file copied from `config/templates/repo.yaml` has it). The `org` plan shows the repository's id added
to `enabled_repositories_config`. A repository whose `secret_scanning` property is `true` must run Actions, because the
organisation's secret scan is a required workflow: the policy refuses the file otherwise. Removing the line stops every
workflow in that repository.

## Change the defaults

`sha_pinning_required: true` makes every `uses:` need a full commit SHA. Turn it on only when every workflow in use is pinned, because
each unpinned job fails from the apply on. Turning it off is a step in GitHub ([limits](known-limitations.md#sha-pinning)). It covers the organisation's own actions too, inside a called workflow or composite
action as well, so it stops an organisation workflow that calls its own actions by tag. `workflow:` sets the default `GITHUB_TOKEN` (`read`) and
whether a workflow may approve a pull request (`false`).

## When the file and GitHub disagree

`scripts/sync-from-live.py`, with an Owner's token, reads the same three endpoints and writes `config/org/actions.yaml` in the same
fields, once GitHub runs an allowlist; before that it keeps the file and says so. Each repository's `actions:` comes from
`GET /repos/<org>/<repo>/actions/permissions` ([sync from live](sync-from-live.md)).
