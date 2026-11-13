# New external collaborator

Someone outside the organisation needs access to a repository. This is the only case of a direct grant, and it carries a reason,
an owner and an end date.

What happens at each step, in GitHub and in the plan, and how expiry works:
[external collaborator lifecycle](../design/lifecycles/external-collaborator.md).

## Flow

1. A pull request adds `config/externals/<login>.yaml`, copied from `config/templates/external.yaml`: the `reason`, an `owner` who is a
   member, an `expires` date, and the `repos:` with their permission.
2. CI checks the file, then shows the plan.
3. The reviewer sees each listed repository gaining one user. The plan does not show the reason, owner or expiry: the reviewer
   reads them in the file.
4. On merge, the plan is made again, approved, and applied.
5. The person is a collaborator on exactly those repositories.

## Rules

- Reason, owner and expiry are all required. The owner is an organisation member. The expiry is a real date, has not passed,
  and is at most 12 months from today (`max_expiry_months` in [`policy/data/limits.yaml`](../../policy/data/limits.yaml)): there is
  no open-ended access, so long work is renewed.
- Never `admin`. Ask for the least that works: `pull`, `triage` or `push`.
- A member gets access through a team, not as an external.
- An expired date fails the next pull request. Removing the access is a person's edit; renewing is editing `expires`.
