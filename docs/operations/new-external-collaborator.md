# New external collaborator

Someone outside the organisation needs access to a repository, or an existing external gains or loses one. This is the only direct
grant, and it carries a reason, an owner and a review date. What happens at each step:
[external collaborator lifecycle](../design/lifecycles/external-collaborator.md).

## New external

1. Look up their id: `gh api users/<login> --jq .id`. Use the login exactly as GitHub spells it.
2. A pull request adds `config/externals/<login>.yaml`, copied from `config/templates/external.yaml`: `id`, `company`, `reason`, an
   `owner` who is a member, and `review_due`. In the same pull request, each repository they reach gets `<login>: <permission>`
   under `users:` in `config/repos/<name>.yaml`.
3. The plan shows each listed repository gaining one user. It does not show the reason, owner or review date: read them in the
   file.

The person is a collaborator on exactly those repositories once they accept each invitation.

With `membership: identity-provider` there are no member files, so the `owner` is not checked against them: name the person who answers
for the access.

## Another repository, or fewer

An existing external gains or loses a repository by an edit of `users:` in that repository's file only. Check that the reason and
`review_due` in their file still describe this access; a different piece of work deserves its own reason, and a new `review_due`.

## Rules

- The required fields, the review limit and the highest permission: [external collaborators](../design/permissions-model/externals.md#rules).
  Ask for the least that works.
- A member gets access through a team, not as an external; who is which:
  [externals](../design/permissions-model/externals.md#who-is-external-not-a-member).
- The `users:` key is the file name exactly. A key that differs only in case is refused and the message gives the right spelling
  (`repository-user-is-known`).
- `review_due` only reminds ([dates](../design/permissions-model/dates.md)). To renew, move it with the owner's agreement in the pull
  request; to end the access, [offboard the external](remove-from-team-and-offboarding.md#offboard-an-external).
- Merge, then approve the apply ([the same path](README.md#the-same-path)).
