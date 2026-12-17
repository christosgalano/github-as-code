# Apps, tokens and deploy keys

Everything that reaches the organisation without being a person: the Apps this repository runs as, the Apps other tools install,
personal access tokens, OAuth Apps and deploy keys. Each is a path to code that no team grant shows, so each has an owner, a reason
and the least scope that works. How to set up and rotate the Apps: [pipeline setup](../../operations/pipeline.md).

## The pipeline Apps

This repository changes the organisation through `.github/workflows/terraform.yml` ([pipeline](../pipeline.md)) and two GitHub Apps
(named for example `acme-github-as-code` and `acme-github-as-code-read`):

- **The elevated App** applies `config/`. It is elevated on purpose: it creates repositories, sets every repository's access, and
  manages membership, teams, organisation roles, environments, organisation properties, rulesets, custom repository roles, the
  Actions policy and settings. Only jobs on `main`, after an approval, reach its key.
- **The read-only App** plans. It can only read, so a pull request, which runs the Terraform it changes, reaches nothing that writes.

```mermaid
flowchart LR
  PR["Pull request"] --> PLAN["Plan jobs<br/>env identity-plan, repos-plan"]
  MAIN["Merge to main"] --> APPLY["Apply jobs<br/>env &lt;root&gt;-apply, org-plan<br/>a platform team approval"]
  PLAN -->|"plan identity"| RKEY[("read-only App key<br/>secret of the plan environments")]
  APPLY -->|"apply identity"| KEY[("elevated App key<br/>secret of the apply environments")]
  RKEY & KEY --> TOK["Installation token<br/>asks only for the job's permissions<br/>revoked when the job ends"]
  TOK --> GH(("Organisation"))
```

### What it may do

The elevated App's permissions as its settings page names them, the key the installation shows them under
(`gh api orgs/<org>/installations --jq '.installations[] | select(.app_slug=="<app>") | .permissions'`), and the roots that use each.
The levels follow GitHub's
[permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps).

| Permission (settings page) | Level | Key | Used by | For |
| --- | --- | --- | --- | --- |
| Repository permissions: Administration | Read and write | `administration` | `repos` | create a repository from the template; its settings, topics, default branch and vulnerability alerts; team and collaborator grants and invitations; environments, their reviewers and deployment branches |
| Repository permissions: Contents | Read and write | `contents` | `repos` | read the template; the owner branch and its CODEOWNERS commit (only when the organisation has a template repository) |
| Repository permissions: Pull requests | Read and write | `pull_requests` | `repos`, `org` (its apply) | the owner pull request; the `org` apply closes and reopens it once the new repository may run Actions, so its required workflows start |
| Repository permissions: Actions | Read-only | `actions` | `repos` | read an environment, its deployment branch policies and its protection rules (writing them needs Administration) |
| Repository permissions: Custom properties | Read and write | `repository_custom_properties` | `repos` | a repository's property values |
| Repository permissions: Pages | Read-only | `pages` | `repos`, `org` | the provider reads the Pages settings of a repository it looks up whenever the repository has Pages on, so the plan and the refresh fail without it; nothing sets Pages |
| Repository permissions: Metadata | Read-only | `metadata` | all | mandatory; repositories, collaborators and topics |
| Organization permissions: Members | Read and write | `members` | `identity` (write), `repos` and `org` (read) | membership and the Owner role, teams and team members; with `membership: identity-provider`, listing the identity provider's groups and reading or setting a team's link to one, and with `team_sync: true`, reading or setting a team's synchronized groups, which GitHub allows only with write; GitHub requires it, with repository Administration, to add, change or remove a team's grant on a repository; `org` looks up the teams a ruleset lets bypass |
| Organization permissions: Administration | Read and write | `organization_administration` | `org` | rulesets, organisation settings, and which repositories run Actions and which actions they may use. GitHub has no read level for organisation rulesets: listing them needs write |
| Organization permissions: Custom properties | Admin | `organization_custom_properties` | `org` (admin), `repos` (write) | define the organisation's custom properties; set a repository's value of a property only the organisation may set (`editable_by: org_actors`), which GitHub refuses a repository-level token (`422 Actor doesn't have permissions to edit properties`) |
| Organization permissions: Custom repository roles | Read and write | `organization_custom_roles` | `org` | define the custom repository roles |
| Organization permissions: Custom organization roles | Read-only | `organization_custom_org_roles` | `identity` | look up an organisation role's id by name; giving a role to a team or a person uses Members |

Every other permission is "No access". The App is installed on all repositories, because it sets access on every repository and
must reach a new one at once. It holds no Secrets, Variables, Workflows, Environments, Webhooks or self-hosted runners: an
environment and its protection rules need Administration, and its secrets and variables would need Environments, so the App never
reads or sets one. Without Workflows it cannot write under `.github/workflows/`, so a template repository holds none. A permission is
added by a pull request to this table, naming the root that needs it and the job's `github-app-token` permission input.

The read-only App holds Repository Actions, Administration, Custom properties, Metadata and Pages, and Organization Members and
Custom organization roles, all Read-only, and nothing else.

### What each job's token asks for

Each job's token is made by the `github-app-token` action (`.github/actions/github-app-token`), which narrows it with the
permission inputs of `actions/create-github-app-token`. Metadata read is always included. With no permission input the token holds
what the App holds, so a plan, which uses the read-only App, asks for none.

| Job | App | Environment | Token permissions |
| --- | --- | --- | --- |
| plan of `identity` (with member files) and `repos` | read-only | `identity-plan`, `repos-plan` (pull requests and `main`) | everything the read-only App holds |
| `identity` plan with `membership: identity-provider` or `team_sync: true` | elevated | `identity-apply` (`main` only) | `members: write`, `organization_custom_org_roles: read` |
| `identity` apply | elevated | `identity-apply` | `members: write`, `organization_custom_org_roles: read` |
| `repos` apply | elevated | `repos-apply` | `administration: write`, `contents: write`, `pull_requests: write`, `actions: read`, `members: read`, `pages: read`, `repository_custom_properties: write`, `organization_custom_properties: write` |
| `org` plan, then apply | elevated | `org-plan`, then `org-apply` | `organization_administration: write`, `organization_custom_properties: admin`, `organization_custom_roles: write`, `actions: read`, `members: read`, `pages: read`; the apply also `pull_requests: write`, to reopen a new repository's owner pull request |

The `org` plan and apply request repository Actions read so their tokens can look up repository IDs for Actions selection and required
workflow sources, and Pages read because that lookup reads a repository's Pages settings when it has Pages on.
`scripts/check-app-permissions.py` compares each job's tokens with the calls the job makes, as CI runs it. The `repos` apply's
organisation custom properties write sets values only; defining a property needs admin, which only `org` asks for. The `org` apply's pull requests write closes and reopens a new repository's owner pull request, so its required
workflows start ([pipeline](../pipeline.md#what-runs)).

The `org` plan is not read-only, because reading rulesets needs organisation administration write, so it runs on `main` only, after
an approval ([pipeline](../pipeline.md#one-run)). With `membership: identity-provider` or `team_sync: true` the `identity` plan is not either: reading the
identity provider's groups or a team's link to them needs Members write, so it runs the same way, in `identity-apply`. The environments and who approves
them are there too.

### What the permissions also allow

A token with every permission above can do more than the roots do, which is why the key is guarded as below:

- **Administration** on all repositories: delete, archive, rename or transfer any repository, change its visibility, turn off
  secret scanning and push protection, add a deploy key or an `admin` collaborator.
- **Members**: invite anyone, make anyone an Owner, remove any member, change any team, give anyone an organisation role.
- **Organisation administration**: change or delete any ruleset (branch protection, the secret scan), change the organisation's
  settings, allow any action to run.
- **Actions read** on all repositories: read every repository's workflow runs, logs and artifacts, which the read-only App's token on
  a pull request can do too. A secret in a log is masked, an artifact is not, so a workflow never puts a secret in one.
- **Custom repository roles**: add a permission to a role, and so to every team that holds it.
- **Organisation custom properties**: delete a property that a ruleset targets; with write, as the `repos` apply asks for, set any
  repository's value of any property, and so move a repository into or out of a ruleset that selects by property.
- **Contents and pull requests**: push to any branch no ruleset protects, and open pull requests anywhere. A protected branch still
  needs a reviewed pull request, because the App bypasses no ruleset.

Every Owner can also generate a key for an App in its settings, so few Owners ([organisation Owners](org-owners.md)) is part of its
protection.

### What keeps it in check

- **No bypass.** It is a bypass actor on no ruleset, and the policy denies any ruleset that lists an App. A new repository comes from
  the template, and the owner team's CODEOWNERS arrives as a pull request that a person from that team merges.
- **Nothing destroys a repository.** Administration write could delete one, but no root does: `repos` sets `prevent_destroy`, so
  removing a file stops the plan. Deleting one is an Owner's act in GitHub's pages.
- **Each job asks for less than the App holds.** A plan uses the read-only App (except the `org` plan, and the `identity` plan
  with `membership: identity-provider` or `team_sync: true`, which run on `main` after an approval) and each apply asks only for its root's permissions
  ([table above](#what-each-jobs-token-asks-for)). The token is revoked when the job ends.
- **Code under review cannot reach the elevated key.** Each key is a secret of the environments that use it, and each environment has
  its own cloud identity. The plan identity trusts this repository's workflow in the `identity-plan` and `repos-plan` environments,
  and the read-only App's key is the only secret there. The apply identity trusts the same workflow on `main` only, in the `-apply`
  and `org-plan` environments, which wait for a platform team approval ([pipeline](../pipeline.md#one-run)). A pull request can
  change any file, the workflows included, so everything it can reach is treated as readable by its author.
- **A plan can only read.** A pull request's plan runs that pull request's Terraform, and the pull request can change the workflow
  too, so no check in it binds the code under review; the read-only key does. A check before `init` that refuses any provider but
  `integrations/github` (`external`, `http`, `local` and `null` run programs or call out) catches a mistake, not an attacker.
- **A re-run cannot restore older intent.** Each apply first checks that no newer run has replaced it, before it signs in
  ([pipeline](../pipeline.md#the-saved-plan)).
- **An author cannot approve their own change.** Before it signs in, each job that waited for an approval refuses one by anyone who
  took part in a change it deploys ([pipeline](../pipeline.md#the-saved-plan)).
- **Admins of this repository are the platform team only**, because an admin can change an environment's protection. The audit log
  records every change to an environment.
- **It can run on a runner with a fixed egress IP** (the `RUNNER` variable), when the organisation has an IP allow list.
- **Only Owners manage it.** Each App is owned by the organisation, private (installable here only), with no webhook and no user
  authorisation, so it never acts as a person. No App manager role is granted.
- **Its actions are visible.** Everything it does is in the organisation audit log as `<app>[bot]`, and a plan of `main` shows any
  change that no apply made.

### Their keys

One key per App is active, rotated once a year and at once when it may have been exposed: an Owner generates a second key, puts it in
the environments that hold it, a plan proves it, and the old key is deleted in the App's settings (GitHub allows several keys at
once, so nothing stops). No person keeps a copy. If a key leaks, an Owner deletes it first, so no new token can be made, and suspends
the installation if a token may be live (one lasts at most an hour); then rotates and reads the audit log for what the App did since
([pipeline setup](../../operations/pipeline.md#if-a-key-may-have-leaked)).

## Third-party Apps

An App another company publishes (a deploy platform, an error tracker, a chat or tracker integration) is installed by an Owner, on
request, after the platform team reads its permissions. Each one:

- has an owner team and a reason, and an entry in `config/apps/<slug>.yaml` with the repositories and permissions it holds. The file
  is a record: an Owner installs the App in GitHub, since the provider manages no installation. The policy checks it (the team and
  repositories exist, an App on all repositories holds no write or admin);
- is installed on **selected repositories**. All repositories only for an App that holds no write on code or settings (for example a
  read-only metrics or chat integration);
- never holds Administration, Workflows or any organisation write on all repositories. A deploy platform that needs Administration is
  installed on the repositories it deploys;
- is published by a company we have an agreement with, or by this organisation; never by a personal account;
- is reviewed twice a year against the installations an Owner reads (`GET /orgs/<org>/installations`): a suspended or unused App is
  removed, and an App whose owner team is gone gets a new owner or is removed.

The organisation's own Apps (the pipeline Apps, and any bot or reader App a team builds) follow the same rules and are owned by the
platform team or the team that runs them.

## Personal access tokens and OAuth Apps

- **Automation never uses a person's token.** A workflow that reaches another repository uses `GITHUB_TOKEN` or an App installation
  token limited to the repositories it reads.
- **Fine-grained tokens** reach the organisation only after an Owner approves the request, and expire within a year.
- **Classic tokens** cannot reach the organisation. A person who needs a token for a tool uses a fine-grained one.
- **OAuth Apps** reach organisation data only after an Owner approves them (OAuth App access restrictions on).
- A person's tokens and SSH keys stop working for the organisation when their membership ends ([offboarding](offboarding.md)).

## Deploy keys

- A deploy key is read-only, on the one repository a system pulls from, titled with the system that uses it.
- A write deploy key is an exception with a reason and an end date in the repository's file. A deploy key is never a bypass actor.
- Deploy keys are listed across repositories twice a year, with the App review; a key nobody claims is removed.
