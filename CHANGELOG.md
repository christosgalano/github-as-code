# Changelog

What changes between releases of the template, for the people who run a copy of it. Each release is a tag (`vX.Y.Z`): compare
your copy with the tag you took and the one you want, and read **Upgrade** first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions [Semantic Versioning](https://semver.org/): a change
that needs an adopter to edit their configuration is a major one.

## Unreleased

### Upgrade

- **With `membership: identity-provider`**, `identity` now plans in `identity-apply` with the elevated App, so that environment's
  reviewers approve its plan as well as its apply. If you gave `identity-plan` an App with Members write to read the groups, put
  the read-only App back there.

### Added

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
