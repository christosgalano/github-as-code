# Members

Flow: [new user](../../operations/new-user.md).

A member is an account in the organisation. Membership alone grants nothing (base permission `none`); access comes from teams.

## Who is a member

- An employee with a company email.
- A contractor who works inside a team for months, with a company account if one exists. Their file says `type: contractor`, the
  `company`, and an `ends` date. The policy warns 14 days before `ends` and fails after it.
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
