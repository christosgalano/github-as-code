# Pipeline setup

How to turn on [`terraform.yml`](../../.github/workflows/terraform.yml), keep it running, and rotate what it holds. Until the
repository variables `TF_BACKEND` and `GH_ORGANIZATION` are set, every job of it is skipped and only
[`checks.yml`](../../.github/workflows/checks.yml) runs, which needs nothing. How a run works: [pipeline](../design/pipeline.md).
Why the pipeline holds what it holds: [Apps, tokens and deploy keys](../design/permissions-model/apps-and-tokens.md).
Open configuration pull requests from branches in your private deployment repository to get a live plan. Fork pull requests
run the static checks.

```mermaid
flowchart LR
  subgraph GH["GitHub: this repository"]
    PR["pull request"] --> P["environments identity-plan, repos-plan<br/>read-only App, no reviewers"]
    MAIN["push to main"] --> P
    MAIN --> A["environments identity-apply, repos-apply<br/>org-plan, org-apply<br/>main only, reviewed by default"]
  end
  subgraph STORE["state store: S3 bucket or Azure blob container"]
    S[("&lt;prefix&gt;/identity.tfstate<br/>repos.tfstate, org.tfstate")]
    PL[("plans/&lt;prefix&gt;/*.tfplan.gz")]
  end
  P -->|"plan identity: read"| S
  P -->|"write plans/ only"| PL
  A -->|"apply identity: read, write"| S
  A -->|"read the saved plan"| PL
  P -->|"read-only App token"| ORG(("organisation"))
  A -->|"elevated App token"| ORG
```

## What runs where

| Job | Environment | Cloud identity | App and what its token asks for |
| --- | --- | --- | --- |
| `plan (identity)` with member files, on a pull request and on `main` | `identity-plan` | plan: reads the state, writes `plans/` | read-only App, all it holds |
| `plan (identity)` with `membership: identity-provider` or `team_sync: true`, `main` only | `identity-apply` | apply (it saves the plan under `plans/`) | elevated App: members write, organisation custom roles read |
| `apply (identity)` | `identity-apply` | apply: reads and writes the state, reads `plans/` | elevated App: members write, organisation custom roles read |
| `plan (repos)` on a pull request and on `main` | `repos-plan` | plan | read-only App, all it holds |
| `apply (repos)` | `repos-apply` | apply | elevated App: administration, contents, pull requests, repository and organisation custom properties write; actions, members and pages read |
| `plan (org)`, `main` only, when what it reads changed | `org-plan` | apply (it saves the plan under `plans/`) | elevated App: organisation administration and custom roles write, organisation custom properties admin, actions, members and pages read |
| `apply (org)` | `org-apply` | apply | the same token as `plan (org)`, and pull requests write to reopen a new repository's owner pull request |

The roots run in the order `identity`, `repos`, `org`. The `org` plan uses organisation administration write to read rulesets.
In reviewed mode it waits for approval in `org-plan`. It runs on `main` when a file that affects it has changed since its
last successful plan or apply
(`scripts/changed-roots.sh` and `scripts/synced-commit.sh`). With `membership: identity-provider` or `team_sync: true` the `identity` plan too runs on
`main` only and waits for approval, in `identity-apply` (below). The same variable names are set in every environment, so a job's rights come from the
environment it runs in, not from the workflow file. Everything the two plan environments hold is reachable by anyone who can
push a branch here (a pull request can change the workflow), so they hold read-only identities only. The other four deploy from
`main` only, so code under review never reaches them.

## Set it up (once)

You need:

- **An organisation Owner** for the GitHub Apps, and an admin of this repository for its settings.
- **GitHub Team or Enterprise** for organisation rulesets. Private or internal repositories need Enterprise for required
  environment reviewers. Choose a [deployment mode](#deployment-modes) before enabling the pipeline.
- **Someone who can create the state store and the cloud identities** in AWS or Azure.

### 1. The state store

Pick one. The store holds the state of the three roots, `identity.tfstate`, `repos.tfstate` and `org.tfstate`, under
`TF_STATE_PREFIX` when that is set, and, under `plans/`, the plans saved on `main` until they are applied. A plan holds every
planned value in clear text, so `plans/` is kept where only the pipeline reads, and is never uploaded to GitHub: the run's
artifact holds only its location and SHA-256, and the apply refuses a plan whose hash differs
([state and saved plans](state.md#saved-plans)).

#### AWS S3

- A bucket with versioning, default encryption (SSE-KMS or SSE-S3), Block Public Access on, and a bucket policy that denies
  non-TLS requests.
- A lifecycle rule that expires `plans/` after a few days (a plan is useless once applied or replaced).
- Locking is S3-native (`use_lockfile`): the apply writes `<key>.tflock` next to the state. No DynamoDB table. A missing state
  reads as empty, with `s3:ListBucket` (below), so the plan role's first plan needs no state written before it.
- GitHub's OIDC provider in IAM (`token.actions.githubusercontent.com`, audience `sts.amazonaws.com`).

#### Azure Blob Storage

- A storage account with shared key access off (Entra ID only), blob versioning and soft delete, public access off, and a
  container for the state.
- A lifecycle management rule that deletes blobs under `plans/` after a few days.
- Locking is the blob lease that the azurerm backend takes on the state blob.
- An empty state for `identity` and `repos`, before their first plan. When a state blob is missing, the azurerm backend's
  `terraform init` takes a lease and writes an empty state, even with `-lock=false`, and the plan identity, which only reads,
  gets a 403. The `org` plan runs as the apply identity and writes its own. Upload the two with the apply identity or as a person
  with Storage Blob Data Contributor on the container; `--overwrite false` leaves an existing state alone:

  ```sh
  prefix=""   # TF_STATE_PREFIX, if set
  for root in identity repos; do
    printf '{"version": 4, "terraform_version": "1.0.0", "serial": 0, "lineage": "%s", "outputs": {}, "resources": []}\n' \
      "$(uuidgen | tr '[:upper:]' '[:lower:]')" >"${root}.tfstate"
    az storage blob upload --auth-mode login --account-name <storage-account> --container-name <container> \
      --name "${prefix:+${prefix}/}${root}.tfstate" --file "${root}.tfstate" --overwrite false
  done
  ```

### 2. The cloud identities

The workflows hold no cloud keys. Each job asks GitHub for a short-lived OIDC token that names this repository and the job's
environment, and the cloud exchanges it for its own short-lived credentials, but only for an identity that trusts exactly
that name (the token's subject). A subject starts with a prefix for the repository. Read it, and use it as `<prefix>` below:

```sh
gh api 'repos/<owner>/<repository>/actions/oidc/customization/sub' --jq .sub_claim_prefix
```

On github.com, a repository created, renamed or transferred after 2026-07-15 has the owner's and the repository's ids in it,
`repo:<owner>@<owner-id>/<repository>@<repository-id>`; an older one has `repo:<owner>/<repository>` until it opts in
([GitHub's reference](https://docs.github.com/en/actions/reference/security/oidc)). The cloud compares the whole subject, so the
other form is refused at sign-in. Create two identities, each trusting only the subjects of the environments that use it:

| Identity | Trusts the subjects | Used by |
| --- | --- | --- |
| plan | `<prefix>:environment:identity-plan`, `<prefix>:environment:repos-plan` | the plans of `identity` and `repos`, which any branch may run |
| apply | `<prefix>:environment:identity-apply`, `<prefix>:environment:repos-apply`, `<prefix>:environment:org-plan`, `<prefix>:environment:org-apply` | the applies, the `org` plan, and the `identity` plan with `membership: identity-provider` or `team_sync: true`, which `main` runs after an approval |

One identity per environment is stricter and works the same: set each environment's own `AWS_ROLE_ARN` or `AZURE_CLIENT_ID`.
With `TF_STATE_PREFIX` set, scope each grant to that prefix.

An AWS role's trust policy, for the plan role (the apply role lists its four environments):

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Federated": "arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com" },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
        "token.actions.githubusercontent.com:sub": [
          "<prefix>:environment:identity-plan",
          "<prefix>:environment:repos-plan"
        ]
      }
    }
  }]
}
```

An Azure federated credential, one per subject, on the plan identity:

```sh
az identity federated-credential create --resource-group <rg> --identity-name <plan-identity> --name github-identity-plan \
  --issuer https://token.actions.githubusercontent.com --audiences api://AzureADTokenExchange \
  --subject "<prefix>:environment:identity-plan"
```

| Identity | AWS role policy | Azure role assignments (on the container) |
| --- | --- | --- |
| plan | `s3:ListBucket`; `s3:GetObject` on `<prefix>/*.tfstate`; `s3:PutObject` on `plans/*` | Storage Blob Data Reader; Storage Blob Data Contributor with an ABAC condition on the path `plans/*` |
| apply | `s3:ListBucket`; `s3:GetObject`, `s3:PutObject` on `<prefix>/*.tfstate`; `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `<prefix>/*.tflock`; `s3:GetObject`, `s3:GetObjectVersion`, `s3:PutObject` on `plans/*` | Storage Blob Data Contributor |

The plan identity takes no lock (it plans with `-lock=false`) and writes no state key. The apply identity writes under `plans/`
for the `org` plan, and for the `identity` plan with `membership: identity-provider` or `team_sync: true`, which `main` saves after an approval. Add the KMS rights (`kms:Decrypt`, and `kms:GenerateDataKey` for a
writer) when the bucket uses SSE-KMS. On Azure each identity is an app registration or a user-assigned managed identity with
federated credentials. No identity can delete a state version or change the store's settings.

### 3. The GitHub Apps

Terraform acts on the organisation as a GitHub App, never as a person. Make two: a **read-only App** that the plans of
`identity` and `repos` use, and an **elevated App** that the applies and the `org` plan use. An Owner creates each one:

1. Open `https://github.com/organizations/<org>/settings/apps/new` (the organisation's Settings, Developer settings, GitHub
   Apps, New GitHub App).
2. **GitHub App name**: for example `<org>-github-as-code-read` and `<org>-github-as-code`. **Homepage URL**: this
   repository's URL.
3. Leave **Callback URL** empty and **Request user authorization (OAuth) during installation** off. Under **Webhook**,
   clear **Active**.
4. Set the permissions in the table below. Leave every other permission at **No access**.
5. **Where can this GitHub App be installed?**: **Only on this account**. Then **Create GitHub App**.
6. On the App's page, note the **Client ID**. Under **Private keys**, **Generate a private key**: a `.pem` file downloads.
   Store it at once as the environment secret in step 4, then delete the file.
7. **Install App** (left menu), choose the organisation, **All repositories**, **Install**.

| GitHub's name for the permission | Read-only App | Elevated App | For |
| --- | --- | --- | --- |
| Repository permissions: **Administration** | Read-only | Read and write | create repositories; their settings and default branch; team and collaborator grants; environments, their reviewers and deployment branches |
| Repository permissions: **Contents** | No access | Read and write | read the template repository; the owner branch and CODEOWNERS commit |
| Repository permissions: **Pull requests** | No access | Read and write | the owner pull request |
| Repository permissions: **Actions** | Read-only | Read-only | read environment policies and let the org-scoped token look up repositories |
| Repository permissions: **Custom properties** | Read-only | Read and write | a repository's property values |
| Repository permissions: **Pages** | Read-only | Read-only | the provider reads the Pages settings of a repository with Pages on, on every refresh |
| Repository permissions: **Metadata** | Read-only | Read-only | set by GitHub, cannot be removed |
| Organization permissions: **Members** | Read-only | Read and write | members, the Owner role, teams and their members, the teams a ruleset lets bypass |
| Organization permissions: **Administration** | No access | Read and write | rulesets, organisation settings and Actions policy (GitHub has no read-only level for rulesets) |
| Organization permissions: **Custom properties** | No access | Admin | the organisation's property definitions |
| Organization permissions: **Custom repository roles** | No access | Read and write | the custom repository roles |
| Organization permissions: **Custom organization roles** | Read-only | Read-only | look up an organisation role's id by name |

The elevated App's installation shows them as `administration`, `contents`, `pull_requests`, `actions`,
`repository_custom_properties`, `pages`, `metadata`, `members`, `organization_administration`,
`organization_custom_properties`, `organization_custom_roles` and `organization_custom_org_roles`. Each job's token asks for less
than the App holds, as the [table of tokens](../design/permissions-model/apps-and-tokens.md#what-each-jobs-token-asks-for)
lists: a plan asks for nothing, so it holds what the read-only App holds. The `repos` apply needs Contents and Pull requests, and
the `org` apply Pull requests, only when the organisation has a template repository; without one, `bootstrap-owner-pr` does nothing
and there is no owner pull request to reopen. The `repos` apply asks for organisation Custom properties write, within the App's
Admin, to set the values of properties only the organisation may set.

With `membership: identity-provider` (Enterprise Managed Users) or `team_sync: true` (team synchronization), GitHub requires
Members **Read and write** even to read the identity provider's groups: to list them, and to read a team's link to them on every
refresh. The read-only App does not get it,
and must not, so `plan (identity)` then runs in `identity-apply` with the elevated App, on `main` only, and a pull request or a
drift run does not plan `identity` ([one run](../design/pipeline.md#one-run)). Nothing else to set up: `identity-apply` already
holds the elevated App and the apply identity, which writes `plans/`. `identity-plan` keeps the read-only App.
`scripts/check-app-permissions.py` checks the plan's token in that mode.

Changing an App's permissions later makes GitHub ask an Owner to approve the new ones on the installation; until then tokens
get only the old ones.

### 4. Environments and variables

An environment is a named set of secrets and variables that a job receives only when the environment's rules allow it: from
which branch, and after whose approval. In this repository's **Settings**, **Environments**, **New environment**, create:

| Environment | Used by | Deployment branches | Reviewers in reviewed mode |
| --- | --- | --- | --- |
| `identity-plan` | the plan of `identity` | all | none |
| `repos-plan` | the plan of `repos` | all | none |
| `identity-apply` | the apply of `identity`, and its plan with `membership: identity-provider` or `team_sync: true` | `main` only | the platform team |
| `repos-apply` | the apply of `repos` | `main` only | the platform team |
| `org-plan` | the plan of `org` | `main` only | the platform team |
| `org-apply` | the apply of `org` | `main` only | the platform team |

For environments marked `main` only, choose **Deployment branches and tags**, **Selected branches and tags**, and add a rule
for the `main` branch.
In reviewed mode, select the platform team under **Required reviewers**, enable **Prevent self-review**, and turn off
**Allow administrators to bypass**. A run that changes all three roots asks for four approvals, five with
`membership: identity-provider` or `team_sync: true`, where the `identity` plan waits too.

In each environment, under **Environment secrets** and **Environment variables**, set the same names, with the values of the
identity that environment uses:

| Name | Kind | Value |
| --- | --- | --- |
| `GH_APP_CLIENT_ID` | variable | the App's client ID: the read-only App in the two plan environments, the elevated App in the other four |
| `GH_APP_PRIVATE_KEY` | secret | the App's private key |
| `AWS_ROLE_ARN`, `AWS_REGION` | variables | (S3) the identity's role, and the region of the STS endpoint |
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` | variables | (Azure) the identity |
| `AZURE_SUBSCRIPTION_ID` | variable | (Azure, optional) leave it unset to sign in without a subscription |

Then the repository variables, shared by every job, in **Settings**, **Secrets and variables**, **Actions**, tab
**Variables**, **New repository variable**:

| Name | Value |
| --- | --- |
| `GH_ORGANIZATION` | the organisation's login |
| `TF_BACKEND` | `s3` or `azurerm`; setting it, with `GH_ORGANIZATION`, turns the pipeline on |
| `TF_APPLY_MODE` | `reviewed` by default. Set `on-merge` explicitly to use pull request review as the approval for applying. |
| `TF_STATE_PREFIX` | (optional) a folder for the state files, for example `github-as-code` |
| `TF_STATE_BUCKET`, `TF_STATE_REGION` | (S3) the bucket and its region |
| `TF_STATE_STORAGE_ACCOUNT`, `TF_STATE_CONTAINER` | (Azure) the storage account and container |
| `TF_STATE_RESOURCE_GROUP` | (Azure, optional) the storage account's resource group |
| `TF_DRIFT_ENABLED` | (optional) `true` runs the nightly drift check and the live checks of the hygiene report ([live drift](daily-check.md#live-drift)) |
| `TF_READBACK` | (optional) `false` turns off the read-back after each apply ([read back](../design/pipeline.md#the-saved-plan)); on by default |
| `STALE_REPOS_DAYS` | (optional) the days without a push after which a repository counts as stale in the hygiene report; default `180` |
| `RUNNER` | (optional) the runner label, for example one with a fixed egress IP the organisation's IP allow list admits; default `ubuntu-latest` |

#### Deployment modes

- **Reviewed.** Leave `TF_APPLY_MODE` unset or set it to `reviewed`. Before planning a deployment on `main`, the pipeline checks
  that all four privileged environments have required reviewers and prevent self-review. Each privileged job checks its
  environment again before signing in. A missing rule or an unreadable environment stops the run.
- **On merge.** Set `TF_APPLY_MODE=on-merge` if you intend the merge to authorise the apply. Protect `main` before enabling
  the pipeline. Require pull requests, review by code owners and the `checks` job. Keep the privileged environments restricted
  to `main`. A standard manual run can also deploy the current `main`. GitHub still enforces the configured environment rules.

Pull request previews and drift runs use the read-only App in either mode.

### 5. The rest of the repository

- **Settings**, **Rules**, **Rulesets**, **New branch ruleset** for `main` (target: the default branch): **Require a pull
  request before merging** with one approval and **Require review from Code Owners**, and **Require status checks to pass**
  with the check `checks` (it appears in the list after `checks.yml` has run once). `checks` is the one gate job of
  [`checks.yml`](../../.github/workflows/checks.yml); it passes only when every job under it passed or was legitimately skipped.
- Settings, Actions: "Allow GitHub Actions to create and approve pull requests" off.
- Replace `@acme/platform-admins` in `.github/CODEOWNERS` with the platform team.
- The daily check opens an issue labelled `daily-check` (it creates the label itself); watch or subscribe to that label
  ([the hygiene report](daily-check.md)).

### 6. Prove it

After the adoption pull request is merged and applied, open a pull request that changes only a comment in a file under
`config/` (a change elsewhere does not start the pipeline): `plan (identity)` and `plan (repos)` must say "No changes", and the
organisation audit log must show only reads by the read-only App. Then merge a pull request that adds one team with one member
and verify the apply. In reviewed mode, confirm the job waits in **Review deployments** before approving it.

## Run it

Each change starts with a pull request. In reviewed mode, an environment reviewer reads the saved plan before approving
the apply. [Review and approve](review-and-approve.md).

An apply refuses to run when a newer run on `main`
has started (approve the newest one instead), and it applies only the plan its own run saved, made from the same commit,
Terraform version and lock file. A run can also be started by hand on `main` (**Actions**, **Terraform**, **Run workflow**), for
example to plan again after an expired approval. To see what the pipeline did, filter the organisation audit log by the Apps'
bot accounts.

### Saved plans

A plan saved on `main` sits at `plans/[<prefix>/]<root>.tfstate.tfplan.gz` until it is applied. The store's lifecycle rule
expires it after a few days, and the run's metadata artifact after one day, so an approval that waits longer fails the apply
with the reason; start a new run. Nothing else lives under `plans/`, so the rule never touches a state.

### The daily check

[`daily-check.yml`](../../.github/workflows/daily-check.yml) runs when a nightly or manual `terraform` run on `main` completes and
on a schedule, needs no secret and no environment, and keeps
one issue labelled `daily-check` open while the hygiene report fails or needs a look, closing it when it passes
([the hygiene report](daily-check.md)).

### Adding a permission

A permission is added by a pull request to the
[design table](../design/permissions-model/apps-and-tokens.md#what-it-may-do) and to the job's `github-app-token` step in
`terraform.yml`, naming the root that needs it; an Owner then changes the App and accepts the change on the installation.

## Adding another backend

The backend is written by [`terraform-setup/backend.sh`](../../.github/actions/terraform-setup/backend.sh); plans are
stored by [`terraform-plan/store-plan.sh`](../../.github/actions/terraform-plan/store-plan.sh) and fetched by
[`terraform-apply/fetch-plan.sh`](../../.github/actions/terraform-apply/fetch-plan.sh). A new backend (for example `gcs`)
is one case in each of the three, a mapping in the `CLOUD` line of `terraform.yml`, and a sign-in in
[`cloud-login`](../../.github/actions/cloud-login/action.yml).

## Rotate a key (yearly, and at once on suspicion)

1. An Owner generates a second private key on the App. Both keys work.
2. Replace the `GH_APP_PRIVATE_KEY` secret in every environment that holds that App: the two plan environments for the read-only
   App, the other four for the elevated one.
3. Run the workflow on `main` (or open a pull request for the read-only App): the plans must pass.
4. Delete the old key on the App.

## If a key may have leaked

1. An Owner **deletes the key** on the App first, so no new token can be made. A token already made lives up to an hour;
   suspend the installation to stop those at once, and unsuspend it once the new key is in place.
2. Generate a new key and store it, as in a rotation.
3. Read the audit log for the App's bot account since the earliest possible exposure, and revert anything no apply made.
4. Find how it leaked (a workflow change, an environment's branch policy, a person's copy) and fix that before closing.

## Checks once it is set up

- `gh api orgs/<org>/installations --jq '.installations[] | {app_slug, permissions, repository_selection}'` matches the
  tables above.
- No ruleset lists either App as a bypass actor (the policy fails if a file here does; this checks what is live).
- `gh api repos/<owner>/<repository>/environments` shows the four `main` environments limited to `main`, with the platform team
  as reviewers on them, and the two plan ones with no reviewers.
- The plan identity cannot write a state key, and can write only under `plans/`.
- The `plan (org)` job is skipped on a pull request, and on `main` when nothing it reads changed
  ([one run](../design/pipeline.md#one-run)); with `membership: identity-provider` or `team_sync: true`, `plan (identity)` is skipped on a pull
  request too.
