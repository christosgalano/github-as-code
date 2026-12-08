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
