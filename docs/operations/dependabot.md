# Dependabot

`.github/dependabot.yml` has Dependabot open pull requests for the pins this repository carries, so a release is read and merged
like any other change.

| What | Ecosystem | When | Pull request |
| --- | --- | --- | --- |
| The third-party actions in `.github/workflows/` and `.github/actions/`, pinned by commit with a `# vX.Y.Z` comment | `github-actions` | Mondays, 06:00 UTC | One for all of them |
| The `integrations/github` provider and the `.terraform.lock.hcl` of the three roots | `terraform` | The first of the month, 06:00 UTC | One for the provider, covering all three lock files |
| The hooks in `.pre-commit-config.yaml`, pinned by commit with a `# frozen: vX.Y.Z` comment | `pre-commit` | The first of the month, 06:00 UTC | One for all of them |

A release is proposed seven days after it was published (`cooldown`), long enough to catch a malicious or withdrawn one. A security
update is not delayed. Titles start `chore(ci):` (actions and hooks) and `chore(terraform):`.

## Handle a pull request

The pin decides what runs with the pipeline's tokens ([pipeline](../design/pipeline.md)), so read a bump; do not approve it by habit.

1. **Read the release.** For an action or a hook: the notes and the diff between the two SHAs (the pull request links both), above
   all for the actions that run in an apply job. For the provider: the notes for any resource this repository uses.
2. **Check it is the release it says.** The SHA is the commit the tag points to on the publisher's repository. A moved tag, or a SHA
   that belongs to no release, means close the pull request and tell the platform team.
3. **Read the checks.** `checks` must pass. A provider bump must plan no change to any resource.
4. **Merge** after a platform team member other than the author approves (the author is Dependabot, so any member).
5. **After the merge,** a bump in `terraform.yml` or in an action the `org` jobs use makes `org` plan, so an `org-plan` approval
   waits; a bump elsewhere plans no `org`. A provider bump plans all three roots. Approve as usual ([review and approve](review-and-approve.md#after-the-merge)).

`@dependabot ignore this minor version` skips a version; `@dependabot rebase` refreshes a stale pull request. A group's pull request
cannot be split: to hold one action back, ignore it and bump the rest by hand.

Dependabot runs with its own limits: no Actions secrets (no job here reads one: the Apps' keys live in the cloud account, reached by
OIDC) and a read-only `GITHUB_TOKEN` that a workflow's `permissions:` can raise. If a plan job cannot sign in for `dependabot[bot]`,
it fails on those pull requests only; `checks` is the required check, so nothing is blocked. Then skip the plan job for that actor
(`github.actor != 'dependabot[bot]'`). An action bump changes no `config/`, so its plan shows no change anyway; for a provider bump, a
member pushes a commit to the branch under their own name (a re-run keeps Dependabot's limits), which gives a real plan.

## Alerts and security updates

Set per repository in its file in `config/repos/`, managed by `repos`
([the model](../design/permissions-model/org-baseline.md#dependabot)):

```yaml
dependabot:
  alerts: true             # the list of known vulnerable dependencies
  security_updates: true   # a pull request fixing a vulnerable dependency; needs alerts
```

- **No `dependabot:` means not managed:** the repository keeps what it has.
- **A line can only be `true`.** Removing it turns the feature off at the next apply; the plan shows a destroy.
- **New repositories** copy the field from `config/templates/repo.yaml`, so they start with both on.
- **Roll out in batches.** Security updates open pull requests at once: add the field to a few repositories per pull request,
  tell their owner teams first, and expect `will be created` for a repository that already has it on (the apply only sets what is
  set). An archived repository takes none (`archived-repository-has-no-dependabot`): GitHub refuses.
- **Not here:** a repository's own `dependabot.yml` belongs to its owner team.

The repository resource itself carries no `vulnerability_alerts`: the two Dependabot resources are the only writers.

## Pins Dependabot does not update

Bump these by hand, in their own pull request, and read the release the same way:

- The `*_VERSION` values in the workflows' `env` (tool versions installed inside a `run:` step, which Dependabot does not read).
  When the hooks' pull request moves the `check-jsonschema` hook, push `CHECK_JSONSCHEMA_VERSION` to the same release on its branch.
- `.terraform-version`.

## Change the configuration

`pre-commit` checks the file against its schema (`check-dependabot`). A new `updates` entry gets a `cooldown` and a `commit-message`
prefix like the others; labels are left out so Dependabot creates `dependencies` and the ecosystem's own.
