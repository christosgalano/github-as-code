# Changelog

What changes between releases of the template, for the people who run a copy of it. Each release is a tag (`vX.Y.Z`): compare
your copy with the tag you took and the one you want, and read **Upgrade** first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions [Semantic Versioning](https://semver.org/): a change
that needs an adopter to edit their configuration is a major one.

## Unreleased

## 0.5.0 - 2026-12-28

### Upgrade

- **If the cloud sign-in is refused**, or before you rename the control repository, compare the subjects your cloud identities
  trust with the repository's own prefix ([the cloud identities](docs/operations/pipeline.md#2-the-cloud-identities)). A repository
  created, renamed or transferred after 2026-07-15 has ids in it.
- **In reviewed mode**, a job that waited for an approval now refuses one from anyone who took part in a change it deploys: the
  author of its pull request, or anyone who wrote or co-wrote a commit since the root last applied. Make sure each privileged
  environment's reviewers include someone who does not write the changes; a run refused this way is rejected, and another
  reviewer approves a new one ([review and approve](docs/operations/review-and-approve.md)).

### Added

- An approval guard in every job that waits for an approval (`scripts/approval-guard.py`). Prevent self-review stops only whoever
  started the run, which on `main` is whoever merged, so an author could approve their own change once someone else merged it.
- A hygiene report section, **Secret scanning and push protection**: repositories with a file whose secret scanning or push
  protection is off on GitHub while the file leaves it on. Public repositories always; private and internal ones with
  `secret_protection: true` (GitHub Secret Protection or Advanced Security). The `repos` root sends both only at creation, so
  this shows an adopted repository without them, and one turned off since.

### Changed

- The policy is linted with Regal 0.45.0.

### Fixed

- The pipeline setup gave OIDC subjects by name only, which AWS and Azure refuse for a repository created after 2026-07-15. It now
  reads the repository's prefix from GitHub.

## 0.4.0 - 2026-12-09

### Upgrade

- **With `TF_DRIFT_ENABLED=true`**, the weekly stale-repositories issue is gone: its list is a section of the `daily-check` issue.
  Close any open issue labelled `stale-repositories`, and delete the label if nothing else uses it. The `daily-check` label stays,
  so an open daily-check issue is updated in place.

### Added

- A field report issue form, for organisations to say how the template ran. Enterprise Managed Users and SAML team sync are
  marked experimental until a live organisation reports on them.
- Live checks in the nightly drift job, with the read-only App (`scripts/hygiene-live.py`, artifact `hygiene`): repositories with
  no file or no `owner_team`, direct and outside collaborators and team grants the files do not hold, members in no team, Owners
  against `policy/data/owners.yaml`, environments that allow self-review, and stale repositories
  ([the hygiene report](docs/operations/daily-check.md#the-sections)). They read for at most eight minutes; a rate limit or the
  end of that time leaves the rest "Not read".

### Changed

- The daily-check issue is the organisation's hygiene report: a verdict (**Failed**, **Needs a look**, **Passed**) and why, the
  counts of what was checked, found and not read, then one section per check, ordered by severity. Drift on a root, or a check that
  could not run (a missing drift report included), now fails the report and turns the run red; it used to be a warning. A changed
  branch rule needs a look. A read GitHub refuses is "Not read", never "None". The titles are "Organisation hygiene: failed" and
  "Organisation hygiene: needs a look".
- The daily check runs when a nightly or manual `terraform` run on `main` completes, and daily at 06:17 UTC in any case (it ran at
  05:17); it reads the reports of the last 26 hours (20 before), so a late drift run no longer fails it.
- Stale repositories and environments that allow self-review off production are listed for information and never keep the
  issue open; self-review on a production-looking environment is a finding.
- In reviewed mode, changes whose apply waits for approval on `main` show as "changes pending approval" and need a look; they
  no longer count as drift.
- `stale-repos.yml` is removed; the drift job no longer keeps the `stale-repos` artifact.

### Fixed

- A plan that changes only outputs is no change: nothing to approve or apply, and no drift. The repos outputs follow the live
  environments, so the nightly drift run reported a change where none was.
- The secret scan warning fires only where the scan can run (a repository with `actions: true` that is not archived).
- The daily-check test no longer writes its test report into the runner's job summary.
- The daily check read a folder with one dated file (one member, one external) as having no dates.
- The drift job and the daily check read an artifact only from a scheduled or manual run, never from a pull request's run on a
  branch of the same name.

## 0.3.0 - 2026-12-08

### Upgrade

- **With `membership: identity-provider`**, `identity` now plans in `identity-apply` with the elevated App, so that environment's
  reviewers approve its plan as well as its apply. If you gave `identity-plan` an App with Members write to read the groups, put
  the read-only App back there.

### Added

- Team synchronization (SAML single sign-on with Entra ID or Okta, not Enterprise Managed Users): `team_sync: true` in
  `config/org/organization.yaml`, with `membership: files`, lets a team file name up to five identity provider groups in
  `team_sync_groups`. `identity` links the team to them and manages none of its members; the member files still make the
  organisation's members. Reading the links needs Members write, so `identity` then plans on `main` only with the elevated App,
  as under Enterprise Managed Users. New rules `team-sync-needs-team-sync` and `synced-team-takes-no-member-files`;
  `scripts/gen-imports.sh` imports existing links, `scripts/export-org.sh` writes them when its token can read them (one report
  line when the organisation refuses the first read), and `scripts/sync-from-live.py` writes no member file line for a
  synchronized team, and with `--check` finds a team's groups changed in GitHub and never recorded
  ([team synchronization](docs/design/permissions-model/members.md#team-synchronization)).
- A team's link to identity provider groups changes in GitHub first, then in its file
  ([change a team's groups](docs/operations/team-changes.md#change-a-teams-groups)): the change check `group-change-alone`
  keeps such a pull request to that change (member files, externals and `org/` count; member files that only name a team going
  back to them are part of it), and the identity plan gate refuses a plan that would change, replace or remove a link while the
  team stays. Under Enterprise Managed Users the provider cannot read a link changed in GitHub, so a store administrator removes
  it from the state and the record imports it ([state commands](docs/operations/state.md#state-commands)).
- `scripts/org-mode.sh` reads `membership` and `team_sync` from `config/org/organization.yaml` for every script that routes on
  them; a form it cannot read (flow style, another depth) stops the run instead of planning with the read-only App.
- `scripts/check-app-permissions.py` checks, without a live organisation, that each job's tokens hold the permissions its GitHub
  calls need (scripts, actions and the provider's calls per root), as part of the script tests.
- `tests/github-api/converge.py` applies each root with the pinned provider to a fake GitHub API on loopback and runs the
  read-back on it: a refreshing plan must propose no change. It runs in `task github-api` and CI.
- `scripts/tests/doc-snippets-test.sh`: every shell block in the docs parses in bash and zsh.

### Changed

- With `membership: identity-provider` (Enterprise Managed Users), `identity` plans on `main` only, with the elevated App in
  `identity-apply`, after an approval in reviewed mode, as `org` does: GitHub requires Members write to read the identity
  provider's groups, which the read-only App does not hold. A pull request does not preview `identity` and its overview says so;
  the nightly drift report says `identity` was not checked instead of failing. With member files nothing changes.
- The App `identity` plans with also follows the mode at the last commit `identity` applied, on pull requests and drift runs too:
  after a change that leaves `identity-provider` or `team_sync` merges, the elevated App plans until it is applied.

### Fixed

- The `org` plan and apply tokens ask for Pages read: the provider reads the Pages settings of a repository the root looks up when
  it has Pages on, and a private one was refused.
- The org root no longer sends `sha_pinning_required = false`, which the provider never passes on: a file that turned SHA pinning
  off while GitHub had it on showed the same change on every plan and failed every read-back. Turning it off is a step in GitHub
  ([SHA pinning](docs/operations/known-limitations.md#sha-pinning)).
- A change to `config/org/organization.yaml` plans `identity` and `repos`, which read it (the membership mode and
  `secret_protection`); it planned neither.
- Two commands in the runbooks had an unquoted placeholder (`r=<name>`), which the shell reads as a redirection.

## 0.2.0 - 2026-12-08

### Added

- zizmor audits the security of the workflows and actions in the commit hooks and CI.

### Changed

- `task check` and the docs run the script tests as CI does, so a test that is not executable fails locally too, and the
  docs say to `git add` a new file before the hooks check it.

### Fixed

- The org root's tests read a copy of the shipped baseline, not `config/org/`, so an organisation's own changes to its
  configuration no longer break them.

## 0.1.0 - 2026-12-08

The first release: the three roots, the policy and the pipeline, with the fixes learned from running them in two organisations.

### Upgrade

- **Secret scanning on private repositories now needs `secret_protection: true`** in `config/org/organization.yaml`. Without it,
  a new private or internal repository is created without secret scanning and push protection, which GitHub refuses there
  without the licence. An organisation with GitHub Secret Protection or Advanced Security sets it to keep them.
- **New policy rules that can refuse an existing configuration:** `ruleset-checks-can-run` (a ruleset that requires an Actions
  check reaches a repository that cannot run Actions), `ruleset-selects-a-defined-property` (a ruleset selects by a property or
  value that is not defined) and `team-owner-is-maintainer` (an Owner joins a team as `member`). Run `task check` on your
  `config/` before you merge the update.
- **`merge-check-is-not-the-organisations` only warns now**, so a check can move from a repository's `merge:` block into an
  organisation ruleset in two pull requests.
- **The read-back after each apply is on.** Set the repository variable `TF_READBACK=false` to turn it off.

### Added

- A read-back after each apply: a refreshing plan with the apply's token and its plan's inputs turns the run red (the `read
  back` job) when GitHub did not keep what was applied, without stopping the next roots (`.github/actions/terraform-readback`).
- Policy for organisation rulesets that select repositories by a custom property, and a runbook for these groups
  (`docs/operations/groups.md`).
- A plan gate that refuses an update clearing the organisation's public profile, and a change check that refuses relaxing commit
  sign-off or private forking in the same pull request that adds a repository.
- `environments.<name>.allow_self_review` for a non-production environment, with a warning on a production name.
- A weekly issue of stale repositories (`.github/workflows/stale-repos.yml`, `scripts/stale-repos.sh`).
- `scripts/rules-snapshot.sh`, to compare the branch rules before and after a change.
- `AGENTS.md`, the rules and routing for people and coding agents alike; markdownlint in the commit hooks; Dependabot for the
  hooks; issue forms and a code of conduct.

### Changed

- The `org` root plans only when a file it reads changes, and the `identity` and `repos` plans read GitHub with the provider's
  new client.
- A new repository's owner pull request is closed and reopened after the `org` apply, so the required workflows start on it.
- Archiving: an admin archives the repository in GitHub first, then a pull request records `archived: true`.
- `scripts/bootstrap-owner-pr.sh` finds CODEOWNERS where GitHub looks: `.github/`, the root, then `docs/`.

### Fixed

- A new repository no longer fails halfway when the organisation enforces commit sign-off or forbids forking private
  repositories: those settings are not sent.
- The `repos` apply can set a value of a property only the organisation may set (`organization-custom-properties: write`).
- Plans no longer show a change on every run for the merge ruleset's bypass list, which the read-only App cannot read, or for
  the organisation's billing email, which GitHub returns to no App.
- A required workflow ref must be a branch or tag; GitHub refuses a commit SHA.
- The shell scripts no longer race under `pipefail` when `grep -q` exits early.
