# State and saved plans

Where the Terraform state and the saved plans live, who can read and write them, and what to do when something goes wrong. Only
the pipeline writes either. Nobody runs `apply`, `import` or a `terraform state` command from a laptop: a change to state is a
pull request, like any other change. The exceptions are the [state commands](#state-commands) a store administrator runs, each
for one case no block in a pull request can reach: a repository an apply created and then failed on, which no block can untaint
([when something goes wrong](#when-something-goes-wrong)), and an Enterprise Managed Users team whose group was changed in GitHub,
whose link the provider then fails to read, so every plan fails before a block could act
([change a team's groups](team-changes.md#change-a-teams-groups)).

## What has state

| Root | State key | Holds |
| --- | --- | --- |
| `identity` | `[<prefix>/]identity.tfstate` | memberships, teams and their members, organisation role assignments |
| `repos` | `[<prefix>/]repos.tfstate` | repositories, collaborators, property values, Dependabot settings, environments |
| `org` | `[<prefix>/]org.tfstate` | organisation properties, rulesets, custom repository roles, the Actions policy, organisation settings |

`<prefix>` is the repository variable `TF_STATE_PREFIX`, when it is set. Each lock is the `.tflock` object next to its state. The state
names people (logins, team members, environment reviewers) and holds the organisation's billing email when `config/org/settings.yaml`
manages the settings. It holds no secret: no root manages one, and the App's token reaches the provider through the environment,
which Terraform never writes to state. Keep it that way, because more than this pipeline can read the store.

## Where it is

The store is an S3 bucket or an Azure Blob Storage container, chosen by `TF_BACKEND` ([pipeline setup](pipeline.md#1-the-state-store)).

| | S3 | Azure Blob Storage |
| --- | --- | --- |
| Protection | versioned, encrypted, public access blocked, plain HTTP refused by the bucket policy | versioning and soft delete, shared key access off, public access off |
| Locking | S3-native (`use_lockfile`); no DynamoDB table | the blob lease the backend takes on the state blob |
| Saved plans | `plans/` in the same bucket, expired by a lifecycle rule | `plans/` in the same container, deleted by a lifecycle management rule |

The workflow gives each root its backend (`backend-key` in `.github/workflows/terraform.yml`, the other values from the repository
variables); `terraform-setup` writes it, so the roots hold no backend block and the tests run without one.

## Who can read and write it

| Who | State | Saved plans (`plans/`) | Lock |
| --- | --- | --- | --- |
| The plan identity (`identity-plan`, `repos-plan`), pull requests and `main` | read | write, `plans/` only | does not take it |
| The apply identity (`identity-apply`, `repos-apply`, `org-plan`, `org-apply`), `main` after an approval | read and write | read by recorded version; write, for the `org` plan and the `identity` plan with `membership: identity-provider` or `team_sync: true` | takes it |
| Anyone with read access to the store | read | read | - |
| The store's administrators | read and write | read and write | can remove it |

Each identity's trust and policy: [pipeline setup](pipeline.md#2-the-cloud-identities). The plan identity never writes a state key,
so a pull request that changes the workflow or the Terraform cannot change the state. It can write under `plans/`, which cannot change
what is applied: the apply fetches the plan by the location and hash the approved run recorded, and refuses any other.

## Saved plans

On `main` each root's plan is saved as `plans/[<prefix>/]<root>.tfstate.tfplan.gz`, next to its state; the run records the location
(on S3 with the object version) and the SHA-256 with the commit, run, tool versions, lock-file hash and directory. The run's artifact
holds only that record, never the plan. A saved plan holds every planned value in clear text, so it sits in the store, readable only by
those who can read the state, and is treated as sensitive. The apply refuses a plan whose hash differs, that was made from another
commit, tool version, lock file or directory, or that is missing or expired, and Terraform refuses one made against a state that has
since changed. The apply fetches exactly the object version it recorded and checks its hash, so a newer plan uploaded to the same key does not
replace it, and a change to the state between the approval and the apply fails the apply rather than applying something nobody read. A failure names the reason and the recovery, which is a new run and a new approval. What the guards do and do
not promise: [pipeline](../design/pipeline.md#the-saved-plan).

**Retention.** A plan is useless once applied or replaced, so the store expires `plans/` after a few days (a lifecycle rule on the
bucket or container) and the plan metadata artifact after a day. An approval that waits past the expiry fails the apply; start a new
run. Nothing else is kept under `plans/`, so the rule never touches a state.

## Changing what is in state

A pull request, planned and approved like any change:

- **Adopt what exists:** `import` blocks in an `imports.tf` made by `scripts/gen-imports.sh`, removed in the next pull request
  ([adopt the organisation](adopt-the-organisation.md)).
- **Stop managing something without deleting it:** [release from state](release-from-state.md). For `org`, a `removed` block with
  `lifecycle { destroy = false }` in the pull request that deletes the file ([org](../../terraform/org/README.md)).
- **Rename a resource address:** a `moved` block ([rename a repository](rename-a-repository.md)).

## When something goes wrong

- **A lock is left behind** (a job was cancelled or the runner died during an apply): the next apply fails with "Error acquiring
  the state lock" and names it. Check in the Actions tab that no run is in progress, then a store administrator deletes the `.tflock`
  object (S3) or breaks the lease (Azure) named in the error, and the run is re-run. Never delete a lock while a run holds it.
- **An apply created a repository and then failed** (GitHub refused a later call for the same repository, such as a setting the
  organisation enforces): Terraform keeps the repository in state as tainted, so the next plan replaces it, and `prevent_destroy`
  stops every `repos` plan with "Instance cannot be destroyed". Fix the cause first, in a pull request: what GitHub refused, and why,
  is in the apply's log. Then one of the two below, depending on whether anyone has used the repository.

  **A new repository nobody has used yet** (only its first commit, no pull requests): check its commits and pull requests, then
  an Owner deletes it in GitHub and a store administrator removes it from state (`terraform state rm`). Both steps are needed:
  the plan gate refuses to create again a repository that was in state and is gone in GitHub, and a plan with only that drift
  changes nothing, so no apply clears it. The next run creates the repository whole, settings and owner pull request included.

  **A repository already in use:** a store administrator untaints it (`terraform untaint`). The next plan must keep the
  repository and create only what the failed apply did not reach (grants, properties, environments). The settings the refused
  call carried were never set, and the root does not set them on a repository that exists
  ([roots](../design/roots.md#repositories)), so a repository admin sets them in GitHub to match `terraform/repos/variables.tf`
  and the file's `settings:`. The owner pull request is opened only after an apply that created the repository succeeds:
  [open it by hand](new-repository.md#recover-a-missing-owner-pull-request).

  Both are [state commands](#state-commands) on `repos`, run at the `main` that holds the fix.

- **An apply did something wrong:** fix forward. Revert the commit in a pull request and let the pipeline apply it.
- **The state is damaged** (a partial write, or a change made outside the pipeline): a store administrator restores the last good
  version of the state object, then a pull request with no change shows the plan, which must match the files. If no version is good,
  delete the state and [adopt again](adopt-the-organisation.md): the files mirror the organisation, so the plan converges with no
  change.
- **A change was made in GitHub's pages:** the next plan shows it as drift. [Write it back](sync-from-live.md), or let the next apply
  undo it.

## State commands

Only for the cases above, by a store administrator, signed in to the store (`aws` or `az`), after checking in the Actions tab
that no run is in progress. `<root>` is `identity` or `repos`, and `[<prefix>/]` is `TF_STATE_PREFIX` when it is set. For S3:

```sh
cd 'terraform/<root>'
printf 'terraform {\n  backend "s3" {}\n}\n' >_backend.tf
terraform init -backend-config="bucket=<TF_STATE_BUCKET>" -backend-config="region=<TF_STATE_REGION>" \
  -backend-config="key=[<prefix>/]<root>.tfstate" -backend-config="encrypt=true" -backend-config="use_lockfile=true"
```

For Azure Blob Storage:

```sh
cd 'terraform/<root>'
printf 'terraform {\n  backend "azurerm" {}\n}\n' >_backend.tf
terraform init -backend-config="storage_account_name=<TF_STATE_STORAGE_ACCOUNT>" \
  -backend-config="container_name=<TF_STATE_CONTAINER>" -backend-config="key=[<prefix>/]<root>.tfstate" \
  -backend-config="use_azuread_auth=true"   # and resource_group_name=<TF_STATE_RESOURCE_GROUP> when it is set
```

Then the one command the case names, and nothing else:

| Case | Root | Command |
| --- | --- | --- |
| A repository in use that an apply created and then failed on (`<key>`: its file name in lowercase) | `repos` | `terraform untaint 'github_repository.this["<key>"]'` |
| An unused one, after an Owner deleted it | `repos` | `terraform state rm 'github_repository.this["<key>"]'` |
| An Enterprise Managed Users team linked to another group in GitHub ([change a team's groups](team-changes.md#change-a-teams-groups)) | `identity` | `terraform state rm 'github_emu_group_mapping.this["<slug>"]'` |

These are the backend settings the pipeline writes ([`backend.sh`](../../.github/actions/terraform-setup/backend.sh)), with the
administrator's own sign-in in place of the pipeline's OIDC. Delete `_backend.tf` and `.terraform/` afterwards.

## Look at it

The plan in each run is enough for a review. To read the state itself, read it, never write it:

```sh
aws s3 cp s3://<bucket>/<prefix>/identity.tfstate - | jq -r '.resources[] | "\(.type).\(.name)"' | sort | uniq -c
```
