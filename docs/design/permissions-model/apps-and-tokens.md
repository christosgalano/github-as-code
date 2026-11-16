# Apps, tokens and deploy keys

Everything that reaches the organisation without being a person: the App this repository runs as, the Apps other tools
install, personal access tokens, OAuth Apps and deploy keys. Each is a path to code that no team grant shows, so each has an
owner, a reason and the least scope that works.
How to set up and rotate the App: [pipeline setup](../../operations/pipeline.md).

## The pipeline App

This repository changes the organisation through one GitHub App, `acme-github-as-code`. It is the only identity that
applies the files in `config/`, and it is elevated on purpose: it creates repositories, sets every repository's access, and
manages membership, teams, organisation properties, rulesets and settings. Pull requests plan with a second App,
`acme-github-as-code-read`, which can only read.

```mermaid
flowchart LR
  PR["Pull request<br/>(the platform team pushes a branch)"] --> PLAN["Plan job<br/>environment plan"]
  MAIN["Merge to main"] --> PM["Plan job<br/>environment plan-main"]
  PM --> APPLY["Apply job<br/>environment apply<br/>a second platform team approval"]
  PLAN --> RKEY[("read App key<br/>secret of plan")]
  PM & APPLY --> KEY[("pipeline App key<br/>secret of plan-main and apply,<br/>main only")]
  RKEY & KEY --> TOK["Installation token<br/>asks only for the job's permissions<br/>revoked when the job ends"]
  TOK --> GH(("Organisation"))
```

### What it may do

| Permission | Level | For |
| --- | --- | --- |
| Repository: Administration | write | create repositories, team and collaborator grants, default branch, Actions settings of a repository |
| Repository: Custom properties | write | a repository's property values |
| Repository: Metadata | read | required by GitHub |
| Organisation: Members | write | membership, the Owner role, teams and team members |
| Organisation: Administration | write | rulesets, organisation settings and the organisation's Actions policy (GitHub has no read level for rulesets) |
| Organisation: Custom properties | admin | define the organisation's custom properties |

It is installed on all repositories, because it grants access on every repository and must reach a new one at once. It holds
nothing else: no Contents, Secrets, Variables, Workflows, Environments, Webhooks or self-hosted runners. The read App holds
the read level of the same permissions, without organisation administration ([pipeline setup](../../operations/pipeline.md#3-the-github-apps)
has both, as GitHub's pages name them). A permission is added by a pull request to this table, with the unit that needs it.

### What keeps it in check

- **No bypass, and no code.** It is not a bypass actor on any ruleset, and it holds no Contents permission: a new repository
  starts with GitHub's initial commit, and what goes in it is the owner team's first pull request. The Terraform tests fail if
  any ruleset lists an App as a bypass actor.
- **Nothing destroys a repository.** Administration write could delete one, but no unit does: `terraform/repo-create` keeps no
  state, and `terraform/access` does not manage repositories. Deleting a repository is an Owner's act in GitHub's pages.
- **Each job asks for less than the App holds.** The token of a plan asks for read permissions (except organisation
  administration, which `org` needs to read rulesets), and each apply asks to write only what its root manages: `access`
  members, administration and custom property values; `repo-create` administration; `org` organisation administration and
  custom properties. The token is revoked when the job ends.
- **Code under review cannot reach the key.** Its private key is a secret of the `plan-main` and `apply` environments, which
  deploy from `main` only; `apply` also waits for an approval from the platform team that is not the author's. A pull request can change any
  file, the workflows included, so everything it can reach is treated as readable by its author: the `plan` environment
  holds only the read App and a cloud identity that reads the state.
- **`org` is planned on `main` only.** Its plan needs organisation administration write, so a pull request that changes
  `config/org/` shows the files and the policy result, and the plan runs after the merge, before the approval.
- **It can run on a runner with a fixed egress IP** (the `RUNNER` variable), when the organisation has an IP allow list.
- **Only Owners manage it.** The App is owned by the organisation, private (installable here only), with no webhook and no
  user authorisation, so it never acts as a person. No App manager role is granted.
- **Its actions are visible.** Everything it does is in the organisation audit log as `acme-github-as-code[bot]`, and
  the next plan shows any change that no apply made. Ideas: a scheduled run of the plans, to see such drift without waiting
  for a change.

### Its key

One key is active. It is rotated once a year and at once when it may have been exposed: an Owner generates a second key, puts
it in the environments that hold it, a plan proves it, and the old key is deleted in the App's settings (GitHub allows several keys at once, so nothing
stops). No person keeps a copy. If the key leaks, an Owner deletes it in the App's settings first, so no new token can be made
from it, and suspends the installation if a token may be live (one lasts at most an hour); then rotates and reads the audit log
for what the App did since ([pipeline setup](../../operations/pipeline.md#if-a-key-may-have-leaked)).

## Third-party Apps

An App another company publishes (a deploy platform, an error tracker, a chat or tracker integration) is installed by an Owner,
on request, after the platform team reads its permissions. Each one:

- has an owner team and a reason, and an entry in `config/apps/<slug>.yaml` with the repositories and permissions it holds;
- is installed on **selected repositories**. All repositories only for an App that holds no write on code or settings (for
  example a read-only metrics or chat integration);
- never holds Administration, Workflows or any organisation write on all repositories. A deploy platform that needs
  Administration is installed on the repositories it deploys;
- is published by a company we have an agreement with, or by this organisation; never by a personal account;
- is reviewed twice a year against the installations an Owner reads: a suspended or unused App is removed, and an App whose
  owner team is gone gets a new owner or is removed.

The organisation's own Apps (the pipeline App, and any bot or reader App a team builds) follow the same rules and are owned
by the platform team or the team that runs them.

## Personal access tokens and OAuth Apps

- **Automation never uses a person's token.** A workflow that reaches another repository uses `GITHUB_TOKEN` or an App
  installation token limited to the repositories it reads.
- **Fine-grained tokens** reach the organisation only after an Owner approves the request, and expire within a year.
- **Classic tokens** cannot reach the organisation. A person who needs a token for a tool uses a fine-grained one.
- **OAuth Apps** reach organisation data only after an Owner approves them (OAuth App access restrictions on).
- A person's tokens and SSH keys stop working for the organisation when their membership ends ([offboarding](offboarding.md)).

## Deploy keys

- A deploy key is read-only, on the one repository a system pulls from, titled with the system that uses it.
- A write deploy key is an exception with a reason and an end date in the repository's file. A deploy key is never a bypass
  actor.
- Deploy keys are listed across repositories twice a year, with the App review; a key nobody claims is removed.
