# Members

Flow: [new user](../../operations/new-user.md).

A member is an account in the organisation. Membership alone grants nothing (base permission `none`); access comes from teams.

## Who is a member

- An employee with a company email.
- A contractor who works inside a team for months, with a company account if one exists. Their file says `type: contractor` and the
  `company`. Ideas: an end date in the member file, checked by the policy like an external's `expires`.
- Anyone else who needs a repository is an [external collaborator](externals.md), not a member.

The schema requires `login`, `role`, `email`, `type`, `company` and `teams` in every file. A member is in at least one team, or
the file says why not (an Owner, the break-glass account).

## Joining, changing, leaving

What the pull request, Terraform and GitHub do at each step, including the invitation and its 7-day expiry, is in the
[user lifecycle](../lifecycles/user.md). The rules for each step:

- Teams: edit `teams:` in the person's own file. Team role: `member` or `maintainer` ([teams](teams.md)).
- Owner: see [organisation Owners](org-owners.md).
- A contractor's `ends`: an edit, approved by the platform team, with the reason in the pull request.
- Leaving: see [offboarding](offboarding.md).

## Identity

GitHub identifies people by login, which can be renamed and is not tied to a person. Two things tie a login to a person: the
`email` in every member file, and SAML SSO through the enterprise's identity provider, so a person who leaves the company loses
their session to the organisation even before the file is removed.

## Enterprise Managed Users

On an Enterprise Managed Users organisation the identity provider creates the accounts and owns membership, so
`config/org/organization.yaml` says `membership: identity-provider`. Then:

- `terraform/access` manages no membership and no team members, so `config/members/` is not applied and can stay empty.
  The policy no longer checks that an external collaborator's `owner` is a member, since there are no member files to check.
- A team file names its identity provider group with `idp_group`, and `terraform/access` maps the team to it. A team without
  one has no members from this repository.
- Joining and leaving a team, and offboarding, happen in the identity provider. The rest of this page (who is a member, what
  a member file says) describes the `files` mode.
- Teams, repository grants, externals and the organisation baseline work as in `files` mode.
