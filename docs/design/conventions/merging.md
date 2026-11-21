# Merging pull requests

Every repository merges a pull request the same way, so `main` reads as a list of reviewed changes: one pull request, one
commit, easy to read and to revert.

## The default

| Setting (Settings, General, Pull Requests) | Value | API |
| --- | --- | --- |
| Allow merge commits | off | `allow_merge_commit: false` |
| Allow squash merging | on, with "Pull request title and description" | `allow_squash_merge: true`, `squash_merge_commit_title: PR_TITLE`, `squash_merge_commit_message: PR_BODY` |
| Allow rebase merging | off | `allow_rebase_merge: false` |
| Always suggest updating pull request branches | on | `allow_update_branch: true` |
| Allow auto-merge | on | `allow_auto_merge: true` |
| Automatically delete head branches | on | `delete_branch_on_merge: true` |

A new repository gets these when `repos` creates it (`defaults` in `terraform/repos/variables.tf`, or `settings:` in its file). An existing repository is set in its settings page by a team with `maintain` on it (its `-leads` team) or by the platform team.

## What it asks of a pull request

- **One logical change.** Its commits are squashed into one, so a pull request that does two things becomes one commit that
  does two things.
- **The title is the commit subject.** Write it in the repository's commit convention, for example
  `type(area): description`.
- **The description is the commit body.** Say why, briefly. A checklist or template left in the description ends up in the
  history.

The commits inside a pull request can be anything while it is open: fixes, review changes, work in progress. Only the squashed
commit reaches `main`.

## Release branches

A repository whose `release/*` or `develop` branches merge into `main` and back also allows merge commits. Squashing those
merges would leave the branches with different commits for the same change, and every release would conflict. Feature pull
requests still squash; only the merges between long-lived branches use a merge commit. The repository's file records it:

```yaml
settings:
  allow_merge_commit: true
exception: release branches merge into main and back into develop
```

## Why squash

- **Merge commits** keep every commit of a pull request on `main`, work in progress included, so the history is noisy and a
  change is several commits to revert.
- **Rebase merging** gives a linear history but still puts every commit of the pull request on `main`, work in progress
  included, and GitHub rewrites each one on the way.
- **"Default message"** takes the commit's title for a pull request with one commit and the pull request's title otherwise, so
  the subject is not predictable. **"Pull request title and commit details"** copies every work-in-progress message into the
  body.

The method is a repository setting, not a ruleset rule: the organisation's branch ruleset covers the protected branches of many repositories,
so limiting the method there would also stop the release merges above.
