# Pipeline setup

How to turn on [`terraform.yml`](../../.github/workflows/terraform.yml), keep it running, and rotate what it holds. Until the
repository variables `TF_BACKEND` and `GH_ORGANIZATION` are set, every job of it is skipped and only
[`checks.yml`](../../.github/workflows/checks.yml) runs, which needs nothing. Why the pipeline holds what it holds is in
[Apps, tokens and deploy keys](../design/permissions-model/apps-and-tokens.md#the-pipeline-app).

```mermaid
flowchart LR
  subgraph GH["GitHub: this repository"]
    PR["pull request"] --> P["environment plan<br/>read-only"]
    MAIN["push to main"] --> PM["environment plan-main<br/>main only"]
    PM --> A["environment apply<br/>main only, reviewers"]
  end
  subgraph STORE["state store: S3 bucket or Azure blob container"]
    S[("&lt;prefix&gt;/access.tfstate<br/>&lt;prefix&gt;/org.tfstate")]
    PL[("plans/&lt;prefix&gt;/*.tfplan.gz")]
  end
  P -->|"OIDC: read"| S
  PM -->|"OIDC: read"| S
  PM -->|"OIDC: write"| PL
  A -->|"OIDC: read"| PL
  A -->|"OIDC: read, write"| S
  P & PM & A -->|"App token"| ORG(("organisation"))
```

## What runs where

| Job | Environment | Cloud identity | App token asks for |
| --- | --- | --- | --- |
| `plan (access)` on a pull request, with the `repo-create` preview | `plan` | reads the state | read: repository administration and custom properties, members, organisation custom properties |
| `plan (access)` on `main` | `plan-main` | reads the state, writes `plans/*` | the same, read |
| `plan (org)` on `main` | `plan-main` | reads the state, writes `plans/*` | organisation administration **write** (GitHub has no read level for rulesets); read: repository administration, members, organisation custom properties |
| `apply (repo-create)` | `apply` | none (no state) | repository administration write |
| `apply (access)` | `apply` | reads and writes the state, reads `plans/*` | write: repository administration and custom properties, members; organisation custom properties read |
| `apply (org)` | `apply` | reads and writes the state, reads `plans/*` | organisation administration write, organisation custom properties admin; read: repository administration, members |

On `main`, `apply (repo-create)` and `apply (org)` finish before `apply (access)` starts, so a new repository and a new
property exist before access refers to them.

The same variable names are set in each environment, so a job's rights come from the environment it runs in, not from the
workflow file. Everything the `plan` environment holds is reachable by anyone who can push a branch here (a pull request can
change the workflow), so it holds read-only identities only. `plan-main` and `apply` deploy from `main` only, so code under
review never reaches them.

## Set it up (once)

You need:

- **An organisation Owner** for the GitHub Apps, and an admin of this repository for its settings.
- **A GitHub plan that has the controls this relies on.** On a private or internal repository, required reviewers on an
  environment need GitHub Enterprise; on Free, Pro or Team they work only on a public repository. Organisation rulesets need
  GitHub Team or Enterprise. Without required reviewers the `apply` environment has no approval of its own: the review of
  the pull request is the only one, and a merge applies.
- **Someone who can create the state store and the cloud identities** in AWS or Azure.

### 1. The state store

Pick one. The store holds the state of `terraform/access` and `terraform/org` (`terraform/repo-create` keeps none) and, under
`plans/`, the plans saved on `main` until they are applied. A plan holds every planned value in clear text, so `plans/` is
kept where only the pipeline reads, and is never uploaded to GitHub: the run's artifact holds only its location and SHA-256,
and the apply refuses a plan whose hash differs.

**AWS S3**

- A bucket with versioning, default encryption (SSE-KMS or SSE-S3), Block Public Access on, and a bucket policy that denies
  non-TLS requests.
- A lifecycle rule that expires `plans/` after a few days (a plan is useless once applied or replaced).
- Locking is S3-native (`use_lockfile`): the apply writes `<key>.tflock` next to the state. No DynamoDB table.
- GitHub's OIDC provider in IAM (`token.actions.githubusercontent.com`, audience `sts.amazonaws.com`).

**Azure Blob Storage**

- A storage account with shared key access off (Entra ID only), blob versioning and soft delete, public access off, and a
  container for the state.
- A lifecycle management rule that deletes blobs under `plans/` after a few days.
- Locking is the blob lease that the azurerm backend takes on the state blob.

### 2. Three cloud identities

The workflows hold no cloud keys. Each job asks GitHub for a short-lived OIDC token that names this repository and the job's
environment, and the cloud exchanges it for its own short-lived credentials, but only for an identity that trusts exactly
that name. Create one identity per environment, each trusting only the subject
`repo:<owner>/<repository>:environment:<plan|plan-main|apply>` (`<owner>` is the account that holds this repository). With
`TF_STATE_PREFIX` set, scope each grant to that prefix.

An AWS role's trust policy, for the `plan` role (the others differ only in the last part of `sub`):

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
        "token.actions.githubusercontent.com:sub": "repo:<owner>/<repository>:environment:plan"
      }
    }
  }]
}
```

An Azure federated credential, on the identity for `plan`:

```sh
az identity federated-credential create --resource-group <rg> --identity-name <plan-identity> --name github-plan \
  --issuer https://token.actions.githubusercontent.com --audiences api://AzureADTokenExchange \
  --subject "repo:<owner>/<repository>:environment:plan"
```

| Identity | AWS role policy | Azure role assignments (on the container) |
| --- | --- | --- |
| plan | `s3:ListBucket`; `s3:GetObject` on `<prefix>/*.tfstate` | Storage Blob Data Reader |
| plan-main | the plan rights; `s3:PutObject` on `plans/*` | Storage Blob Data Reader; Storage Blob Data Contributor with an ABAC condition on the path `plans/*` |
| apply | `s3:ListBucket`; `s3:GetObject`, `s3:PutObject` on `<prefix>/*.tfstate`; `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `<prefix>/*.tflock`; `s3:GetObject`, `s3:GetObjectVersion` on `plans/*` | Storage Blob Data Contributor |

Add the KMS rights (`kms:Decrypt`, and `kms:GenerateDataKey` for a writer) when the bucket uses SSE-KMS. On Azure each
identity is an app registration or a user-assigned managed identity with a federated credential (issuer
`https://token.actions.githubusercontent.com`, audience `api://AzureADTokenExchange`). No identity can delete a state version
or change the store's settings.

### 3. The GitHub Apps

Terraform acts on the organisation as a GitHub App, never as a person. Make two: a **read App** that pull requests use, and
the **pipeline App** that `main` uses. An Owner creates each one:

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

| GitHub's name for the permission | Read App | Pipeline App | For |
| --- | --- | --- | --- |
| Repository permissions: **Administration** | Read-only | Read and write | team and collaborator grants, creating repositories, default branch, a repository's Actions settings |
| Repository permissions: **Custom properties** | Read-only | Read and write | a repository's property values |
| Repository permissions: **Metadata** | Read-only | Read-only | set by GitHub, cannot be removed |
| Organization permissions: **Members** | Read-only | Read and write | members, the Owner role, teams and their members |
| Organization permissions: **Administration** | No access | Read and write | rulesets, organisation settings and Actions policy (GitHub has no read-only level for rulesets) |
| Organization permissions: **Custom properties** | Read-only | Admin | the organisation's property definitions |

With `membership: identity-provider` (Enterprise Managed Users), GitHub requires Members **Read and write** even to list the
identity provider's groups. The read App does not get it, so on a pull request `plan (access)` fails once a team names an
`idp_group`. Keep access planning on `main` only in that case (drop `pull_request` from the plan's trigger and review the
plan on `main` before approving the apply). Ideas: a third App with Members write used only by a `plan-emu` environment
limited to `main`.

Why the pipeline App may hold what it holds is in
[what it may do](../design/permissions-model/apps-and-tokens.md#what-it-may-do). Changing its permissions later makes GitHub
ask an Owner to approve the new ones on the installation; until then tokens get only the old ones.

### 4. Environments and variables

An environment is a named set of secrets and variables that a job receives only when the environment's rules allow it: from
which branch, and after whose approval. In this repository's **Settings**, **Environments**, **New environment**, create:

| Environment | Deployment branches | Reviewers |
| --- | --- | --- |
| `plan` | all | none |
| `plan-main` | `main` only | none |
| `apply` | `main` only | the platform team, prevent self-review on |

"`main` only" is **Deployment branches and tags**, **Selected branches and tags**, add the rule `main` (type Branch). The
reviewers are **Required reviewers**, the platform team, with **Prevent self-review** ticked.

In each environment, under **Environment secrets** and **Environment variables**, set the identity it uses:

| Name | Kind | Value |
| --- | --- | --- |
| `GH_APP_CLIENT_ID` | variable | the App's client ID (the read App in `plan`) |
| `GH_APP_PRIVATE_KEY` | secret | the App's private key |
| `AWS_ROLE_ARN`, `AWS_REGION` | variables | (S3) the environment's role, and the region of the STS endpoint |
| `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` | variables | (Azure) the environment's identity |
| `AZURE_SUBSCRIPTION_ID` | variable | (Azure, optional) leave it unset to sign in without a subscription |

Then the repository variables, shared by every job, in **Settings**, **Secrets and variables**, **Actions**, tab
**Variables**, **New repository variable**:

| Name | Value |
| --- | --- |
| `GH_ORGANIZATION` | the organisation's login |
| `TF_BACKEND` | `s3` or `azurerm`; setting it turns the pipeline on |
| `TF_STATE_PREFIX` | (optional) a folder for the state files, for example `github-as-code` |
| `TF_STATE_BUCKET`, `TF_STATE_REGION` | (S3) the bucket and its region |
| `TF_STATE_STORAGE_ACCOUNT`, `TF_STATE_CONTAINER` | (Azure) the storage account and container |
| `TF_STATE_RESOURCE_GROUP` | (Azure, optional) the storage account's resource group |
| `RUNNER` | (optional) the runner label, for example one with a fixed egress IP the organisation's IP allow list admits; default `ubuntu-latest` |

### 5. The rest of the repository

- **Settings**, **Rules**, **Rulesets**, **New branch ruleset** for `main` (target: the default branch): **Require a pull
  request before merging** with one approval and **Require review from Code Owners**, and **Require status checks to pass**
  with the check `checks` (it appears in the list after `checks.yml` has run once).
- Settings, Actions: "Allow GitHub Actions to create and approve pull requests" off.
- Replace `@acme/platform-admins` in `.github/CODEOWNERS` with the platform team.

### 6. Prove it

After the adoption pull request is merged and applied, open a pull request that changes only a comment in a file under
`config/` (a change elsewhere does not start the pipeline): `plan (access)` must say "No changes", and the organisation
audit log must show only reads by the read App. Then merge a pull request that adds one team with one member and approve its
apply.

## Run it

Nothing to do day to day: each change is a pull request ([operations](README.md)). The apply jobs wait on the `apply`
environment for a reviewer who is not the author. An apply refuses to run when a newer run on `main` has started (approve
the newest one instead), and it applies only the plan its own run stored, made from the same commit, Terraform version and
lock file. To see what the pipeline did, filter the organisation audit log by the App's bot account.

Adding a permission is a pull request to the [design table](../design/permissions-model/apps-and-tokens.md#what-it-may-do)
and to the job's `github-app-token` step, naming the root that needs it; an Owner then changes the App and accepts the
change on the installation.

## Adding another backend

The backend is written by [`terraform-setup/backend.sh`](../../.github/actions/terraform-setup/backend.sh); plans are
stored by [`terraform-plan/store-plan.sh`](../../.github/actions/terraform-plan/store-plan.sh) and fetched by
[`terraform-apply/fetch-plan.sh`](../../.github/actions/terraform-apply/fetch-plan.sh). A new backend (for example `gcs`)
is one case in each of the three, a mapping in the `CLOUD` line of `terraform.yml`, and a sign-in in
[`cloud-login`](../../.github/actions/cloud-login/action.yml).

## Rotate a key (yearly, and at once on suspicion)

1. An Owner generates a second private key on the App. Both keys work.
2. Replace the `GH_APP_PRIVATE_KEY` secret in every environment that holds that App.
3. Run the workflow on `main` (or open a pull request for the read App): the plans must pass.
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
- No ruleset lists either App as a bypass actor (the Terraform tests fail if a file here does; this checks what is live).
- `gh api repos/<owner>/<repository>/environments` shows `plan-main` and `apply` limited to `main`, and `apply` with
  reviewers.
- The `plan` identity cannot write the store, and the `plan-main` identity can write only under `plans/`.
