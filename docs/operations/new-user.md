# New user

Someone joins the organisation. Members reach repositories through teams, never through direct grants.

What happens at each step, in GitHub and in the plan: [user lifecycle](../design/lifecycles/user.md).

## Flow

1. A pull request adds `config/members/<login>.yaml`, copied from `config/templates/member.yaml`. `role` is `member`, or `admin` for an
   organisation Owner, and `teams:` lists the person's teams.
2. CI checks the file and that every team exists, then shows the plan.
3. The reviewer sees one membership created, which sends an invitation, and each named team gaining one member. A role of
   `admin` makes the person an Owner: the same pull request adds the login to `policy/data/owners.yaml`, and the reviewer
   asks why.
4. On merge, the plan is made again, approved, and applied.
5. The person is invited and, once accepted, is in their teams.

## Rules

- The file name is the GitHub login. Logins are case-insensitive, so two files differing only in case are refused.
- A team that does not exist is added first ([new team](new-team.md)).
