# Archive a repository

A repository is no longer used. What archiving means, and why access goes first:
[repository lifecycle](../design/lifecycles/repository.md).

## Flow

1. **The owner team confirms** that the repository is no longer used: a ticket, or a message from the team's lead linked in the
   change record. A repository with no clear owner team is confirmed by whoever worked in it last, and the platform team.
2. **Check that nothing uses it**, and write what you checked in the change record:

   ```sh
   r=<name>
   gh api "repos/acme/$r" --jq '[.archived, .pushed_at]'
   gh api "repos/acme/$r/contents/.github/workflows" --jq '.[].name'
   gh api "repos/acme/$r/actions/runs?per_page=5" --jq '.workflow_runs[] | [.name, .conclusion, .created_at]'
   gh api "repos/acme/$r/deployments?per_page=5" --jq '.[] | [.environment, .created_at]'
   gh search code "acme/$r" --owner acme --limit 20   # workflows, submodules, packages that use it
   ```

   Then the DNS records and cloud resources it deployed to (the deploy workflow names them, or its secrets do). A target that still
   answers means it is in use: stop and ask the owner team.
3. **A first pull request removes the access that is not a team grant**: the `users:` lines in the repository's file, the `dependabot:`
   lines (an archived repository takes none: `archived-repository-has-no-dependabot`), and the matching entries in
   `policy/data/ignores.yaml`. Its change record names the owner team's confirmation and what step 2 found. Merge and approve the
   `repos` apply ([review and approve](review-and-approve.md)).
4. **A second pull request sets `archived: true`** and changes nothing else (`archive-only`; the repos plan gate refuses an archiving
   plan that does more). Merge and approve. The repository is read-only in GitHub, and its file stays.
5. **Remove what served it**, each in its own repository: deploy credentials, DNS records, cloud resources, webhooks and App
   installations. Record each in the change record.

## Undo

An Owner unarchives it in GitHub's Settings, because the provider does not support unarchiving, and records it in the change record. Then a
pull request drops `archived` (`archived-is-frozen` allows only that, and raising the owner team's grant to `push` if it was lower: an
active repository's owner team must be able to write). Its file and team grants were kept, so nothing else changes.

## Remove a grant from an archived repository

An archived repository's file is frozen, and GitHub refuses most writes to it, so a grant that must go (someone leaving, for example)
takes four steps: an Owner unarchives it in GitHub; a pull request drops `archived`; the next removes the grant; the last sets
`archived: true` again and changes nothing else. Each is merged and applied before the next.

## Rules

- Never archive a repository something still deploys from or serves. Disabled workflows and a dead target are evidence; a quiet
  repository alone is not.
- Deleting is an Owner's decision, after archiving, with a reason in the change record. Then a pull request releases the state and removes the file
  ([release from state](release-from-state.md)). A file never deletes a repository.
