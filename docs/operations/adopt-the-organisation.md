# Adopt the organisation

Bring an organisation that already has people, teams and repositories under the three roots. `config/` is written from the live
organisation, the states are empty, and adoption imports what exists straight into `identity`, `repos` and `org`, so each plan
converges to no change instead of failing on "already exists" or removing grants the files do not list. It is done once, by an
Owner and the platform team, after [the pipeline is set up](pipeline.md). A new, empty organisation skips it.

## The rule: adoption changes nothing

Adoption hands the organisation to the roots exactly as it is. Its plans show imports and nothing GitHub would see change: no grant,
setting, team or membership added, changed or removed. The plan after the last import shows no change at all, in every root. Every
change the files will make (a new grant, a setting turned on, a team retired) waits for its own pull request after adoption, with
its own change record. Team members and repository collaborators are authoritative, so anything the files do not list is removed by
the first apply: that is why `config/` is brought to what GitHub has first.

## Write `config/` from the live organisation

Two scripts read the organisation (read-only) and write the files. Run either as an Owner for a complete picture: with less, the
organisation settings, Actions policy, organisation roles and rulesets are left out and the output says so.

| Script | Use it | Writes |
| --- | --- | --- |
| `scripts/export-org.sh <org> <out-dir>` | the first time, from an empty `config/` | A new directory with `config/`, `policy/data/legacy.yaml` (names that break the conventions, so they pass as legacy until renamed), `policy/data/owners.yaml` and `REPORT.md`: what needs a person to decide (repositories with no owner team, empty teams, externals without a reason, owner and review date, members granted a repository directly, teams holding `all_repo_admin`, which stay out of the team file and need to go to each person, rulesets it could not convert) and what the first apply would change |
| `scripts/sync-from-live.py` | to bring existing files up to GitHub, to fill every `id`, and any time later ([mirror](sync-from-live.md)) | The files in `config/` themselves, keeping what only people know |

The usual order: export into a new directory, read `REPORT.md`, copy the files over `config/`, settle each item in the files, then run
`python3 scripts/sync-from-live.py` to add the `id` of every member, external and repository, and `--check` until it exits 0. The
organisation files `org/settings.yaml` and `org/actions.yaml` are written by both scripts and replace the defaults the baseline ships with what the organisation has; a file left out is not managed
([org baseline](../design/permissions-model/org-baseline.md#as-code)). `organization.yaml` carries the membership mode, `files` or
`identity-provider` ([members](../design/permissions-model/members.md#enterprise-managed-users)); the export sets it from what it
finds, and an organisation on Enterprise Managed Users needs the second value. It also carries `team_sync`
([team synchronization](../design/permissions-model/members.md#team-synchronization)): the export sets it, and writes a team's
`team_sync_groups`, when it can read a team's groups, which needs organisation Members write (an Owner's token); `REPORT.md` names
each team whose groups it could not read. `scripts/gen-imports.sh identity` imports the link of each team whose file names groups
and that GitHub already links to groups.

## Before the first import

- The files match GitHub: `python3 scripts/sync-from-live.py --check` exits 0, and every member, external and repository file has its
  `id`. `pre-commit run --all-files` and `scripts/check-config.sh` pass. A failure names something done by hand that the model does not
  allow, such as a direct grant to a member: undo it in GitHub, turn it into what the model allows, or list it as debt
  ([ignores and legacy names](ignore-and-exceptions.md)).
- Merge in two pull requests when conventions change. A pull request is checked with the policy of `main`, not its own, so
  `policy/data/owners.yaml`, `policy/data/legacy.yaml` and any changed convention go first, alone.
- **A complete inventory, run by an Owner.** Listing rulesets and organisation roles needs `admin:org`, and a member's token cannot
  read repositories that only Owners can see. Unreadable is not empty: their collaborators are not imported, and no authoritative
  grant is created for them, until an Owner's read has listed them in full (`scripts/gen-imports.sh` flags a repository it cannot read
  with `# UNREADABLE` and exits 3).
- **The pending invitations are inventoried** ([below](#pending-invitations)).
- Nothing else merges to `main` until the adoption is done: each change would offer an apply of a plan that does not match the
  organisation.
- The permission delta is read, not the resource counts: for each root, the plan lists who gains and who loses what, and for adoption
  that list is empty.

## Import, root by root

For `identity`, then `repos`, then `org`:

1. A branch makes the import blocks and a pull request opens:

   ```sh
   scripts/gen-imports.sh <root> acme > terraform/<root>/imports.tf
   ```

2. Read the plan comment. It shows `will be imported` for what exists, and nothing else GitHub would see: no add, no change, no destroy,
   no access delta, no `replace`. Any other change means a file does not match GitHub: fix the file (or GitHub) and sync.
   `repos` imports each declared environment, and each declared branch policy, that exists live: the plan job reads them with
   `scripts/existing-envs.sh` (not `gen-imports.sh`, which leaves them out). It leaves the unadopted ones alone.
3. Merge. The root plans on `main`, a platform team approver reads the saved plan, and it applies ([pipeline](../design/pipeline.md)).
   `org` is not planned on a pull request: read its plan after the merge, before approving `org-apply`; each ruleset's `bypass` must
   be as it is live, because applying over a ruleset replaces its bypass actors.

Once all three have applied and the next plan shows no change, remove the three `imports.tf` in a pull request and let ordinary
changes merge again. A change that shows later is drift: [mirror](sync-from-live.md), or let the next apply undo it. To see a plan
before any backend exists, run `terraform init -backend=false` and `GITHUB_TOKEN=$(gh auth token) terraform plan -var organization=acme`
in the root: it reads the organisation and changes nothing.

## If it stops partway

A Git revert does not help: it would run old code against states that now own objects.

1. Pause merges to `main`. Read what each state owns ([look at it](state.md#look-at-it)) and what GitHub shows now.
2. Decide per object which root owns it, from that record, and continue the import of the roots not yet done from the current state.
3. Resume only when every object has one writer and the plans show no unintended delta. A count of resources is not evidence.

A lost state is adopted again the same way ([state](state.md#when-something-goes-wrong)).

## Pending invitations

A clear file does not withdraw a pending invitation, and a team invitation that was pending before adoption survives it. Before the
import:

```sh
gh api --paginate orgs/acme/invitations --jq '.[] | [.login, .role, .created_at]'
gh api --paginate orgs/acme/teams/<slug>/invitations --jq '.[] | [.login, .created_at]'   # each team
```

List them in the change record. An Owner cancels and reissues each, so the team arrives on the first run after the person accepts.
Check the team memberships after the import ([limits](known-limitations.md#inactive-identities)).
