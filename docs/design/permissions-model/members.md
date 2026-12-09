# Members

Flow: [new user](../../operations/new-user.md).

A member is an account in the organisation. Membership alone grants nothing (base permission `none`); access comes from teams.

## Who is a member

- An employee with a company email.
- A contractor who works inside a team for months, with a company account if one exists. Their file says `type: contractor`, the
  `company`, and an `ends` date ([dates](dates.md)). The policy fails a contractor without `ends`. The date only reminds: removing a
  person from the organisation is an [offboarding](offboarding.md), a pull request someone reads.
- Anyone else who needs a repository is an [external collaborator](externals.md), not a member.

The schema checks the shape of `email`, `type`, `company` and `ends`; the policy requires `email`, `type` and `company` in every
file (`member-is-identified`: one problem per member naming what is missing) and warns when `id` is missing. A member in no team
reaches nothing, so the file says why (an Owner, the break-glass account). A member's file holds no repository: every grant is in
the repository's file ([roots](../roots.md)), and a member's only direct grant is listed debt (`member-has-no-direct-grants`).

## Joining, changing, leaving

What the pull request, Terraform and GitHub do at each step, including the invitation and its 7-day expiry, is in the
[user lifecycle](../lifecycles/user.md). The rules for each step:

- Teams: edit `teams:` in the person's own file. Team role: `member`; `maintainer` only for an Owner ([teams](teams.md)).
- Owner: see [organisation Owners](org-owners.md).
- A contractor's `ends`: an edit, approved by the platform team, with the reason in the pull request ([dates](dates.md)).
- Leaving: see [offboarding](offboarding.md).

## Identity

GitHub identifies people by login, which can be renamed, released and taken by someone else. Three things tie a login to a person:
the `email` in every member file, the `id` (GitHub's user id, unique across member and external files: `identity-id-is-unique`), which
makes a plan fail when a login now belongs to a different account, and SAML SSO through the enterprise's identity provider, so a person
who leaves the company loses their session to the organisation even before the file is removed.

## Enterprise Managed Users

> **Experimental.** This mode is tested against a simulated GitHub only, not yet a live Enterprise Managed Users organisation.
> Run its first plans with care, and send a [field report](https://github.com/christosgalano/github-as-code/issues/new?template=field-report.yml) of how it went.

On an Enterprise Managed Users organisation the identity provider creates the accounts and owns membership, so
`config/org/organization.yaml` says `membership: identity-provider`. Then:

- `terraform/identity` manages no membership and no team members, so `config/members/` is not applied and can stay empty.
  The policy no longer checks that an external collaborator's `owner` is a member, since there are no member files to check.
- A team file names its identity provider group with `idp_group`, and `terraform/identity` maps the team to it. A team without
  one has no members from this repository.
- GitHub lets only an App with organisation Members write read the groups and a team's link to one, so `identity` is planned on
  `main` only, with the elevated App, after an approval in reviewed mode; a pull request does not preview it
  ([pipeline](../pipeline.md#one-run)).
- Joining and leaving a team, and offboarding, happen in the identity provider. The rest of this page (who is a member, what
  a member file says) describes the `files` mode.
- Teams, repository grants, externals and the organisation baseline work as in `files` mode.

## Team synchronization

> **Experimental.** This mode is tested against a simulated GitHub only, not yet a live organisation with team sync.
> Run its first plans with care, and send a [field report](https://github.com/christosgalano/github-as-code/issues/new?template=field-report.yml) of how it went.

With SAML single sign-on through Entra ID or Okta (GitHub Enterprise Cloud, not Enterprise Managed Users), GitHub can fill a
team from up to five identity provider groups. `config/org/organization.yaml` then says `team_sync: true`, next to
`membership: files` (the schema refuses it with `identity-provider`, where a team names an `idp_group` instead). Then:

- The member files are still the organisation's members. Team synchronization invites nobody: it adds a person to a team only
  once they are a member of the organisation.
- A team file names its groups in `team_sync_groups` (each with `id`, `name` and `description`), and `terraform/identity` links
  the team to them. GitHub then owns the team's members and refuses any change to them through the API, so Terraform manages
  none, no member file names the team (`synced-team-takes-no-member-files`), and joining or leaving it happens in the identity
  provider. A team without groups works as in `files` mode; a team file with groups and no `team_sync: true` is refused
  (`team-sync-needs-team-sync`).
- Each group is written exactly as GitHub returns it: `gh api orgs/acme/teams/<slug>/team-sync/group-mappings` for a linked team,
  `gh api 'orgs/acme/team-sync/groups?per_page=100'` for every group of the identity provider. Both need organisation Members
  write (an Owner's token). The `id` is the identity provider's own (an Entra ID object id), and GitHub keeps its own copy of the
  description: one that differs from it shows as a change on every plan.
- The team's `leads:` stay contacts here, not a GitHub role, as for every team. Each lead has a member file
  (`team-lead-is-a-member`), and need not be in the groups.
- Reading a team's groups needs organisation Members write, so `identity` is planned on `main` only, with the elevated App, as
  with Enterprise Managed Users ([pipeline](../pipeline.md#one-run)).
- The groups of an existing team are changed or removed in GitHub first, and a pull request records them: the provider makes
  some such changes by clearing the team's groups, which empties the team until GitHub fills it again, and the identity plan
  gate refuses a plan that would change them
  ([change a team's groups](../../operations/team-changes.md#change-a-teams-groups)).
- GitHub does not synchronize a parent team; teams here are never nested ([teams](teams.md#target)).
