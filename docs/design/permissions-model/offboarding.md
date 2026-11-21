# Offboarding

Flow: [remove from a team and offboarding](../../operations/remove-from-team-and-offboarding.md).

## Trigger and time

The line manager (for a member) or the owner (for an external) tells the platform team the last day. The pull request is opened before
that day and applied on it. A person who leaves unexpectedly or in conflict takes the emergency path.

## Find every reference first

A person's access is spread over files: their own, each repository that lists them under `users:`, teams they lead, externals they own,
`policy/data/owners.yaml`. Deleting one file strands the rest, and the policy refuses the result
(`repository-user-is-known`, `external-owner-is-a-member`, `team-lead-is-a-member`), so the pull request lists them all before it
edits any. The `github-change` skill does this and shows it person by person; the daily check reports what is left
([daily check](../../operations/daily-check.md)). References that are history (old change records, audit evidence) stay.

## A member leaves

One pull request:

1. Delete `config/members/<login>.yaml`.
2. Every external the person owns gets a new owner, and every team they lead a new lead, each confirmed.
3. Remove the person from any repository's `users:` (a member's grant is listed debt), and from `leads:`.
4. If the person was an Owner, drop the login from `policy/data/owners.yaml` (`organisation-owner-is-listed`).
5. CODEOWNERS lines in other repositories that name the person by login are changed to a team (a separate pull request in each).

`identity` applies the removal first: the person's teams lose a member, then the membership is destroyed, which ends every team
membership and every repository grant. GitHub keeps the person's settings for three months in case they are reinstated.

## An external leaves

One pull request removes the person's line from `users:` in every repository that names them, and deletes
`config/externals/<login>.yaml`. The files go together: deleting the file alone leaves a `users:` key with no identity
(`repository-user-is-known`), and removing only the lines leaves a stale identity (`external-has-a-grant` warns). `repos` removes
the collaborator from each repository and cancels a pending invitation.

## Emergency path

1. An Owner removes the person in GitHub's pages, at once.
2. Within the same day, the pull request above deletes their files. **This step is not optional:** while the file exists, the next
   apply of `identity` or `repos`, for any reason, sees the membership or grant missing and restores it.
3. The pull request says that the removal was done by hand and when.

## Beyond the files

A clean configuration is not proof the access is gone. The apply must have run, and some reach is not in the files: inherited team
and organisation-role access, enterprise-derived access, visibility-derived read ([effective access](../../operations/known-limitations.md#effective-access),
[enterprise-derived access](../../operations/known-limitations.md#enterprise-derived-access)). Record the apply and what remains.

Removing the account does not revoke everything the person could reach. The checklist, in the offboarding ticket:

- Secrets the person could read: repository or environment secrets on repositories where they had `admin`, or `push` with
  workflows that print them. Rotate what matters, starting with production.
- Deploy keys, webhooks and GitHub Apps or OAuth Apps the person created, requested or owns: each gets a new owner team or is
  removed.
- Self-hosted runners they registered.
- Personal access tokens and SSH keys stop working for the organisation with the membership, and the SSO session ends when the
  identity is disabled ([Apps, tokens and deploy keys](apps-and-tokens.md)).
- Their access in the other platforms (cloud accounts, databases, observability) is managed elsewhere: a pull request there.
