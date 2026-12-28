# Known limitations

What this repository does not do, what stays manual, and what to do instead. Each section is one boundary: it names the limit, the
manual step and the page that has the rest. A limit is accepted, not hidden: report residual or unknown access honestly, and do not
claim a removal until the apply ran.

## People and teams

### Email-only invitation

An invitation needs a GitHub login. The `email` in a member file is metadata. Ask the person for their login first.

### Sole member team

A team keeps at least one member, and the provider refuses an empty one. To offboard a team's last member, retire the team or add a
successor first ([team changes](team-changes.md#remove-a-team)).

### Team rename and nesting

A rename is not supported in place: create the new team, move members and grants, delete the old one
([team changes](team-changes.md#remove-a-team)). Nested teams are forbidden, because a child inherits its parent's access.

### Owner changes

Making, demoting or removing an Owner is a pull request ([Owners](../design/permissions-model/org-owners.md#how-an-owner-is-made)). The independent
approval is a human control and there is no numeric floor of Owners. The cleanup of leads and maintainers follows
[offboarding](../design/permissions-model/offboarding.md).

### Last owner replacement

The provider cannot order two independent membership resources. The replacement accepts the invitation and is promoted, and an
operator confirms it in GitHub, before the pull request that demotes the last Owner merges.

### Temporary member access

There is no expiry per grant, and `review_due` only reports ([dates](../design/permissions-model/dates.md)). For access that must end, put
the date in the change record and open the removal pull request for that day; hygiene lists overdue dates every day.

### Identity provider authority

`organization.membership` in `config/org/organization.yaml` says who owns membership: the member files (`files`) or the identity
provider (`identity-provider`, Enterprise Managed Users; [members](../design/permissions-model/members.md#enterprise-managed-users)).
With `identity-provider`, joining, leaving and offboarding happen there. Hygiene marks a team synced from a provider outside this
repository "delegated/unknown". Establish the authority before claiming a complete offboarding.

### Team synchronization

A team's `team_sync_groups` carry each group exactly as GitHub returns it, the description included: GitHub keeps its own copy
of the description, and one the file writes differently shows as a change on every plan
([provider issue #2423](https://github.com/integrations/terraform-provider-github/issues/2423)). Copy the groups from
`gh api orgs/acme/teams/<slug>/team-sync/group-mappings`. The pinned provider (integrations/github 6.13.0) can read a team's
groups from a cached answer, so a plan may miss a change made to them in GitHub
([#3519](https://github.com/integrations/terraform-provider-github/issues/3519)); `sync-from-live.py --check`, or the same call by
an Owner, compares them with the file. It replaces a team's link when the number of groups changes, which empties the team until
GitHub fills it again, and updates it in place otherwise; either way the groups of an existing team are changed in GitHub first
([change a team's groups](team-changes.md#change-a-teams-groups)).

### Enterprise Managed Users groups

The pinned provider replaces a team's link to change its group (unlinking first), and fails to read a link that GitHub holds with
another group than its state (`group id mismatch`), whatever the file says. So a team's group is changed in GitHub, the old link
removed from the state by a store administrator, and the record imports the new one
([change a team's groups](team-changes.md#change-a-teams-groups)); between the change and the state command, every `identity`
plan fails.

### Enterprise derived access

Removing direct access does not remove enterprise or visibility-derived reach, such as read on an `internal` repository. The
residual access is reported, not claimed removed ([offboarding](../design/permissions-model/offboarding.md#beyond-the-files)).

### Inactive identities

No status for an inactive person exists. Suspending is a removal by a reviewed change. A pending invitation gets no team until it is
accepted ([roots](../design/roots.md#identity)).

### Username rename

A renamed login keeps its `id`. The plan fails while a file still names the old login, because that login now resolves to another id or
none. One pull request renames the file and every reference (`users:`, `owner:`, `leads:`, `teams:` lines, `owners.yaml`) and keeps the
`id`.

### Unmanaged members

A live member, collaborator or invitee with no file is not purged. Hygiene reports it for a decision: add it with `sync-from-live.py`
and review it, or remove it in GitHub ([daily check](daily-check.md)).

### Effective access

No check lists the access a change adds or removes. The author names it in the pull request's
[change record](README.md#every-change-explains-itself), and the reviewer compares it with the plan, where removing one person from a
repository is an update, not a destroy. Inherited, enterprise, public and unreadable access stays unknown, and hygiene never reports
clean while a class is unknown.

## Repositories

### Field ownership

| Field | Owner |
| --- | --- |
| Name, archived | `repos` (reconciled) |
| Team and user grants, property values, Dependabot, platform-owned environments | `repos` (reconciled, from the file) |
| Description, topics, merge settings, wiki, other settings | the owning team; set at creation, never reset |
| Team-delegated environments | the team ([repository access](../design/permissions-model/repository-access.md#environments-secrets-and-webhooks)) |
| Visibility, transfer, deletion | an Owner, in GitHub |

### Metadata edits need maintain

`push` cannot edit a description or topics. Starting teams at `push` is deliberate; `maintain` is granted only when needed. The
team's `-leads` team holds `maintain`, or the platform team makes the edit on request.

### Visibility and transfer

Changing visibility and transferring a repository are Owner acts in GitHub. `repos` leaves visibility as it is, so the file is
corrected afterwards by a sync pull request.

### Repository transfer

A repository transferred out needs its state released ([release from state](release-from-state.md)). One transferred in needs an
import and a file.

### Repository rename

[Rename a repository](rename-a-repository.md): GitHub first, then the file. A rename in one pull request is refused by the repos plan gate.

### Restore a deleted repository

A file bound to an `id` whose repository is missing stops the plan, and nothing re-creates it from the template. An Owner restores it from a
backup outside this repository. Check the restored repository's id, and update the file's `id` in a reviewed pull request, or release the
old state.

### Unbound repo window

A repository the pipeline creates has no `id` in its file until the next sync pull request binds it. In that window someone with the right to
create repositories could delete and re-create it and the plan would not notice. Run sync promptly; hygiene lists unbound files.

### Default branch

A repository is created with the template's `main`, and a file cannot choose another. Existing branches are never changed.

### Classic branch protection

Classic branch protection remains managed in GitHub. To take over an existing repository ruleset for CI checks, supply its ID in a
[`merge:` block](required-checks.md#take-over-an-existing-ruleset). Other rulesets keep their existing management.

### Merge ruleset bypass

The bypass list of a `merge:` ruleset is set when `repos` creates the ruleset and is not compared afterwards: GitHub returns it only
to a caller that can edit the ruleset, so the read-only plan App reads it as empty. A bypass a repository admin adds in GitHub is not
seen by any plan or drift check and stays until an Owner removes it. The organisation audit log (`action:repository_ruleset`) shows
who changed it, and an Owner reads it with `gh api repos/<org>/<name>/rulesets/<id> --jq .bypass_actors`. Deleting the ruleset is
still seen: the next plan creates it again.

### Repository secrets, hooks, keys

Secrets, variables, webhooks and deploy keys are outside Terraform, and values are never in the files or the state. Hygiene inventories
their metadata only. A webhook or a deploy key is a request to the platform team.

### Environment rename

Renaming an environment in a file is a removal and an addition: the old one is deleted with its secrets, and its OIDC subject changes.
The plan shows the destroy. Set the secrets again and update the trust before the first deployment.

### Property rename

Add the new definition, move the values, then remove the old one, in separate pull requests (`definition-before-use` refuses the
first two in one).

## Organisation

### Unmodelled org controls

Two-factor, SAML, the IP allow list and member privileges (who may change visibility, invite collaborators, delete or transfer
repositories, create teams) are an Owner's or the enterprise's. The provider cannot set them, hygiene reports them as unknown.

### Actions allowlist compatibility

Narrowing the allowed actions is a global decision that needs evidence of who uses what: `gh search code "uses: <action>" --owner acme`. Steps: [Actions](actions.md).

### SHA pinning

Requiring full commit SHAs also stops an organisation action that a workflow calls by tag, so it is turned on only when every
action in use is pinned ([Actions](actions.md#change-the-defaults)). The `org` root turns it on but never off: the provider
(integrations/github 6.13.0) does not send `sha_pinning_required: false`, so the root leaves the setting out and GitHub keeps its
value. Turning it off is an Owner's step in the organisation's Actions settings, and `config/org/actions.yaml` then says `false`
to match.

### App installations

The files record installed Apps (`config/apps/`) and hygiene lists them; installing, removing and changing their permissions is an Owner's
act ([Apps](../design/permissions-model/apps-and-tokens.md#third-party-apps)).

### Tokens and enterprise identity

Personal access tokens, OAuth Apps and enterprise identity are outside what the roots declare. The policy for them is the organisation's own decision
([tokens](../design/permissions-model/apps-and-tokens.md)).

### Runners and org secrets

Self-hosted runners and organisation Actions secrets and variables belong to the platform team and are not managed here.

### Actions self-disable recovery

A bad Actions policy could stop this repository's own workflows. Validation refuses removing it from the selection, but if it happens an
Owner restores the selection in the organisation's Actions settings, adds the repository back, and a pull request then writes the state to the
files.

### Org live drift

A change to a ruleset or an organisation setting in GitHub's pages is seen only when `org`'s inputs change and `org-plan` runs, because
the read App cannot read them. An Owner can look at any time with `python3 scripts/sync-from-live.py --check` ([sync](sync-from-live.md)).

## Pipeline and recovery

### Approval semantics

A run waiting for approval can apply its older plan while a newer run waits; an older run never applies after a newer one has. This is
how the apply works, not a promise that the approved plan is current `main` ([pipeline](../design/pipeline.md#the-saved-plan)). Read the
summary's "main is ahead" line before approving.

### Non-atomic multi-root apply

`identity`, `repos` and `org` apply one after another and are not one transaction. If a later root fails, the earlier ones stay applied.
The order keeps the intermediate states safe ([roots](../design/roots.md#order)); recovery is a new pull request.

### Partial apply recovery

There is no rollback. Reconcile from the current state with a new reviewed plan: a revert pull request, never a re-run of an old run.

### API failure and rate limits

A job can fail, possibly after part of the apply. Read the log for what was done, then let the next run on `main` plan from the real state. A
key rotated or rate-limited mid-run is the same: fix it, and re-plan.

### Stale state lock and cancelled apply

A cancelled job or a lost runner can leave a lock and a half-applied run: [state and saved plans](state.md#when-something-goes-wrong).
Recovery is a new reviewed plan.

### OIDC trust unverified

The cloud roles that trust this workflow live outside this repository. They need trust on the reviewed workflow file, the repository,
the `main` ref and the environment names ([pipeline setup](pipeline.md)). Verify the real claims after each change, without logging
tokens.

### Shared write App key

The roots are logical: every job that can reach the elevated App's key holds all of its capability, and narrowing a token does not narrow the
key ([Apps](../design/permissions-model/apps-and-tokens.md#what-keeps-it-in-check)). Pull request jobs never see it.

### Property default

The pinned GitHub provider can return an empty default after reading a `true_false` organisation property. The org root sets
defaults on creation and ignores default changes on existing properties to avoid recurring drift. To change a default or update a
required property whose state shows an empty default, temporarily remove `ignore_changes = [default_value]` from the resource.
Review the plan for every property it affects and restore the workaround in a follow-up. The org plan gate refuses an update to a
required property with an empty default. [Provider issue #3580](https://github.com/integrations/terraform-provider-github/issues/3580).

### Billing email

GitHub does not return the organisation's billing email to a GitHub App, so a plan by either App would always show it changing. The
org root sends the file's `billing_email` only when it creates the settings, and ignores the field after that: an update sends what
the state holds, and leaves the field out when that is empty, as it is after an import. An Owner changes it in GitHub's organisation
settings, and the file keeps the same address as a record.

### Read back

The read-back after an apply ([pipeline](../design/pipeline.md#the-saved-plan)) fails the `read back` job when GitHub does not
hold what was applied. The apply itself succeeded, and its report says what it changed; the read-back step of its job lists what
remains. Read it:

- **The same resource each time, with the same value:** GitHub keeps something else than the file says, often because an
  organisation setting overrides it or the provider does not send the field on create. Correct the file to what GitHub keeps, or
  set it once in GitHub, in a pull request whose plan then shows no change.
- **A change made in GitHub between the plan and the apply:** the next run's plan shows it; review it there.
- **Something GitHub settles later than the pause allows:** the next plan (the nightly drift run, or a run of the workflow by
  hand) shows no change for it. Do not re-run the apply job: its saved plan no longer matches the state and is refused.

Until the cause is fixed, `TF_READBACK=false` turns the read-back off; set it back once the next apply reads back clean.
