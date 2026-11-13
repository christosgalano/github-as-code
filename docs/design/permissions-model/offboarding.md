# Offboarding

Flow: [remove from a team and offboarding](../../operations/remove-from-team-and-offboarding.md).

## Trigger and time

The line manager (for a member) or the owner (for an external) tells the platform team the last day. The pull request is opened before
that day and applied on it. A person who leaves unexpectedly or in conflict takes the emergency path.

## A member leaves

One pull request:

1. Delete `config/members/<login>.yaml`.
2. Every external the person owns gets a new owner (`external-owner-is-a-member` fails otherwise).
3. If the person was an Owner, drop the login from `policy/data/owners.yaml` (`organisation-owner-is-listed`).
4. CODEOWNERS lines in other repositories that name the person by login are changed to a team (a separate pull request in each).

What the plan shows: each of the person's teams losing a member (`github_team_members` updated in place), then
`github_membership` destroyed. On apply the provider removes the organisation membership, which ends every team membership and
every repository grant. GitHub keeps the person's settings for three months in case they are reinstated.

## An external leaves

Delete `config/externals/<login>.yaml`. Each repository it named loses the user in the plan. A pending invitation is cancelled
the same way.

## Emergency path

1. An Owner removes the person in GitHub's pages, at once.
2. Within the same day, the pull request deletes the file. **This step is not optional:** while the file exists, the next apply of
   `terraform/access`, for any reason, sees the membership missing and invites the person back.
3. The pull request says that the removal was done by hand and when.

## Beyond GitHub membership

Removing the account does not revoke everything the person could reach. The checklist, in the offboarding ticket:

- Secrets the person could read: repository or environment secrets on repositories where they had `admin`, or `push` with
  workflows that print them. Rotate what matters, starting with production.
- Deploy keys, webhooks and GitHub Apps or OAuth Apps the person created, requested or owns: each gets a new owner team or is
  removed.
- Self-hosted runners they registered.
- Personal access tokens and SSH keys stop working for the organisation with the membership, and the SSO session ends when the
  identity is disabled ([Apps, tokens and deploy keys](apps-and-tokens.md)).
- Their access in the other platforms (cloud accounts, databases, observability) is managed elsewhere: a pull request there.
