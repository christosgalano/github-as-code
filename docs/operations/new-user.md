# New user

Someone joins the organisation. Members reach repositories through teams, never through direct grants. What happens at each step:
[user lifecycle](../design/lifecycles/user.md).

With `membership: identity-provider` there is no member file: the person is created and added to their groups in the identity
provider ([members](../design/permissions-model/members.md#enterprise-managed-users)). The rest of this page is the `files` mode.

## Flow

1. Look up the id: `gh api users/<login> --jq .id`; use the login exactly as GitHub spells it.
2. A pull request adds `config/members/<login>.yaml`, copied from `config/templates/member.yaml`, with `id`, `role`, `email`, `type`,
   `company` and `teams:`. Each team gives its whole reach: check it as in [access requests](access-request.md#before-choosing)
   (case 1). If a team is new, the same pull request adds it ([team changes](team-changes.md#new-team)).
3. The plan shows one membership created, which sends an invitation. The teams follow: `identity` adds an active member to them on the
   first approved run after the person accepts ([roots](../design/roots.md#identity)). Nothing starts that run by itself: once they have
   accepted, run the workflow on `main` (**Run workflow** on the Actions tab) and approve `identity-apply`, or the teams wait for the
   next change that reaches `main`.
4. Merge, then approve the apply ([the same path](README.md#the-same-path)).

## Rules

- The file name is the GitHub login. Logins are case-insensitive: two files differing only in case are refused.
- `email`, `type` (`employee` or `contractor`) and `company` are required. A contractor also has `ends`, the last day of the
  engagement.
- `role: admin` makes an organisation Owner, so the same pull request adds the login to `policy/data/owners.yaml`; an Owner
  approves it ([how an Owner is made](../design/permissions-model/org-owners.md#how-an-owner-is-made)).
- A contractor is a member only when they work inside a team for months; otherwise they are an
  [external collaborator](../design/permissions-model/externals.md#who-is-external-not-a-member).
- `ends` only reminds ([dates](../design/permissions-model/dates.md)): the [daily check](daily-check.md) raises it, and the person is
  [offboarded](remove-from-team-and-offboarding.md) by a pull request that deletes the file. To extend the engagement, edit `ends`,
  with the reason in the pull request.
